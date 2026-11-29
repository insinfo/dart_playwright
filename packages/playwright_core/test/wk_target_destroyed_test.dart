import 'dart:async';
import 'dart:convert';

import 'package:playwright_core/src/server/webkit/wk_connection.dart';
import 'package:playwright_core/src/transport/transport.dart';
import 'package:playwright_protocol/playwright_protocol.dart';
import 'package:test/test.dart';

/// A WebKit whose page target takes every command and answers none of them:
/// the shape of a web process that hung and is about to be reported crashed.
///
/// The pageProxy-level wrapper (`Target.sendMessageToTarget`) is still
/// acknowledged, as the UI process does; only the target stays silent.
class _SilentTarget implements ConnectionTransport {
  final _messages = StreamController<ProtocolResponse>.broadcast();
  final _close = StreamController<String?>.broadcast();

  @override
  Stream<ProtocolResponse> get onMessage => _messages.stream;

  @override
  Stream<String?> get onClose => _close.stream;

  /// The id of the last command sent to the page target.
  int? lastInnerId;

  @override
  void send(ProtocolRequest message) {
    if (message.method == 'Target.sendMessageToTarget') {
      final inner = jsonDecode(message.params!['message'] as String) as Map;
      lastInnerId = inner['id'] as int;
    }
    scheduleMicrotask(() => _messages.add(
        ProtocolResponse(id: message.id, result: const <String, dynamic>{})));
  }

  void event(String method, Map<String, dynamic> params) => _messages.add(
      ProtocolResponse(method: method, params: params, pageProxyId: 'proxy-1'));

  @override
  Future<void> close() async {
    await _messages.close();
    await _close.close();
  }
}

void main() {
  // The CI hang behind "Tracing [webkit] Deve registrar o erro de uma acao que
  // falhou": the web process stopped answering right after the navigation,
  // WebKit reported `Target.targetDestroyed` with `crashed: true`, and the
  // `Runtime.evaluate` that was in flight was never rejected, so the click
  // waiting on it outlived its 300 ms timeout by three minutes. Upstream's
  // `WKSession.dispose` rejects every pending callback of the target.
  late _SilentTarget transport;
  late WkPageProxySession session;

  setUp(() async {
    transport = _SilentTarget();
    session = WkConnection(transport).pageProxySession('proxy-1');
    transport.event('Target.targetCreated', {
      'targetInfo': {'targetId': 'page-2', 'type': 'page'},
    });
    await session.waitForTarget();
  });

  tearDown(() => transport.close());

  test('a crashed target fails what was pending in it, and what comes after',
      () async {
    final pending =
        session.sendToTarget('Runtime.evaluate', {'expression': '1'});
    await pumpEventQueue();
    transport.event(
        'Target.targetDestroyed', {'targetId': 'page-2', 'crashed': true});

    await expectLater(
        pending.timeout(const Duration(seconds: 5)),
        throwsA(isA<PlaywrightException>()
            .having((e) => e.message, 'message', 'Target crashed')));
    await expectLater(
        session.sendToTarget('Runtime.evaluate', {'expression': '2'}),
        throwsA(isA<PlaywrightException>()
            .having((e) => e.message, 'message', 'Target crashed')));
  });

  test('a target that is closed fails what was pending in it', () async {
    final pending = session.sendToTarget('Network.getResponseBody');
    await pumpEventQueue();
    transport.event('Target.targetDestroyed', {'targetId': 'page-2'});

    await expectLater(
        pending.timeout(const Duration(seconds: 5)),
        throwsA(isA<PlaywrightException>().having((e) => e.message, 'message',
            'Target page, context or browser has been closed')));
  });

  test('the page proxy going away fails what was pending in its target',
      () async {
    final pending = session.sendToTarget('Runtime.callFunctionOn');
    await pumpEventQueue();
    session.onClosed();

    await expectLater(pending.timeout(const Duration(seconds: 5)),
        throwsA(isA<PlaywrightException>()));
  });

  test('an answered command is no longer pending', () async {
    final answered = session.sendToTarget('Page.enable');
    await pumpEventQueue();
    // The answer comes back wrapped, as WebKit sends it.
    transport.event('Target.dispatchMessageFromTarget', {
      'targetId': 'page-2',
      'message': jsonEncode({'id': transport.lastInnerId, 'result': {}}),
    });
    expect(await answered, isEmpty);
    transport.event(
        'Target.targetDestroyed', {'targetId': 'page-2', 'crashed': true});
    await pumpEventQueue();
  });
}
