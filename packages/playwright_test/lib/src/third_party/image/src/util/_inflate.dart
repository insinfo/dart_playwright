// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image,
// and rewritten over dart:io's zlib: package:archive's lazy decoder is gone,
// so the stream is inflated whole (dart:io checks the Adler-32 at the end,
// and fails with a FormatException as package:archive's decoder did).
import 'dart:io' as io;
import 'dart:typed_data';

import '_archive_shim.dart';
import 'image_exception.dart';

/// Inflates the zlib stream [data], keeping at most [maxLength] bytes.
Uint8List inflate(List<int> data, int maxLength) {
  final Uint8List bytes;
  try {
    bytes = _inflateAll(data);
  } on FormatException catch (e) {
    throw ImageException('Invalid compressed data: ${e.message}');
  }
  return bytes.length > maxLength
      ? Uint8List.sublistView(bytes, 0, maxLength)
      : bytes;
}

/// A stream over the inflated zlib stream [data].
InputStream inflateLazy(List<int> data) => InputStream(_inflateAll(data));

Uint8List _inflateAll(List<int> data) {
  final out = io.ZLibDecoder().convert(data);
  return out is Uint8List ? out : Uint8List.fromList(out);
}
