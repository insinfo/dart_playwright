// Port of upstream's packages/utils/image_tools (compare.ts, stats.ts,
// imageChannel.ts, colorUtils.ts): the `ssim-cie94` comparator.
//
// Copyright (c) Microsoft Corporation. Licensed under the Apache License,
// Version 2.0. Modified: translated to Dart.
import 'dart:math' as math;
import 'dart:typed_data';

const _ssimWindowRadius = 15;
const _varianceWindowRadius = 1;

/// Counts the pixels that differ between [expected] and [actual] (RGBA,
/// `width * height * 4` bytes): a pixel counts when its CIE94 color
/// difference is above [maxColorDeltaE94] and the SSIM around it says it is
/// not anti-aliasing. [diff], when given, receives the diff image.
int ssimCie94Compare(Uint8List actual, Uint8List expected, Uint8List? diff,
    int width, int height,
    {double maxColorDeltaE94 = 1.0}) {
  // max(_varianceWindowRadius, _ssimWindowRadius)
  const paddingSize = _ssimWindowRadius;
  const paddingColorEven = [255, 0, 255];
  const paddingColorOdd = [0, 255, 0];
  final [r1, g1, b1] = ImageChannel.intoRGB(width, height, expected,
      paddingSize: paddingSize,
      paddingColorEven: paddingColorEven,
      paddingColorOdd: paddingColorOdd);
  final [r2, g2, b2] = ImageChannel.intoRGB(width, height, actual,
      paddingSize: paddingSize,
      paddingColorEven: paddingColorEven,
      paddingColorOdd: paddingColorOdd);

  void drawPixel(int x, int y, int r, int g, int b) {
    if (diff == null) return;
    final idx = ((y - paddingSize) * width + (x - paddingSize)) * 4;
    diff[idx + 0] = r;
    diff[idx + 1] = g;
    diff[idx + 2] = b;
    diff[idx + 3] = 255;
  }

  void drawGrayPixel(int x, int y) {
    if (diff == null) return;
    final gray = rgb2gray(r1.get(x, y), g1.get(x, y), b1.get(x, y));
    final value = blendWithWhite(gray.toDouble(), 0.1).toInt();
    drawPixel(x, y, value, value, value);
  }

  FastStats? fastR;
  FastStats? fastG;
  FastStats? fastB;

  var diffCount = 0;
  for (var y = paddingSize; y < r1.height - paddingSize; ++y) {
    for (var x = paddingSize; x < r1.width - paddingSize; ++x) {
      // Fast-path: equal pixels.
      if (r1.get(x, y) == r2.get(x, y) &&
          g1.get(x, y) == g2.get(x, y) &&
          b1.get(x, y) == b2.get(x, y)) {
        drawGrayPixel(x, y);
        continue;
      }

      // Compare pixel colors using the dE94 color difference formulae. The
      // dE94 is normalized so that the value of 1.0 is the
      // "just-noticeable-difference". Color difference below 1.0 is not
      // noticeable to a human eye, so we can disregard it.
      final delta = colorDeltaE94([r1.get(x, y), g1.get(x, y), b1.get(x, y)],
          [r2.get(x, y), g2.get(x, y), b2.get(x, y)]);

      if (delta <= maxColorDeltaE94) {
        drawGrayPixel(x, y);
        continue;
      }

      fastR ??= FastStats(r1, r2);
      fastG ??= FastStats(g1, g2);
      fastB ??= FastStats(b1, b2);
      final [varX1, varY1] =
          r1.boundXY(x - _varianceWindowRadius, y - _varianceWindowRadius);
      final [varX2, varY2] =
          r1.boundXY(x + _varianceWindowRadius, y + _varianceWindowRadius);
      final var1 = fastR.varianceC1(varX1, varY1, varX2, varY2) +
          fastG.varianceC1(varX1, varY1, varX2, varY2) +
          fastB.varianceC1(varX1, varY1, varX2, varY2);
      final var2 = fastR.varianceC2(varX1, varY1, varX2, varY2) +
          fastG.varianceC2(varX1, varY1, varX2, varY2) +
          fastB.varianceC2(varX1, varY1, varX2, varY2);
      // If this pixel is a part of a flood fill of a 3x3 square of either of
      // the images, then it cannot be anti-aliasing pixel so it must be a
      // pixel difference.
      if (var1 == 0 || var2 == 0) {
        drawPixel(x, y, 255, 0, 0);
        ++diffCount;
        continue;
      }

      final [ssimX1, ssimY1] =
          r1.boundXY(x - _ssimWindowRadius, y - _ssimWindowRadius);
      final [ssimX2, ssimY2] =
          r1.boundXY(x + _ssimWindowRadius, y + _ssimWindowRadius);
      final ssimRGB = (ssim(fastR, ssimX1, ssimY1, ssimX2, ssimY2) +
              ssim(fastG, ssimX1, ssimY1, ssimX2, ssimY2) +
              ssim(fastB, ssimX1, ssimY1, ssimX2, ssimY2)) /
          3.0;
      final isAntialiased = ssimRGB >= 0.99;
      if (isAntialiased) {
        drawPixel(x, y, 255, 255, 0);
      } else {
        drawPixel(x, y, 255, 0, 0);
        ++diffCount;
      }
    }
  }

  return diffCount;
}

