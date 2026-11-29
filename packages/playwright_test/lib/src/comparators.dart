// Port of upstream's packages/utils/comparators.ts and of
// `padImageToSize` from packages/isomorphic/imageUtils.ts.
//
// Copyright 2017 Google Inc. All rights reserved.
// Modifications copyright (c) Microsoft Corporation.
// Licensed under the Apache License, Version 2.0. Modified: translated to
// Dart; PNG, JPEG and WebP are decoded by package:image instead of pngjs,
// jpeg-js and upstream's webp decoder, and the text diff is this port's own.
import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'image_tools.dart';
import 'pixelmatch.dart';

/// Options of the image comparators, as upstream's `ImageComparatorOptions`.
class ImageComparatorOptions {
  /// Acceptable perceived color difference in the YIQ color space between
  /// the same pixel in the two images, from 0 (strict) to 1 (lax). The
  /// default is 0.2, as upstream's.
  final double? threshold;

  /// How many pixels may differ. Defaults to 0.
  final int? maxDiffPixels;

  /// Which fraction of the pixels (0 to 1) may differ.
  final double? maxDiffPixelRatio;

  /// `pixelmatch` (the default) or `ssim-cie94`.
  final String? comparator;

  const ImageComparatorOptions({
    this.threshold,
    this.maxDiffPixels,
    this.maxDiffPixelRatio,
    this.comparator,
  });
}

/// Why two values differ, and for images the diff picture (PNG).
class ComparatorResult {
  final String errorMessage;
  final Uint8List? diff;
  const ComparatorResult(this.errorMessage, {this.diff});
}

/// Compares an actual value (bytes or a string) to the expected bytes;
/// null when they match.
typedef Comparator = ComparatorResult? Function(
    Object actual, List<int> expected, ImageComparatorOptions options);

/// The comparator for a MIME type, as upstream's `getComparator`: images are
/// compared pixel by pixel, `text/plain` line by line, anything else byte by
/// byte.
Comparator getComparator(String mimeType) {
  switch (mimeType) {
    case 'image/png':
    case 'image/jpeg':
    case 'image/webp':
      return (actual, expected, options) =>
          compareImages(mimeType, actual, expected, options);
    case 'text/plain':
      return (actual, expected, _) => compareText(actual, expected);
  }
  return (actual, expected, _) => compareBuffersOrStrings(actual, expected);
}

/// Exact comparison: bytes against bytes, or a string against the UTF-8
/// text of [expected].
ComparatorResult? compareBuffersOrStrings(Object actual, List<int> expected) {
  if (actual is String) return compareText(actual, expected);
  if (actual is! List<int>) {
    return const ComparatorResult(
        'Actual result should be a Buffer or a string.');
  }
  if (actual.length != expected.length) {
    return const ComparatorResult('Buffers differ');
  }
  for (var i = 0; i < actual.length; i++) {
    if (actual[i] != expected[i]) {
      return const ComparatorResult('Buffers differ');
    }
  }
  return null;
}

/// Decoded RGBA pixels.
class _ImageData {
  final int width;
  final int height;
  final Uint8List data;
  _ImageData(this.width, this.height, this.data);
}

_ImageData _decode(String mimeType, List<int> bytes) {
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final image = switch (mimeType) {
    'image/png' => img.decodePng(data),
    'image/webp' => img.decodeWebP(data),
    _ => img.decodeJpg(data),
  };
  if (image == null) {
    throw FormatException('Could not decode image as $mimeType.');
  }
  final rgba = image.format == img.Format.uint8 && image.numChannels == 4
      ? image
      : image.convert(format: img.Format.uint8, numChannels: 4, alpha: 255);
  return _ImageData(rgba.width, rgba.height,
      Uint8List.fromList(rgba.getBytes(order: img.ChannelOrder.rgba)));
}

/// Pads [image] with transparent black up to [width] x [height].
_ImageData _padImageToSize(_ImageData image, int width, int height) {
  if (image.width == width && image.height == height) return image;
  final buffer = Uint8List(width * height * 4);
  for (var y = 0; y < image.height && y < height; y++) {
    for (var x = 0; x < image.width && x < width; x++) {
      final to = (y * width + x) * 4;
      final from = (y * image.width + x) * 4;
      buffer[to] = image.data[from];
      buffer[to + 1] = image.data[from + 1];
      buffer[to + 2] = image.data[from + 2];
      buffer[to + 3] = image.data[from + 3];
    }
  }
  return _ImageData(width, height, buffer);
}

