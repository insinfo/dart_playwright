// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

import '../util/image_exception.dart';

/// Runs [decode], converting any error other than an [ImageException] into
/// one, so malformed data only ever throws an [ImageException].
T guardDecode<T>(T Function() decode) {
  try {
    return decode();
  } catch (e) {
    if (e is ImageException) {
      rethrow;
    }
    throw ImageException('Invalid image data: $e');
  }
}