/// One color channel of an image, optionally padded.
class ImageChannel {
  final Uint8List data;
  final int width;
  final int height;

  ImageChannel(this.width, this.height, this.data);

  static List<ImageChannel> intoRGB(int width, int height, Uint8List data,
      {int paddingSize = 0,
      List<int> paddingColorOdd = const [255, 0, 255],
      List<int> paddingColorEven = const [0, 255, 0]}) {
    final newWidth = width + 2 * paddingSize;
    final newHeight = height + 2 * paddingSize;
    final r = Uint8List(newWidth * newHeight);
    final g = Uint8List(newWidth * newHeight);
    final b = Uint8List(newWidth * newHeight);
    for (var y = 0; y < newHeight; ++y) {
      for (var x = 0; x < newWidth; ++x) {
        final index = y * newWidth + x;
        if (y >= paddingSize &&
            y < newHeight - paddingSize &&
            x >= paddingSize &&
            x < newWidth - paddingSize) {
          final offset = ((y - paddingSize) * width + (x - paddingSize)) * 4;
          final alpha = data[offset + 3] == 255 ? 1.0 : data[offset + 3] / 255;
          r[index] = blendWithWhite(data[offset].toDouble(), alpha).toInt();
          g[index] = blendWithWhite(data[offset + 1].toDouble(), alpha).toInt();
          b[index] = blendWithWhite(data[offset + 2].toDouble(), alpha).toInt();
        } else {
          final color = (y + x) % 2 == 0 ? paddingColorEven : paddingColorOdd;
          r[index] = color[0];
          g[index] = color[1];
          b[index] = color[2];
        }
      }
    }
    return [
      ImageChannel(newWidth, newHeight, r),
      ImageChannel(newWidth, newHeight, g),
      ImageChannel(newWidth, newHeight, b),
    ];
  }

  int get(int x, int y) => data[y * width + x];

  List<int> boundXY(int x, int y) => [
        math.min(math.max(x, 0), width - 1),
        math.min(math.max(y, 0), height - 1),
      ];
}

// Image channel has a 8-bit depth.
const _dynamicRange = 255;

double ssim(FastStats stats, int x1, int y1, int x2, int y2) {
  final mean1 = stats.meanC1(x1, y1, x2, y2);
  final mean2 = stats.meanC2(x1, y1, x2, y2);
  final var1 = stats.varianceC1(x1, y1, x2, y2);
  final var2 = stats.varianceC2(x1, y1, x2, y2);
  final cov = stats.covariance(x1, y1, x2, y2);
  const c1 = (0.01 * _dynamicRange) * (0.01 * _dynamicRange);
  const c2 = (0.03 * _dynamicRange) * (0.03 * _dynamicRange);
  return (2 * mean1 * mean2 + c1) *
      (2 * cov + c2) /
      (mean1 * mean1 + mean2 * mean2 + c1) /
      (var1 + var2 + c2);
}

/// Mean, population variance and covariance of two channels over any
/// rectangle, in constant time, from summed-area tables.
class FastStats {
  final ImageChannel c1;
  final ImageChannel c2;

  late final Float64List _partialSumC1;
  late final Float64List _partialSumC2;
  late final Float64List _partialSumMult;
  late final Float64List _partialSumSq1;
  late final Float64List _partialSumSq2;

  FastStats(this.c1, this.c2) {
    final width = c1.width;
    final height = c1.height;
    final n = width * height;
    _partialSumC1 = Float64List(n);
    _partialSumC2 = Float64List(n);
    _partialSumSq1 = Float64List(n);
    _partialSumSq2 = Float64List(n);
    _partialSumMult = Float64List(n);

    void recalc(Float64List mx, int idx, num initial, int x, int y) {
      var v = initial.toDouble();
      if (y > 0) v += mx[(y - 1) * width + x];
      if (x > 0) v += mx[y * width + x - 1];
      if (x > 0 && y > 0) v -= mx[(y - 1) * width + x - 1];
      mx[idx] = v;
    }

    for (var y = 0; y < height; ++y) {
      for (var x = 0; x < width; ++x) {
        final idx = y * width + x;
        final a = c1.data[idx];
        final b = c2.data[idx];
        recalc(_partialSumC1, idx, a, x, y);
        recalc(_partialSumC2, idx, b, x, y);
        recalc(_partialSumSq1, idx, a * a, x, y);
        recalc(_partialSumSq2, idx, b * b, x, y);
        recalc(_partialSumMult, idx, a * b, x, y);
      }
    }
  }

