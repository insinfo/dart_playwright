import 'dart:async';
import 'dart:convert';
import 'package:playwright_protocol/playwright_protocol.dart';
import '../../transport/transport.dart';

/// A session scoped to a WebKit pageProxy.
///
/// WebKit's protocol has two layers:
/// - pageProxy-level messages carry a top-level `pageProxyId` on the wire.
/// - page (target) level messages are wrapped in `Target.sendMessageToTarget`
///   and responses/events come back via `Target.dispatchMessageFromTarget`.
/// What an execution context needs from a WebKit session: a way to send a
/// target-scoped command.
///
/// Two things answer it — [WkPageProxySession], which wraps the command in
/// `Target.sendMessageToTarget`, and [WkWorkerSession], which wraps it in
/// `Worker.sendMessageToWorker`. Upstream has a single `WKSession` taking the
/// raw send as a callback; the split here keeps both dispatch paths typed.
abstract class WkTargetSession extends EventEmitter {
  Future<Map<String, dynamic>> sendToTarget(String method,
      [Map<String, dynamic>? params]);
}

class WkPageProxySession extends WkTargetSession {
  final WkConnection connection;
  final String pageProxyId;

  String? targetId;
  bool targetIsPaused = false;
  final _targetCompleter = Completer<String>();

  bool _isClosed = false;
  bool get isClosed => _isClosed;

  /// The commands still waiting for an answer, by the target they went to.
  ///
  /// A target that goes away answers nothing that was pending in it: when the
  /// web process crashes, or is torn down, WebKit just reports
  /// `Target.targetDestroyed`. Upstream's `WKSession.dispose` rejects every
  /// callback of the session at that point; without the same here an
  /// evaluation that was in flight when the renderer died waits forever.
  final _pendingByTarget = <String, Set<int>>{};

  /// Why each destroyed target is gone, so a command sent to it afterwards
  /// fails at once instead of going out to nobody.
  final _goneTargets = <String, String>{};

  WkPageProxySession(this.connection, this.pageProxyId);

  // ------------------------------------------------------ provisional target

  /// The target a cross-process navigation is loading into, until WebKit
  /// commits it (`Target.didCommitProvisionalTarget`) or drops it.
  ///
  /// wkProvisionalPage.ts: WebKit swaps the web process on a navigation to
  /// another site (and on a `Cross-Origin-Opener-Policy` response). The new
  /// target knows nothing of the page's state, so [_replayState] sends it
  /// what the current one was told, and only its network events reach the
  /// page before the commit.
  String? provisionalTargetId;

  /// The id of the page's main frame, which the provisional target's network
  /// events are attributed to: its own main frame has another id until the
  /// commit (`overrideFrameId` upstream).
  String? Function()? mainFrameId;

  /// The target each request lives in, for the commands that act on one
  /// (interception, response body): a provisional target's request must be
  /// answered there.
  final _requestTargets = <String, String>{};

  /// The commands that put state into a target, in the order they were last
  /// sent, keyed so that a later command replaces what it overrides.
  final _state = <String, ({String method, Map<String, dynamic>? params})>{};

  static const _stateMethods = {
    'Page.enable',
    'Runtime.enable',
    'Console.enable',
    'Network.enable',
    'Worker.enable',
    'Page.setBootstrapScript',
    'Page.overrideUserAgent',
    'Page.overrideUserPreference',
    'Page.overrideSetting',
    'Page.setEmulatedMedia',
    'Page.setForcedColors',
    'Page.setTimeZone',
    'Page.setScreenSizeOverride',
    'Page.setTouchEmulationEnabled',
    'Page.setInterceptFileChooserDialog',
    'Page.setBypassCSP',
    'Page.setDefaultBackgroundColorOverride',
    'Network.setExtraHTTPHeaders',
    'Network.setInterceptionEnabled',
    'Network.setResourceCachingDisabled',
    'Network.setEmulateOfflineState',
    'Network.addInterception',
    'Network.removeInterception',
    'Runtime.addBinding',
    // Worlds are per process: a provisional page gets the utility world too
    // (wkPage.ts#_initializeSession).
    'Page.createUserWorld',
  };

  void _recordState(String method, Map<String, dynamic>? params) {
    if (!_stateMethods.contains(method)) return;
    switch (method) {
      case 'Network.addInterception':
      case 'Network.removeInterception':
        final key = 'interception:${params?['url']}:${params?['stage']}:'
            '${params?['isRegex']}';
        _state.remove(key);
        if (method == 'Network.addInterception') {
          _state[key] = (method: method, params: params);
        }
        return;
      case 'Page.overrideUserPreference':
      case 'Runtime.addBinding':
        final key = '$method:${params?['name']}';
        _state.remove(key);
        _state[key] = (method: method, params: params);
        return;
      case 'Page.overrideSetting':
        final key = '$method:${params?['setting']}';
        _state.remove(key);
        _state[key] = (method: method, params: params);
        return;
    }
    _state.remove(method);
    _state[method] = (method: method, params: params);
  }

