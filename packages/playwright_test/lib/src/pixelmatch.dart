// Port of pixelmatch, as vendored by upstream in
// packages/utils/third_party/pixelmatch.js.
//
// ISC License
//
// Copyright (c) 2019, Mapbox
//
// Permission to use, copy, modify, and/or distribute this software for any
// purpose with or without fee is hereby granted, provided that the above
// copyright notice and this permission notice appear in all copies.
//
// THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
// WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
// MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
// SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
// WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
// ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR
// IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
import 'dart:typed_data';

/// Counts the pixels that differ between two RGBA images of the same size.
///
/// [img1] and [img2] are `width * height * 4` bytes, RGBA. When [output] is
/// given it receives the diff image: differing pixels in [diffColor],
/// anti-aliasing in [aaColor], the rest as a faded grayscale of [img1].
///
/// [threshold] (0 to 1) is how different two colors may be, in the YIQ
/// metric, before they count; smaller is more sensitive. Pixels that look
/// like anti-aliasing are not counted unless [includeAA] is set.
int pixelmatch(
  Uint8List img1,
  Uint8List img2,
  Uint8List? output,
  int width,
  int height, {
  double threshold = 0.1,
  bool includeAA = false,
  double alpha = 0.1,
  List<int> aaColor = const [255, 255, 0],
  List<int> diffColor = const [255, 0, 0],
  List<int>? diffColorAlt,
  bool diffMask = false,
}) {
  if (img1.length != img2.length ||
      (output != null && output.length != img1.length)) {
    throw ArgumentError('Image sizes do not match.');
  }
  if (img1.length != width * height * 4) {
    throw ArgumentError('Image data size does not match width/height.');
  }

  // Check if images are identical.
  final len = width * height;
  var identical = true;
  for (var i = 0; i < len * 4; i++) {
    if (img1[i] != img2[i]) {
      identical = false;
      break;
    }
  }
  if (identical) {
    // Fast path if identical.
    if (output != null && !diffMask) {
      for (var i = 0; i < len; i++) {
        _drawGrayPixel(img1, 4 * i, alpha, output);
      }
    }
    return 0;
  }

  // Maximum acceptable square distance between two colors; 35215 is the
  // maximum possible value for the YIQ difference metric.
  final maxDelta = 35215 * threshold * threshold;
  var diff = 0;

  // Compare each pixel of one image against the other one.
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final pos = (y * width + x) * 4;

      // Squared YUV distance between colors at this pixel position, negative
      // if the img2 pixel is darker.
      final delta = _colorDelta(img1, img2, pos, pos, false);

      // The color difference is above the threshold.
      if (delta.abs() > maxDelta) {
        // Check it's a real rendering difference or just anti-aliasing.
        if (!includeAA &&
            (_antialiased(img1, x, y, width, height, img2) ||
                _antialiased(img2, x, y, width, height, img1))) {
          // One of the pixels is anti-aliasing; draw as yellow and do not
          // count as difference. Such pixels are not included in a mask.
          if (output != null && !diffMask) _drawPixel(output, pos, aaColor);
        } else {
          // Found substantial difference not caused by anti-aliasing.
          if (output != null) {
            _drawPixel(output, pos,
                delta < 0 && diffColorAlt != null ? diffColorAlt : diffColor);
          }
          diff++;
        }
      } else if (output != null) {
        // Pixels are similar; draw background as grayscale image blended
        // with white.
        if (!diffMask) _drawGrayPixel(img1, pos, alpha, output);
      }
    }
  }

  // Return the number of different pixels.
  return diff;
}

// Check if a pixel is likely a part of anti-aliasing; based on "Anti-aliased
// Pixel and Intensity Slope Detector" paper by V. Vysniauskas, 2009.
bool _antialiased(
    Uint8List img, int x1, int y1, int width, int height, Uint8List img2) {
  final x0 = x1 - 1 < 0 ? 0 : x1 - 1;
  final y0 = y1 - 1 < 0 ? 0 : y1 - 1;
  final x2 = x1 + 1 > width - 1 ? width - 1 : x1 + 1;
  final y2 = y1 + 1 > height - 1 ? height - 1 : y1 + 1;
  final pos = (y1 * width + x1) * 4;
  var zeroes = x1 == x0 || x1 == x2 || y1 == y0 || y1 == y2 ? 1 : 0;
  double min = 0;
  double max = 0;
  var minX = 0, minY = 0, maxX = 0, maxY = 0;

  // Go through 8 adjacent pixels.
  for (var x = x0; x <= x2; x++) {
    for (var y = y0; y <= y2; y++) {
      if (x == x1 && y == y1) continue;

      // Brightness delta between the center pixel and adjacent one.
      final delta = _colorDelta(img, img, pos, (y * width + x) * 4, true);

      // Count the number of equal, darker and brighter adjacent pixels.
      if (delta == 0) {
        zeroes++;
        // If found more than 2 equal siblings, it's definitely not
        // anti-aliasing.
        if (zeroes > 2) return false;
      } else if (delta < min) {
        // Remember the darkest pixel.
        min = delta;
        minX = x;
        minY = y;
      } else if (delta > max) {
        // Remember the brightest pixel.
        max = delta;
        maxX = x;
        maxY = y;
      }
    }
  }

  // If there are no both darker and brighter pixels among siblings, it's not
  // anti-aliasing.
  if (min == 0 || max == 0) return false;

  // If either the darkest or the brightest pixel has 3+ equal siblings in
  // both images (definitely not anti-aliased), this pixel is anti-aliased.
  return (_hasManySiblings(img, minX, minY, width, height) &&
          _hasManySiblings(img2, minX, minY, width, height)) ||
      (_hasManySiblings(img, maxX, maxY, width, height) &&
          _hasManySiblings(img2, maxX, maxY, width, height));
}

