import 'dart:io';
import 'dart:typed_data';

/// Raw DEFLATE through the VM's zlib: fast, and what archive did there too.
Uint8List inflateRawPlatform(Uint8List data, {int sizeHint = 0}) {
  final out = ZLibDecoder(raw: true).convert(data);
  return out is Uint8List ? out : Uint8List.fromList(out);
}

/// Null when the platform has no compressor (then entries are stored).
Uint8List? deflateRawPlatform(Uint8List data) {
  final out = ZLibEncoder(raw: true, level: 6).convert(data);
  return out is Uint8List ? out : Uint8List.fromList(out);
}
