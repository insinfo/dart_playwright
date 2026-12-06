// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

/// Annotates a function or class that's for internal use within the image
/// library and is not to be exported as part of the main API.
const internal = _Internal();

class _Internal {
  const _Internal();
}