  /// Sends [target] everything the current target was told, then lets it
  /// run: wkPage.ts#_initializeSession for a provisional page.
  Future<void> _replayState(String target, {required bool resume}) async {
    try {
      await Future.wait([
        for (final command in _state.values.toList())
          _sendTo(target, command.method, command.params)
              .catchError((Object _) => <String, dynamic>{}),
      ]);
    } finally {
      if (resume && !_isClosed) {
        send('Target.resume', {'targetId': target})
            .catchError((Object _) => <String, dynamic>{});
      }
    }
  }

  /// Completes with the targetId of the first page target in this proxy.
  Future<String> waitForTarget(
      {Duration timeout = const Duration(seconds: 30)}) {
    return _targetCompleter.future.timeout(timeout, onTimeout: () {
      throw PlaywrightException(
          'Timeout waiting for WebKit target in pageProxy $pageProxyId');
    });
  }

  /// Send a pageProxy-level command (carries `pageProxyId` on the wire).
  Future<Map<String, dynamic>> send(String method,
      [Map<String, dynamic>? params]) {
    if (_isClosed)
      throw TargetClosedException(
          'Target page, context or browser has been closed');
    return connection.sendMessage(method, params, pageProxyId: pageProxyId);
  }

  /// Send a page-level command, wrapped in `Target.sendMessageToTarget`.
  ///
  /// A command about one request goes to the target the request lives in.
  /// A command that sets state is also sent to the provisional target, if
  /// there is one, and remembered for the next.
  @override
  Future<Map<String, dynamic>> sendToTarget(String method,
      [Map<String, dynamic>? params]) {
    if (_isClosed)
      throw TargetClosedException(
          'Target page, context or browser has been closed');
    final requestId = params?['requestId'];
    final tid =
        (requestId is String ? _requestTargets[requestId] : null) ?? targetId;
    if (tid == null) {
      throw PlaywrightException('No target attached to pageProxy $pageProxyId');
    }
    _recordState(method, params);
    final provisional = provisionalTargetId;
    if (provisional != null &&
        provisional != tid &&
        _stateMethods.contains(method)) {
      _sendTo(provisional, method, params)
          .catchError((Object _) => <String, dynamic>{});
    }
    return _sendTo(tid, method, params);
  }

  Future<Map<String, dynamic>> _sendTo(
      String tid, String method, Map<String, dynamic>? params) {
    final gone = _goneTargets[tid];
    // A future, not a throw: callers chain `.catchError` on this, which a
    // synchronous throw would bypass.
    if (gone != null) return Future.error(PlaywrightException(gone));
    final id = connection.nextId();
    final completer = connection.registerCallback(id);
    final pending = _pendingByTarget.putIfAbsent(tid, () => <int>{})..add(id);
    completer.future.whenComplete(() => pending.remove(id)).ignore();

    final inner = <String, dynamic>{
      'id': id,
      'method': method,
      if (params != null) 'params': params,
    };

    send('Target.sendMessageToTarget', {
      'targetId': tid,
      'message': jsonEncode(inner),
    }).catchError((Object e) {
      // If the wrapper itself fails, fail the inner call too.
      final pending = connection.takeCallback(id);
      if (pending != null && !pending.isCompleted) {
        pending.completeError(e);
      }
      return <String, dynamic>{};
    });

    return completer.future;
  }

