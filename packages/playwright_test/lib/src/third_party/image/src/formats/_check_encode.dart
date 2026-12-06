// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

import '../image/image.dart';
import '../util/image_exception.dart';

/// Throws an [ImageException] if [image] has no pixels to encode.
void checkEncode(Image image) {
  if (image.width < 1 || image.height < 1 || image.data == null) {
    throw ImageException('Cannot encode an empty image');
  }
}
