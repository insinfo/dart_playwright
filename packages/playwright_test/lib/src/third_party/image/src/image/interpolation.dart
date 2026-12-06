// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

/// Interpolation method to use when resizing images.
enum Interpolation {
  /// Select the closest pixel. Fastest, lowest quality.
  nearest,

  /// Linearly blend between the neighboring pixels.
  linear,

  /// Cubic blend between the neighboring pixels. Slowest, highest Quality.
  cubic,

  /// Average the colors of the neighboring pixels.
  average
}