  /// Dispatches a pageProxy-scoped protocol message to this session.
  void dispatch(ProtocolResponse response) {
    final method = response.method;
    if (method == null) return;

    if (method == 'Target.targetCreated') {
      final targetInfo =
          response.params?['targetInfo'] as Map<String, dynamic>?;
      if (targetInfo != null &&
          targetInfo['type'] == 'page' &&
          targetInfo['isProvisional'] == true &&
          targetId != null) {
        final provisional = targetInfo['targetId'] as String;
        provisionalTargetId = provisional;
        _replayState(provisional, resume: targetInfo['isPaused'] == true)
            .ignore();
        return;
      }
      if (targetInfo != null && targetInfo['type'] == 'page') {
        targetId = targetInfo['targetId'] as String?;
        targetIsPaused = targetInfo['isPaused'] == true;
        if (!_targetCompleter.isCompleted && targetId != null) {
          _targetCompleter.complete(targetId);
        }
      }
      emit(method, response.params);
      return;
    }

    if (method == 'Target.didCommitProvisionalTarget') {
      final newTarget = response.params?['newTargetId'] as String?;
      if (newTarget != null) {
        if (newTarget == provisionalTargetId) provisionalTargetId = null;
        targetId = newTarget;
      }
      emit(method, response.params);
      return;
    }

    if (method == 'Target.targetDestroyed') {
      final destroyed = response.params?['targetId'] as String?;
      if (destroyed != null) {
        if (destroyed == provisionalTargetId) {
          // The provisional load was dropped: the page stays where it was.
          provisionalTargetId = null;
          _requestTargets.removeWhere((_, target) => target == destroyed);
          _rejectPending(destroyed, _closedMessage);
          emit('provisionalTargetDestroyed', response.params);
          return;
        }
        _requestTargets.removeWhere((_, target) => target == destroyed);
        // The target a cross-process navigation left behind: what was
        // pending there ran in documents that are gone, which is what the
        // callers retry on.
        final leftBehind = targetId != null && destroyed != targetId;
        _rejectPending(
            destroyed,
            response.params?['crashed'] == true
                ? 'Target crashed'
                : leftBehind
                    ? 'Inspected target navigated or closed'
                    : _closedMessage);
      }
      emit(method, response.params);
      return;
    }

    if (method == 'Target.dispatchMessageFromTarget') {
      final messageStr = response.params?['message'] as String?;
      if (messageStr == null) return;
      final inner = jsonDecode(messageStr) as Map<String, dynamic>;
      final innerId = inner['id'] as int?;
      if (innerId != null) {
        final completer = connection.takeCallback(innerId);
        if (completer != null && !completer.isCompleted) {
          final error = inner['error'];
          if (error != null) {
            // The target answered with an error: a protocol error, as
            // upstream's `ProtocolError` of type 'error'.
            final map = error as Map<String, dynamic>;
            completer.completeError(ProtocolException(
                map['message'] as String? ?? 'Unknown protocol error',
                code: (map['code'] as num?)?.toInt()));
          } else {
            completer
                .complete((inner['result'] as Map<String, dynamic>?) ?? {});
          }
        }
      } else if (inner['method'] != null) {
        final from = response.params?['targetId'] as String?;
        final event = inner['method'] as String;
        final params = inner['params'];
        if (from != null && from == provisionalTargetId && from != targetId) {
          _dispatchProvisional(from, event, params);
          return;
        }
        // An event of a target the page left behind is no news of the page.
        if (from != null && targetId != null && from != targetId) return;
        // Page-level event (e.g. Page.loadEventFired, Runtime.*).
        emit(event, params);
      }
      return;
    }

    emit(method, response.params);
  }

  /// wkProvisionalPage.ts: before the commit only the provisional target's
  /// network events reach the page, attributed to the page's main frame.
  void _dispatchProvisional(String from, String event, dynamic params) {
    if (!event.startsWith('Network.') || params is! Map<String, dynamic>) {
      return;
    }
    final requestId = params['requestId'];
    if (requestId is String) _requestTargets[requestId] = from;
    final mainFrame = mainFrameId?.call();
    final rewritten = <String, dynamic>{
      ...params,
      if (params['frameId'] != null && mainFrame != null) 'frameId': mainFrame,
      'provisional': true,
    };
    emit(event, rewritten);
  }

  /// Upstream's TargetClosedError message.
  static const _closedMessage =
      'Target page, context or browser has been closed';

  /// Fails every command still pending in [target], which will never answer
  /// them, and every command sent to it from now on.
  void _rejectPending(String target, String reason) {
    _goneTargets[target] = reason;
    final ids = _pendingByTarget.remove(target);
    if (ids == null) return;
    for (final id in ids.toList()) {
      final completer = connection.takeCallback(id);
      if (completer == null || completer.isCompleted) continue;
      // ignore(): the caller may have stopped waiting already (an action
      // that ran out its timeout); that must not become an unhandled error.
      completer.future.ignore();
      completer.completeError(PlaywrightException(reason));
    }
  }

  void onClosed() {
    if (_isClosed) return;
    _isClosed = true;
    for (final target in _pendingByTarget.keys.toList()) {
      _rejectPending(target, _closedMessage);
    }
    emit('closed');
  }
}

/// A session with a WebKit worker.
///
/// The worker has no target of its own: commands go out as a JSON string in
/// `Worker.sendMessageToWorker` on the page session, and replies and events
/// come back in `Worker.dispatchMessageFromWorker`. Ids are minted inside the
/// tunnel, so they cannot collide with the connection's.
class WkWorkerSession extends WkTargetSession {
  final WkPageProxySession pageSession;
  final String workerId;

  final _callbacks = <int, Completer<Map<String, dynamic>>>{};
  int _lastId = 0;
  bool _isClosed = false;

  WkWorkerSession(this.pageSession, this.workerId);

