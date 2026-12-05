import 'dart:async';

/// The web platform's `AbortController`, which upstream's API takes as the
/// `signal` option: [abort] cancels whatever was handed [signal].
///
/// ```dart
/// final controller = AbortController();
/// final done = expectLocator(button).toBeVisible(signal: controller.signal);
/// controller.abort('the dialog closed');
/// ```
class AbortController {
  /// The signal to pass to the call this controller cancels.
  final AbortSignal signal = AbortSignal._();

  /// Aborts [signal] with [reason]; a second call does nothing, as on the
  /// web.
  void abort([Object? reason]) => signal._abort(reason);
}

/// The web platform's `AbortSignal`: whether, and why, a call was cancelled.
class AbortSignal {
  AbortSignal._();

  final _aborted = Completer<Object?>();
  Object? _reason;

  /// Whether the signal was aborted.
  bool get aborted => _aborted.isCompleted;

  /// What [AbortController.abort] was given, or null.
  Object? get reason => _reason;

  /// Completes with [reason] when the signal is aborted.
  Future<Object?> get whenAborted => _aborted.future;

  void _abort(Object? reason) {
    if (aborted) return;
    _reason = reason;
    _aborted.complete(reason);
  }
}

/// How upstream's client turns an abort reason into text
/// (connection.ts#sendMessageToServer): an error's message, anything else as
/// a string. In Dart an error with a `message` (`StateError`,
/// `ArgumentError`, an exception class that has one) gives that message.
String abortReasonText(Object? reason) {
  if (reason == null) return '';
  if (reason is String) return reason;
  try {
    final message = (reason as dynamic).message;
    if (message is String) return message;
  } catch (_) {}
  return '$reason';
}

/// isomorphic/abortSignal.ts#assertionAbortedMessage.
String assertionAbortedMessage(Object? reason) {
  final detail = abortReasonText(reason);
  return 'The assertion was aborted${detail.isNotEmpty ? ': $detail' : ''}';
}