// Check if a pixel has 3+ adjacent pixels of the same color.
bool _hasManySiblings(Uint8List img, int x1, int y1, int width, int height) {
  final x0 = x1 - 1 < 0 ? 0 : x1 - 1;
  final y0 = y1 - 1 < 0 ? 0 : y1 - 1;
  final x2 = x1 + 1 > width - 1 ? width - 1 : x1 + 1;
  final y2 = y1 + 1 > height - 1 ? height - 1 : y1 + 1;
  final pos = (y1 * width + x1) * 4;
  var zeroes = x1 == x0 || x1 == x2 || y1 == y0 || y1 == y2 ? 1 : 0;

  // Go through 8 adjacent pixels.
  for (var x = x0; x <= x2; x++) {
    for (var y = y0; y <= y2; y++) {
      if (x == x1 && y == y1) continue;

      final pos2 = (y * width + x) * 4;
      if (img[pos] == img[pos2] &&
          img[pos + 1] == img[pos2 + 1] &&
          img[pos + 2] == img[pos2 + 2] &&
          img[pos + 3] == img[pos2 + 3]) {
        zeroes++;
      }

      if (zeroes > 2) return true;
    }
  }

  return false;
}

// Calculate color difference according to the paper "Measuring perceived
// color difference using YIQ NTSC transmission color space in mobile
// applications" by Y. Kotsarenko and F. Ramos.
double _colorDelta(Uint8List img1, Uint8List img2, int k, int m, bool yOnly) {
  double r1 = img1[k + 0].toDouble();
  double g1 = img1[k + 1].toDouble();
  double b1 = img1[k + 2].toDouble();
  double a1 = img1[k + 3].toDouble();

  double r2 = img2[m + 0].toDouble();
  double g2 = img2[m + 1].toDouble();
  double b2 = img2[m + 2].toDouble();
  double a2 = img2[m + 3].toDouble();

  if (a1 == a2 && r1 == r2 && g1 == g2 && b1 == b2) return 0;

  if (a1 < 255) {
    a1 /= 255;
    r1 = _blend(r1, a1);
    g1 = _blend(g1, a1);
    b1 = _blend(b1, a1);
  }

  if (a2 < 255) {
    a2 /= 255;
    r2 = _blend(r2, a2);
    g2 = _blend(g2, a2);
    b2 = _blend(b2, a2);
  }

  final y1 = _rgb2y(r1, g1, b1);
  final y2 = _rgb2y(r2, g2, b2);
  final y = y1 - y2;

  if (yOnly) return y; // Brightness difference only.

  final i = _rgb2i(r1, g1, b1) - _rgb2i(r2, g2, b2);
  final q = _rgb2q(r1, g1, b1) - _rgb2q(r2, g2, b2);

  final delta = 0.5053 * y * y + 0.299 * i * i + 0.1957 * q * q;

  // Encode whether the pixel lightens or darkens in the sign.
  return y1 > y2 ? -delta : delta;
}

double _rgb2y(double r, double g, double b) =>
    r * 0.29889531 + g * 0.58662247 + b * 0.11448223;
double _rgb2i(double r, double g, double b) =>
    r * 0.59597799 - g * 0.27417610 - b * 0.32180189;
double _rgb2q(double r, double g, double b) =>
    r * 0.21147017 - g * 0.52261711 + b * 0.31114694;

// Blend semi-transparent color with white.
double _blend(double c, double a) => 255 + (c - 255) * a;

void _drawPixel(Uint8List output, int pos, List<int> color) {
  output[pos + 0] = color[0];
  output[pos + 1] = color[1];
  output[pos + 2] = color[2];
  output[pos + 3] = 255;
}

void _drawGrayPixel(Uint8List img, int i, double alpha, Uint8List output) {
  final r = img[i + 0].toDouble();
  final g = img[i + 1].toDouble();
  final b = img[i + 2].toDouble();
  // A typed array truncates the double it is given, as Uint8Array does.
  final val = _blend(_rgb2y(r, g, b), alpha * img[i + 3] / 255).toInt();
  output[i + 0] = val;
  output[i + 1] = val;
  output[i + 2] = val;
  output[i + 3] = 255;
}
