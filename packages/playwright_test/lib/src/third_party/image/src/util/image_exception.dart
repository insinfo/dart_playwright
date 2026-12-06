// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

/// An exception thrown when there was a problem in the image library.
class ImageException implements Exception {
  /// A message describing the error.
  final String message;

  ImageException(this.message);

  @override
  String toString() => 'ImageException: $message';
}
