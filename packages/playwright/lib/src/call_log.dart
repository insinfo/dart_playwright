import 'dart:async';

import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

/// The log of one API call: what the action machinery was doing while it
/// waited, which upstream appends to the error as `Call log:`.
///
/// Upstream keeps it in the call's `metadata.log`, fed by `progress.log`;
/// here the calls are plain Dart, so the log travels in the zone the public
/// method opened (see [runWithCallLog]) and the polling code adds to it with
/// [logToCall]. A public method that calls another one (`check` clicks)
/// shares the outer call's log, as upstream's nested progress does.
class CallLog {
  final List<String> _lines = [];

  /// The lines logged so far, in order.
  List<String> get lines => List.unmodifiable(_lines);

  void log(String line) => _lines.add(line);

  String? _lastResolution;

  /// Logs a `locator resolved to ...` line, unless it says what the last one
  /// did: upstream resolves once and retries on that element, so it names
  /// the element again only when a new one turns up.
  void logResolution(String line) {
    if (line == _lastResolution) return;
    _lastResolution = line;
    _lines.add(line);
  }

  /// The `Call log:` block upstream's client appends to an error message,
  /// or an empty string when nothing was logged.
  String format() {
    if (!_lines.any((line) => line.isNotEmpty)) return '';
    return '\nCall log:\n${compressCallLog(_lines).join('\n')}';
  }
}

const _callLogKey = #playwrightCallLog;

/// The log of the call running in this zone, or null outside one.
CallLog? get currentCallLog => Zone.current[_callLogKey] as CallLog?;

/// Runs [body] with a call log of its own, unless one is already running.
Future<T> runWithCallLog<T>(Future<T> Function() body) {
  if (currentCallLog != null) return body();
  final log = CallLog();
  return runZoned(() async {
    try {
      return await body();
    } on PlaywrightException catch (error) {
      // connection.ts#formatCallLog: every failed call carries its log, not
      // only the timeouts, which already wrote it.
      if (!error.message.contains('\nCall log:')) {
        error.message += log.format();
      }
      rethrow;
    }
  }, zoneValues: {_callLogKey: log});
}

/// Adds [line] to the log of the current call, when there is one.
void logToCall(String line) => currentCallLog?.log(line);

/// The `Call log:` block of the current call, or an empty string.
String formatCurrentCallLog() => currentCallLog?.format() ?? '';

/// Ports upstream's `callLog.ts#compressCallLog`: runs of a repeated block of
/// lines (a retry loop) are printed once, prefixed with `N ×`, and every line
/// gets the `  - ` bullet.
List<String> compressCallLog(List<String> log) {
  final lines = <String>[];
  for (final block in _findRepeatedSubsequences(log)) {
    for (var i = 0; i < block.sequence.length; i++) {
      final line = block.sequence[i];
      final leading = RegExp(r'^\s*').firstMatch(line)?.group(0) ?? '';
      final whitespacePrefix = '  $leading';
      final countPrefix = '${block.count} × ';
      if (block.count > 1 && i == 0) {
        lines.add('$whitespacePrefix$countPrefix${line.trim()}');
      } else if (block.count > 1) {
        lines.add(
            '$whitespacePrefix${' ' * (countPrefix.length - 2)}- ${line.trim()}');
      } else {
        lines.add('$whitespacePrefix- ${line.trim()}');
      }
    }
  }
  return lines;
}

List<({List<String> sequence, int count})> _findRepeatedSubsequences(
    List<String> s) {
  final n = s.length;
  final result = <({List<String> sequence, int count})>[];
  bool equalAt(int a, int b, int length) {
    for (var j = 0; j < length; j++) {
      if (s[a + j] != s[b + j]) return false;
    }
    return true;
  }

  var i = 0;
  while (i < n) {
    var maxRepeatCount = 1;
    var maxRepeatLength = 1;
    for (var p = 1; p <= n - i; p++) {
      var k = 1;
      while (i + p * (k + 1) <= n && equalAt(i, i + p * k, p)) {
        k++;
      }
      if (k > 1 && k * p > maxRepeatCount * maxRepeatLength) {
        maxRepeatCount = k;
        maxRepeatLength = p;
      }
    }
    result.add(
        (sequence: s.sublist(i, i + maxRepeatLength), count: maxRepeatCount));
    i += maxRepeatLength * maxRepeatCount;
  }
  return result;
}