  @override
  Future<Map<String, dynamic>> sendToTarget(String method,
      [Map<String, dynamic>? params]) {
    if (_isClosed)
      throw TargetClosedException(
          'Target page, context or browser has been closed');
    final id = ++_lastId;
    final completer = Completer<Map<String, dynamic>>();
    _callbacks[id] = completer;
    pageSession.sendToTarget('Worker.sendMessageToWorker', {
      'workerId': workerId,
      'message': jsonEncode({
        'id': id,
        'method': method,
        if (params != null) 'params': params,
      }),
    }).catchError((Object error) {
      final pending = _callbacks.remove(id);
      if (pending != null && !pending.isCompleted) {
        pending.completeError(error);
      }
      return <String, dynamic>{};
    });
    return completer.future;
  }

  /// Feeds one message that arrived in `Worker.dispatchMessageFromWorker`.
  void dispatchMessage(Map<String, dynamic> message) {
    final id = message['id'] as int?;
    if (id != null) {
      final completer = _callbacks.remove(id);
      if (completer == null || completer.isCompleted) return;
      final error = message['error'];
      if (error is Map) {
        completer.completeError(
            PlaywrightException(error['message'] as String? ?? 'Worker error'));
      } else {
        completer.complete((message['result'] as Map<String, dynamic>?) ?? {});
      }
      return;
    }
    final method = message['method'] as String?;
    if (method != null) emit(method, message['params']);
  }

  void dispose() {
    if (_isClosed) return;
    _isClosed = true;
    for (final completer in _callbacks.values) {
      if (completer.isCompleted) continue;
      completer.future.ignore();
      completer.completeError(TargetClosedException(
          'Target page, context or browser has been closed'));
    }
    _callbacks.clear();
    emit('closed');
    disposeStreams();
  }
}

class WkConnection extends EventEmitter {
  final ConnectionTransport transport;
  final _callbacks = <int, Completer<Map<String, dynamic>>>{};
  final _pageProxySessions = <String, WkPageProxySession>{};

  int _lastId = 0;
  bool _isClosed = false;

  WkConnection(this.transport) {
    transport.onMessage.listen(_onMessage);
    transport.onClose.listen(_onClose);
  }

  int nextId() => ++_lastId;

  Completer<Map<String, dynamic>> registerCallback(int id) {
    final completer = Completer<Map<String, dynamic>>();
    _callbacks[id] = completer;
    return completer;
  }

  Completer<Map<String, dynamic>>? takeCallback(int id) =>
      _callbacks.remove(id);

  WkPageProxySession pageProxySession(String pageProxyId) {
    return _pageProxySessions.putIfAbsent(
        pageProxyId, () => WkPageProxySession(this, pageProxyId));
  }

  void removePageProxySession(String pageProxyId) {
    _pageProxySessions.remove(pageProxyId)?.onClosed();
  }

  /// Send a browser-level (or pageProxy-level) command.
  Future<Map<String, dynamic>> send(String method,
      [Map<String, dynamic>? params]) {
    return sendMessage(method, params);
  }

  Future<Map<String, dynamic>> sendMessage(
      String method, Map<String, dynamic>? params,
      {String? pageProxyId}) {
    if (_isClosed) throw PlaywrightException('Connection closed');
    final id = nextId();
    final completer = registerCallback(id);

    transport.send(ProtocolRequest(
      id: id,
      method: method,
      params: params,
      pageProxyId: pageProxyId,
    ));

    return completer.future;
  }

  void _onMessage(ProtocolResponse response) {
    if (response.id != null) {
      final completer = _callbacks.remove(response.id);
      if (completer != null && !completer.isCompleted) {
        if (response.error != null) {
          completer.completeError(ProtocolException(response.error!.message,
              code: response.error!.code));
        } else {
          completer.complete(response.result ?? {});
        }
      }
      return;
    }

    if (response.method == null) return;

    final pageProxyId = response.pageProxyId;
    if (pageProxyId != null) {
      // pageProxy-scoped message; sessions are created eagerly so events
      // arriving right after Playwright.pageProxyCreated are not lost.
      pageProxySession(pageProxyId).dispatch(response);
      return;
    }

    if (response.method == 'Playwright.pageProxyCreated') {
      final id = response.params?['pageProxyId'] as String?;
      if (id != null) pageProxySession(id);
    } else if (response.method == 'Playwright.pageProxyDestroyed') {
      final id = response.params?['pageProxyId'] as String?;
      if (id != null) removePageProxySession(id);
    }

    emit(response.method!, response.params);
  }

  void _onClose(String? reason) {
    if (_isClosed) return;
    _isClosed = true;
    for (final completer in _callbacks.values) {
      if (!completer.isCompleted) {
        // ignore(): avoid unhandled async errors for abandoned senders.
        completer.future.ignore();
        completer.completeError(PlaywrightException(reason ?? 'Closed'));
      }
    }
    _callbacks.clear();
    for (final session in _pageProxySessions.values) {
      session.onClosed();
    }
    _pageProxySessions.clear();
    emit('closed');
  }
}