/// Compares two images pixel by pixel, as upstream's `compareImages`.
ComparatorResult? compareImages(String mimeType, Object actualBuffer,
    List<int> expectedBuffer, ImageComparatorOptions options) {
  if (actualBuffer is! List<int>) {
    return const ComparatorResult('Actual result should be a Buffer.');
  }
  _validateBuffer(expectedBuffer, mimeType);

  var actual = _decode(mimeType, actualBuffer);
  var expected = _decode(mimeType, expectedBuffer);
  final width = expected.width > actual.width ? expected.width : actual.width;
  final height =
      expected.height > actual.height ? expected.height : actual.height;
  var sizesMismatchError = '';
  if (expected.width != actual.width || expected.height != actual.height) {
    sizesMismatchError =
        'Expected an image ${expected.width}px by ${expected.height}px, '
        'received ${actual.width}px by ${actual.height}px. ';
    actual = _padImageToSize(actual, width, height);
    expected = _padImageToSize(expected, width, height);
  }
  final diff = Uint8List(width * height * 4);
  final int count;
  final comparator = options.comparator ?? 'pixelmatch';
  if (comparator == 'ssim-cie94') {
    count = ssimCie94Compare(expected.data, actual.data, diff, width, height,
        // All dE* formulae are originally designed to have the difference
        // of 1.0 stand for a "just noticeable difference" (JND).
        maxColorDeltaE94: 1.0);
  } else if (comparator == 'pixelmatch') {
    count = pixelmatch(expected.data, actual.data, diff, width, height,
        threshold: options.threshold ?? 0.2);
  } else {
    throw ArgumentError(
        'Configuration specifies unknown comparator "$comparator"');
  }

  final maxDiffPixels1 = options.maxDiffPixels;
  final maxDiffPixels2 = options.maxDiffPixelRatio == null
      ? null
      : expected.width * expected.height * options.maxDiffPixelRatio!;
  final num maxDiffPixels;
  if (maxDiffPixels1 != null && maxDiffPixels2 != null) {
    maxDiffPixels =
        maxDiffPixels1 < maxDiffPixels2 ? maxDiffPixels1 : maxDiffPixels2;
  } else {
    maxDiffPixels = maxDiffPixels1 ?? maxDiffPixels2 ?? 0;
  }
  final ratio = (count / (expected.width * expected.height) * 100).ceil() / 100;
  final pixelsMismatchError = count > maxDiffPixels
      ? '$count pixels (ratio ${ratio.toStringAsFixed(2)} of all image '
          'pixels) are different.'
      : '';
  if (pixelsMismatchError.isNotEmpty || sizesMismatchError.isNotEmpty) {
    final diffImage = img.Image.fromBytes(
        width: width,
        height: height,
        bytes: diff.buffer,
        numChannels: 4,
        order: img.ChannelOrder.rgba);
    return ComparatorResult(sizesMismatchError + pixelsMismatchError,
        diff: img.encodePng(diffImage));
  }
  return null;
}

void _validateBuffer(List<int> buffer, String mimeType) {
  bool startsWith(List<int> magic) {
    if (buffer.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (buffer[i] != magic[i]) return false;
    }
    return true;
  }

  if (mimeType == 'image/png') {
    if (!startsWith(const [137, 80, 78, 71, 13, 10, 26, 10])) {
      throw const FormatException('Could not decode expected image as PNG.');
    }
  } else if (mimeType == 'image/jpeg') {
    if (!startsWith(const [255, 216])) {
      throw const FormatException('Could not decode expected image as JPEG.');
    }
  } else if (mimeType == 'image/webp') {
    // A WebP bitstream is a RIFF container tagged 'WEBP': "RIFF????WEBP".
    if (buffer.length < 12 ||
        ascii.decode(buffer.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
        ascii.decode(buffer.sublist(8, 12), allowInvalid: true) != 'WEBP') {
      throw const FormatException('Could not decode expected image as WEBP.');
    }
  }
}

/// Compares a string with the UTF-8 text of [expectedBuffer]; the error is a
/// line diff, `-` for expected and `+` for actual lines, with five lines of
/// context, as upstream's.
ComparatorResult? compareText(Object actual, List<int> expectedBuffer) {
  if (actual is! String) {
    return const ComparatorResult('Actual result should be a string');
  }
  var expected = utf8.decode(expectedBuffer);
  if (expected == actual) return null;
  if (!actual.endsWith('\n')) actual += '\n';
  if (!expected.endsWith('\n')) expected += '\n';
  return ComparatorResult(
      _lineDiff(expected.split('\n'), actual.split('\n'), context: 5));
}

/// A unified-style diff of two line lists, from their longest common
/// subsequence.
String _lineDiff(List<String> a, List<String> b, {required int context}) {
  final n = a.length, m = b.length;
  final lcs = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final ops = <(String, String)>[];
  var i = 0, j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && a[i] == b[j]) {
      ops.add((' ', a[i]));
      i++;
      j++;
    } else if (j < m && (i == n || lcs[i][j + 1] >= lcs[i + 1][j])) {
      ops.add(('+', b[j]));
      j++;
    } else {
      ops.add(('-', a[i]));
      i++;
    }
  }
  final keep = List<bool>.filled(ops.length, false);
  for (var k = 0; k < ops.length; k++) {
    if (ops[k].$1 == ' ') continue;
    for (var c = k - context; c <= k + context; c++) {
      if (c >= 0 && c < ops.length) keep[c] = true;
    }
  }
  final out = <String>[];
  for (var k = 0; k < ops.length; k++) {
    if (!keep[k]) continue;
    if (k > 0 && !keep[k - 1] && out.isNotEmpty) out.add('@@');
    out.add('${ops[k].$1}${ops[k].$2}');
  }
  return out.join('\n');
}
