import 'package:playwright_core/src/server/core_events.dart' as core;
import 'package:playwright_core/src/server/core_page.dart' show coreEventPage;
import 'package:playwright_core/src/server/core_worker.dart';

import 'page.dart';
import 'worker.dart';

/// Where a console message was produced in the page.
typedef ConsoleMessageLocation = ({
  String url,
  int lineNumber,
  int columnNumber,
});

/// Represents a console message from the page.
abstract class ConsoleMessage {
  /// The type of the message.
  ///
  /// One of `log`, `debug`, `info`, `error`, `warning`, `dir`, `dirxml`,
  /// `table`, `trace`, `clear`, `startGroup`, `startGroupCollapsed`,
  /// `endGroup`, `assert`, `profile`, `profileEnd`, `count`, `timeEnd`.
  /// Chromium's `Log` domain can additionally report `verbose`.
  String type();

  /// The text of the message, as devtools would render it: the arguments of
  /// the `console.*` call joined by spaces.
  String text();

  /// The script URL and 0-based position the message came from.
  ConsoleMessageLocation location();

  /// The worker that logged the message, or null when the page did.
  ///
  /// A worker's console is channelled through its page, the way upstream does
  /// it, so `page.on('console')` reports both and this is what tells them
  /// apart.
  Worker? worker();

  /// The page the message was logged in (for a worker's message, the page
  /// that owns the worker), or null when it is not known.
  Page? page();

  /// When the message was logged, in milliseconds since the epoch.
  double timestamp();
}

class ConsoleMessageImpl implements ConsoleMessage {
  final core.CoreConsoleMessage _message;

  /// One public message per engine message: the page, its context and the
  /// worker all hand out the same object, as upstream's.
  factory ConsoleMessageImpl(core.CoreConsoleMessage message) =>
      _instances[message] ??= ConsoleMessageImpl._(message);

  ConsoleMessageImpl._(this._message);

  static final _instances = Expando<ConsoleMessageImpl>('ConsoleMessage');

  @override
  String type() => _message.type;

  @override
  String text() => _message.text;

  @override
  ConsoleMessageLocation location() => (
        url: _message.location.url,
        lineNumber: _message.location.lineNumber,
        columnNumber: _message.location.columnNumber,
      );

  @override
  Worker? worker() {
    final core = _message.worker;
    return core is CoreWorker ? WorkerImpl.forCore(core) : null;
  }

  @override
  Page? page() {
    final page = coreEventPage[_message];
    return page == null ? null : PageImpl.forCore(page);
  }

  @override
  double timestamp() => _message.timestamp;

  /// The message's text, as upstream's console message inspects.
  @override
  String toString() => text();
}
