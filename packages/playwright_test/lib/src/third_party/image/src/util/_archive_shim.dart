// The few package:archive names the copied package:image code uses, on top
// of dart:io's zlib (which package:archive also used on the VM) and the
// crc32 of package:playwright_isomorphic. Not part of package:image.
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:playwright_isomorphic/zip.dart' as zip;

/// package:archive's `getCrc32`.
int getCrc32(List<int> bytes, [int crc = 0]) => zip.crc32(bytes, crc);

/// package:archive's exception for invalid compressed data.
class ArchiveException extends FormatException {
  ArchiveException(super.message);
}

/// package:archive's `ZLibEncoder`: the zlib format (header, deflate,
/// Adler-32).
class ZLibEncoder {
  const ZLibEncoder();

  Uint8List encodeBytes(List<int> data, {int? level}) =>
      _bytes(io.ZLibEncoder(level: level ?? 6).convert(data));

  List<int> encode(List<int> data, {int? level}) =>
      encodeBytes(data, level: level);
}

/// The part of package:archive's `InputStream` the PNG decoder reads image
/// rows with.
class InputStream {
  final Uint8List _bytes;
  int _position = 0;

  InputStream(this._bytes);

  int readByte() {
    if (_position >= _bytes.length) {
      throw ArchiveException('unexpected end of compressed data');
    }
    return _bytes[_position++];
  }

  /// At most [count] bytes: fewer at the end of the data.
  InputStream readBytes(int count) {
    final end =
        _position + count > _bytes.length ? _bytes.length : _position + count;
    final chunk = InputStream(Uint8List.sublistView(_bytes, _position, end));
    _position = end;
    return chunk;
  }

  Uint8List toUint8List() => Uint8List.sublistView(_bytes, _position);

  void closeSync() {}
}

Uint8List _bytes(List<int> data) =>
    data is Uint8List ? data : Uint8List.fromList(data);
