// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

import '../../color/color.dart';
import '../decode_info.dart';

class JpegInfo implements DecodeInfo {
  @override
  int width = 0;
  @override
  int height = 0;
  @override
  int get numFrames => 1;
  @override
  Color? get backgroundColor => null;

  /// The number of components in the image
  int numComponents = 0;
}
