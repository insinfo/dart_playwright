import 'package:playwright_core/src/server/core_element_handle.dart';
import 'package:playwright_core/src/server/core_page.dart' show CoreFileChooser;
import 'package:playwright_protocol/playwright_protocol.dart';

import 'api_request.dart' show FilePayload;
import 'element_handle.dart';
import 'frame.dart';
import 'input_files.dart';
import 'locator.dart' show Locator;
import 'page.dart';

/// A file chooser the page opened.
///
/// Reaching one at all means interception is on; see [Page.onFileChooser].
/// With interception off the browser shows its own dialog and automation has
/// no say in it.
abstract class FileChooser {
  /// The page that opened the chooser.
  Page page();

  /// A handle to the `<input type=file>` that asked for the files.
  ElementHandle element();

  /// Whether the input accepts more than one file.
  ///
  /// True for `multiple` and for `webkitdirectory`, as upstream counts it.
  bool isMultiple();

  /// Set the files of the input.
  ///
  /// [files] takes what [Locator.setInputFiles] takes: file paths, in-memory
  /// [FilePayload]s, or a directory for a `webkitdirectory` input. Paths are
  /// resolved by the browser process, so the files have to exist where the
  /// browser runs. Pass an empty list to clear the input.
  Future<void> setFiles(Object files, {Duration? timeout});
}

class FileChooserImpl implements FileChooser {
  final Page _page;
  final CoreFileChooser _chooser;
  final Future<void> Function(List<String> paths) _setFiles;

  FileChooserImpl(this._page, this._chooser, this._setFiles);

  @override
  Page page() => _page;

  @override
  ElementHandle element() {
    final element = _chooser.element;
    if (element is! CoreElementHandle) {
      throw PlaywrightException(
          'The file chooser did not report a DOM element');
    }
    // The chooser does not say which frame the input is in; the main frame
    // is right for the common case, and an input in a child frame still
    // reads fine (the frame only matters to the actions).
    return ElementHandleImpl(element,
        frame: _page.mainFrame() is FrameImpl
            ? _page.mainFrame() as FrameImpl
            : null);
  }

  @override
  bool isMultiple() => _chooser.isMultiple;

  @override
  Future<void> setFiles(Object files, {Duration? timeout}) async {
    // Plain file paths go straight to the engine, which also reaches an
    // input in a child frame; payloads, directories and clearing go through
    // the element, as upstream's `setFiles` does for everything.
    if (files is String || (files is List<String> && files.isNotEmpty)) {
      final items = await convertInputFiles(files);
      final paths = items.localPaths;
      if (paths != null) return _setFiles(paths);
    }
    await element().setInputFiles(files, timeout: timeout);
  }
}
