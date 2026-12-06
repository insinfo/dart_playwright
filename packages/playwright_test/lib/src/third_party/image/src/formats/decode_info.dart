// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

import '../color/color.dart';

/// Provides information about the image being decoded.
abstract class DecodeInfo {
  /// The width of the image canvas.
  int get width;

  /// The height of the image canvas.
  int get height;

  /// The suggested background color of the canvas.
  Color? get backgroundColor;

  /// The number of frames that can be decoded.
  int get numFrames;
}
