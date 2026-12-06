import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

/// The few types upstream's `getMimeTypeForPath` is asked about most.
const _mimeTypes = {
  '.html': 'text/html',
  '.htm': 'text/html',
  '.css': 'text/css',
  '.js': 'application/javascript',
  '.mjs': 'application/javascript',
  '.json': 'application/json',
  '.txt': 'text/plain',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.pdf': 'application/pdf',
  '.xml': 'application/xml',
  '.wasm': 'application/wasm',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
};

/// utils/mimeType.ts#getMimeTypeForPath: the type of a file, by its
/// extension; null when the extension is not one of the known ones.
String? mimeTypeForPath(String path) =>
    _mimeTypes[p.extension(path).toLowerCase()];

/// elementHandle.ts#determineScreenshotType: an explicit [type] wins, then
/// the extension of [path], then PNG.
String determineScreenshotType({String? type, String? path}) {
  if (type != null) return type;
  if (path != null) {
    final mimeType = mimeTypeForPath(path);
    switch (mimeType) {
      case 'image/png':
        return 'png';
      case 'image/jpeg':
        return 'jpeg';
      case 'image/webp':
        return 'webp';
    }
    throw PlaywrightException('path: unsupported mime type "$mimeType"');
  }
  return 'png';
}
