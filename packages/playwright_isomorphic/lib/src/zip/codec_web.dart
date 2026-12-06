import 'dart:typed_data';

import 'inflate.dart';

Uint8List inflateRawPlatform(Uint8List data, {int sizeHint = 0}) =>
    inflateRaw(data, sizeHint: sizeHint);

/// No compressor in the browser build: entries are stored.
Uint8List? deflateRawPlatform(Uint8List data) => null;
