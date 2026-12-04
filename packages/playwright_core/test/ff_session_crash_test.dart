import 'dart:async';

import 'package:playwright_core/src/server/firefox/ff_connection.dart';
import 'package:playwright_core/src/transport/transport.dart';
import 'package:playwright_protocol/playwright_protocol.dart';
import 'package:test/test.dart';

/// A Juggler that takes every command and answers none: all that matters
/// here is what the session says before anything reaches the wire.
class _Silent implements ConnectionTransport {
  final _messages = StreamController<ProtocolResponse>.broadcast();
  final _close = StreamController<String?>.broadcast();

  @override
  Stream<ProtocolResponse> get onMessage => _messages.stream;

  @override
  Stream<String?> get onClose => _close.stream;

  @override
  void send(ProtocolRequest message) {}

  @override
  Future<void> close() async {
    await _messages.close();
    await _close.close();
  }
}

Future<Object?> _errorOf(Future<Object?> Function() action) async {
  try {
    await action();
  } catch (error) {
    return error;
  }
  return null;
}

void main() {
  // Juggler destroys a crashed page's target right after `Page.crashed`, so
  // the session is usually closed by the time the next action is sent. That
  // action must still report the crash (ffConnection.ts#send checks
  // `_crashed` first), not a closed session.
  test('a crashed session that then closed still says it crashed', () async {
    final transport = _Silent();
    final connection = FfConnection(transport);
    final session = connection.createSession('page-1');
    session.markAsCrashed();
    connection.closeSession('page-1');

    final error = await _errorOf(() => session.send('Runtime.evaluate'));
    expect('$error', contains('Target crashed'));
    await transport.close();
  });

  test('a session that closed without crashing says it closed', () async {
    final transport = _Silent();
    final connection = FfConnection(transport);
    final session = connection.createSession('page-1');
    connection.closeSession('page-1');

    final error = await _errorOf(() => session.send('Runtime.evaluate'));
    expect(
        '$error', contains('Target page, context or browser has been closed'));
    await transport.close();
  });
}