  double _sum(Float64List partialSum, int x1, int y1, int x2, int y2) {
    final width = c1.width;
    var result = partialSum[y2 * width + x2];
    if (y1 > 0) result -= partialSum[(y1 - 1) * width + x2];
    if (x1 > 0) result -= partialSum[y2 * width + x1 - 1];
    if (x1 > 0 && y1 > 0) result += partialSum[(y1 - 1) * width + x1 - 1];
    return result;
  }

  double meanC1(int x1, int y1, int x2, int y2) {
    final n = (y2 - y1 + 1) * (x2 - x1 + 1);
    return _sum(_partialSumC1, x1, y1, x2, y2) / n;
  }

  double meanC2(int x1, int y1, int x2, int y2) {
    final n = (y2 - y1 + 1) * (x2 - x1 + 1);
    return _sum(_partialSumC2, x1, y1, x2, y2) / n;
  }

  double varianceC1(int x1, int y1, int x2, int y2) {
    final n = (y2 - y1 + 1) * (x2 - x1 + 1);
    final s = _sum(_partialSumC1, x1, y1, x2, y2);
    return (_sum(_partialSumSq1, x1, y1, x2, y2) - s * s / n) / n;
  }

  double varianceC2(int x1, int y1, int x2, int y2) {
    final n = (y2 - y1 + 1) * (x2 - x1 + 1);
    final s = _sum(_partialSumC2, x1, y1, x2, y2);
    return (_sum(_partialSumSq2, x1, y1, x2, y2) - s * s / n) / n;
  }

  double covariance(int x1, int y1, int x2, int y2) {
    final n = (y2 - y1 + 1) * (x2 - x1 + 1);
    return (_sum(_partialSumMult, x1, y1, x2, y2) -
            _sum(_partialSumC1, x1, y1, x2, y2) *
                _sum(_partialSumC2, x1, y1, x2, y2) /
                n) /
        n;
  }
}

double blendWithWhite(double c, double a) => 255 + (c - 255) * a;

/// The exact integer formula from SSIM.js.
int rgb2gray(int r, int g, int b) => (77 * r + 150 * g + 29 * b + 128) >> 8;

/// Perceived color difference defined by CIE94; 1.0 is a
/// "just-noticeable difference".
double colorDeltaE94(List<int> rgb1, List<int> rgb2) {
  final [l1, a1, b1] = xyz2lab(srgb2xyz(rgb1));
  final [l2, a2, b2] = xyz2lab(srgb2xyz(rgb2));
  final deltaL = l1 - l2;
  final deltaA = a1 - a2;
  final deltaB = b1 - b2;
  final c1 = math.sqrt(a1 * a1 + b1 * b1);
  final c2 = math.sqrt(a2 * a2 + b2 * b2);
  final deltaC = c1 - c2;
  var deltaH = deltaA * deltaA + deltaB * deltaB - deltaC * deltaC;
  deltaH = deltaH < 0 ? 0 : math.sqrt(deltaH);
  // The k1, k2, kL, kC, kH values for "graphic arts" applications.
  const k1 = 0.045;
  const k2 = 0.015;
  const kL = 1;
  const kC = 1;
  const kH = 1;

  final sC = 1.0 + k1 * c1;
  final sH = 1.0 + k2 * c1;
  const sL = 1;

  final l = deltaL / sL / kL;
  final c = deltaC / sC / kC;
  final h = deltaH / sH / kH;
  return math.sqrt(l * l + c * c + h * h);
}

/// sRGB -> 1-normalized XYZ (Y in [0, 1]) with D65 illuminant.
List<double> srgb2xyz(List<int> rgb) {
  double lin(int v) {
    final c = v / 255;
    return c > 0.04045
        ? math.pow((c + 0.055) / 1.055, 2.4).toDouble()
        : c / 12.92;
  }

  final r = lin(rgb[0]);
  final g = lin(rgb[1]);
  final b = lin(rgb[2]);
  return [
    r * 0.4124 + g * 0.3576 + b * 0.1805,
    r * 0.2126 + g * 0.7152 + b * 0.0722,
    r * 0.0193 + g * 0.1192 + b * 0.9505,
  ];
}

const _sigmaPow2 = 6 * 6 / 29 / 29;
const _sigmaPow3 = 6 * 6 * 6 / 29 / 29 / 29;

/// 1-normalized CIE XYZ with D65 to L*a*b*.
List<double> xyz2lab(List<double> xyz) {
  final x = xyz[0] / 0.950489;
  final y = xyz[1];
  final z = xyz[2] / 1.088840;

  double f(double t) => t > _sigmaPow3
      ? math.pow(t, 1 / 3).toDouble()
      : t / 3 / _sigmaPow2 + 4 / 29;

  final fx = f(x);
  final fy = f(y);
  final fz = f(z);

  return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
}
