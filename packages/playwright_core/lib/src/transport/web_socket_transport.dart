import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_protocol/playwright_protocol.dart';

import 'transport.dart';

/// What used to go to package:logging, where nothing listened: shown only
/// with PLAYWRIGHT_DEBUG set, like the browser output in posix_process.
void _debug(String message, [Object? error, StackTrace? stack]) {
  if (Platform.environment['PLAYWRIGHT_DEBUG'] == null) return;
  stderr.writeln('[WebSocketTransport] $message'
      '${error == null ? '' : ': $error'}'
      '${stack == null ? '' : '\n$stack'}');
}

/// Transport implementation that communicates over WebSocket.
///
/// This is used when connecting to an existing remote browser
/// via `connectOverCDP` or Playwright Server.
class WebSocketTransport implements ConnectionTransport {
  final WebSocket _socket;
  final String wsEndpoint;

  final _messageController = StreamController<ProtocolResponse>.broadcast();
  final _closeController = StreamController<String?>.broadcast();

  bool _closed = false;
  late final StreamSubscription _subscription;

  WebSocketTransport._(this._socket, this.wsEndpoint) {
    _subscription = _socket.listen(
      _onData,
      onDone: () {
        _onClose(_socket.closeReason);
      },
      onError: (Object error) {
        _debug('WebSocket error', error);
      },
    );
  }

  /// Connect to a WebSocket endpoint.
  static Future<WebSocketTransport> connect(
    String url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    // dart:io's WebSocket carries the headers a guarded CDP endpoint asks
    // for.
    final connecting = WebSocket.connect(url,
        headers: headers == null || headers.isEmpty ? null : headers);
    final WebSocket socket;
    try {
      socket = await connecting.timeout(timeout ?? const Duration(seconds: 30));
    } catch (e) {
      // A connection that completes after the timeout is closed, not leaked.
      unawaited(connecting
          .then((stale) => stale.close())
          .catchError((Object _) => null));
      throw PlaywrightException('Failed to connect to WebSocket: $url',
          stack: e.toString());
    }

    return WebSocketTransport._(socket, url);
  }

  void _onData(dynamic data) {
    if (data is String) {
      try {
        final json = jsonDecode(data) as Map<String, dynamic>;
        final response = ProtocolResponse.fromJson(json);

        scheduleMicrotask(() {
          if (!_messageController.isClosed) {
            _messageController.add(response);
          }
        });
      } catch (e, st) {
        _debug('Failed to parse WebSocket message', e, st);
      }
    }
  }

  void _onClose(String? reason) {
    if (_closed) return;
    _closed = true;
    _closeController.add(reason);
    _closeController.close();
    _messageController.close();
  }

  @override
  void send(ProtocolRequest message) {
    if (_closed) throw StateError('WebSocket has been closed');
    _socket.add(message.toJsonString());
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    // _onClose does the bookkeeping and announces the closure. Setting
    // _closed here first would make it return early, and the connection
    // would never hear that its transport went away — every pending command
    // would wait forever.
    await _subscription.cancel();
    await _socket.close(WebSocketStatus.normalClosure);
    _onClose(null);
  }

  @override
  Stream<ProtocolResponse> get onMessage => _messageController.stream;

  @override
  Stream<String?> get onClose => _closeController.stream;
}
