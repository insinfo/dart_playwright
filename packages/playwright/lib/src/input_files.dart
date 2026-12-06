import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

import 'api_request.dart' show FilePayload;

/// Upstream's cap on in-memory files, which travel to the page as base64.
const fileUploadSizeLimit = 50 * 1024 * 1024;

/// What `setInputFiles` was given, sorted the way upstream's
/// `convertInputFiles` sorts it: local files, one local directory, or
/// in-memory payloads. Exactly one of the three is set.
class InputFiles {
  final List<String>? localPaths;
  final String? localDirectory;
  final List<FilePayload>? payloads;

  const InputFiles._({this.localPaths, this.localDirectory, this.payloads});

  /// How many files the input ends up holding, for the `multiple` check; a
  /// directory counts as one, as upstream counts it.
  int get count =>
      localPaths?.length ?? (localDirectory != null ? 1 : payloads!.length);
}

/// Normalizes the `files` argument of the `setInputFiles` family.
///
/// [files] is a path (`String`), a [FilePayload], or a list of either; paths
/// and payloads cannot be mixed. A path to a directory uploads it to a
/// `webkitdirectory` input, and only one directory may be passed. An empty
/// list clears the input.
Future<InputFiles> convertInputFiles(Object files) async {
  final List<Object?> items = files is List ? List.of(files) : [files];
  for (final item in items) {
    if (item is! String && item is! FilePayload) {
      throw ArgumentError.value(
          files, 'files', 'expected a path, a FilePayload or a list of either');
    }
  }

  if (items.any((item) => item is String)) {
    if (!items.every((item) => item is String)) {
      throw PlaywrightException('File paths cannot be mixed with buffers');
    }
    List<String>? localPaths;
    String? localDirectory;
    for (final item in items.cast<String>()) {
      final type = await FileSystemEntity.type(item);
      if (type == FileSystemEntityType.notFound) {
        throw PlaywrightException(
            "ENOENT: no such file or directory, stat '$item'");
      }
      final resolved = p.normalize(File(item).absolute.path);
      if (type == FileSystemEntityType.directory) {
        if (localDirectory != null) {
          throw PlaywrightException('Multiple directories are not supported');
        }
        localDirectory = resolved;
      } else {
        (localPaths ??= []).add(resolved);
      }
    }
    if ((localPaths?.isNotEmpty ?? false) && localDirectory != null) {
      throw PlaywrightException(
          'File paths must be all files or a single directory');
    }
    return InputFiles._(localPaths: localPaths, localDirectory: localDirectory);
  }

  final payloads = items.cast<FilePayload>();
  final size =
      payloads.fold<int>(0, (total, payload) => total + payload.buffer.length);
  if (size >= fileUploadSizeLimit) {
    throw PlaywrightException('Cannot set buffer larger than 50Mb, please '
        'write it to a file and pass its path instead.');
  }
  return InputFiles._(payloads: payloads);
}
