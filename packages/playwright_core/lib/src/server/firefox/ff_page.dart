import 'dart:async';
import 'dart:convert';
import 'package:playwright_protocol/playwright_protocol.dart';
import 'ff_connection.dart';
import 'ff_execution_context.dart';
import 'ff_input.dart';
import 'ff_network_manager.dart';
import 'ff_route.dart';

import '../context_registry.dart';
import '../page_navigation.dart';
import '../core_page.dart';
import '../core_route.dart';
import '../core_js_handle.dart';

/// Represents a Firefox Juggler Page (tab).
/// ffPage.ts `UTILITY_WORLD_NAME`.
const String kFfUtilityWorldName = '__playwright_utility_world__';

class FfPage extends EventEmitter
    with
        CorePageOwnership,
        CorePageWebSockets,
        CorePageWorkers,
        CorePageRoutes,
        CorePageFileChooser,
        CorePageScreenshot,
        CorePageFrameEvaluation,
        CorePageInitScripts,
        CorePageAccessibility,
        CorePageInputHelpers,
        CorePageDialogs,
        CorePageContentHelpers,
        CorePageRecords,
        CorePageEmulation,
        CorePageNavigation
    implements CorePage {
  final FfSession session;
  @override
  late final Keyboard keyboard;
  @override
  late final Mouse mouse;
  @override
  late final Touchscreen touchscreen;
  late final CoreFrameManager frameManager;
  late final FfNetworkManager networkManager;
  final ContextRegistry _contexts = ContextRegistry();

  /// The contexts of the utility world, one per frame (ffPage.ts).
  final ContextRegistry _utilityContexts = ContextRegistry();

  bool _isClosed = false;
  bool _crashed = false;

  FfPage(this.session) {
    frameManager = CoreFrameManager(this);
    keyboard = Keyboard(FfRawKeyboard(session));
    mouse = Mouse(FfRawMouse(session), modifiers: () => keyboard.modifiers);
    touchscreen = Touchscreen(FfRawTouchscreen(session));
    networkManager = FfNetworkManager(session);
    forwardNetworkEvents(networkManager, this);
    _wireWebSocketEvents();
    _wireWorkerEvents();
    session.on('Page.dialogOpened', _onDialogOpened);
    session.on('Page.fileChooserOpened', _onFileChooserOpened);
    session.on('Runtime.console', _onConsole);
    session.on('Page.uncaughtError', _onUncaughtError);
    session.on('Page.bindingCalled', _onBindingCalled);
    // ffPage.ts: the utility world is an init script of its own, an empty
    // one, which Juggler runs in a world of that name. Not awaited, as
    // upstream's: the command may never return when a popup opens a dialog
    // synchronously.
    _sendInitScripts(const []).catchError((Object _) {});
    session.on('Page.crashed', (_) {
      _crashed = true;
      session.markAsCrashed();
      emit('crash', true);
    });
    session.on('Page.frameAttached', (params) {
      frameManager.frameAttached(
          params['frameId'] as String, params['parentFrameId'] as String?);
    });
    session.on('Page.frameDetached', (params) {
      final frameId = params['frameId'] as String;
      _contexts.frameDetached(frameId);
      _utilityContexts.frameDetached(frameId);
      frameManager.frameDetached(frameId);
    });
    // Firefox Juggler reports document navigations as
    // Page.navigationCommitted (not Page.navigated).
    session.on('Page.navigationCommitted', (params) {
      // ffPage.ts#_onNavigationCommitted: the frame's workers die with its
      // document. Juggler reports their destruction later, if ever, so a
      // navigation that finished would still list them.
      _destroyWorkersOfFrame(params['frameId'] as String?);
      // See the same call in cr_page: only the top document may clear it.
      if (params['parentFrameId'] == null) clearWebSockets();
      frameManager.frameNavigated(
        params['frameId'] as String,
        params['url'] as String,
        params['name'] as String? ?? '',
        params['navigationId'] as String? ?? '',
        parentId: params['parentFrameId'] as String?,
      );
    });
    // ffPage.ts#_onLinkClicked.
    session.on('Page.linkClicked', (params) {
      if (params['phase'] == 'before') {
        frameManager.frameWillPotentiallyRequestNavigation();
      } else {
        frameManager.frameDidPotentiallyRequestNavigation();
      }
    });
    // ffPage.ts#_onNavigationStarted/_onNavigationAborted.
    session.on('Page.navigationStarted', (params) {
      frameManager
          .frame(params['frameId'] as String)
          ?.onNavigationRequested(params['navigationId'] as String?);
    });
    session.on('Page.navigationAborted', (params) {
      frameManager.frame(params['frameId'] as String)?.onNavigationAborted(
          params['errorText'] as String? ?? 'Navigation aborted',
          documentId: params['navigationId'] as String?);
    });
    session.on('Page.sameDocumentNavigation', (params) {
      frameManager.frameNavigatedWithinDocument(
        params['frameId'] as String,
        params['url'] as String,
      );
    });
    session.on('Page.eventFired', (params) {
      frameManager.frameLifecycleEvent(
          params['frameId'] as String, params['name'] as String);
    });
    session.on('Runtime.executionContextCreated', (params) {
      final auxData = params['auxData'] as Map<String, dynamic>?;
      final frameId = auxData?['frameId'] as String?;
      // Juggler names the utility world; the main world has no name.
      final worldName = auxData?['name'] as String?;
      final registry = worldName == null || worldName.isEmpty
          ? _contexts
          : worldName == kFfUtilityWorldName
              ? _utilityContexts
              : null;
      if (frameId == null || registry == null) return;
      final id = params['executionContextId'] as String;
      // Juggler numbers the contexts of each content process from `id-1`:
      // a navigation that moves the page to another process reuses the ids
      // of the old one, so a new context must not inherit the injected
      // script of an old one with the same id.
      forgetExecutionContext(id);
      registry.contextCreated(frameId, FfExecutionContext(session, id));
    });
    session.on('Runtime.executionContextDestroyed', (params) {
      final id = params['executionContextId'] as String;
      _contexts.contextDestroyed(id);
      _utilityContexts.contextDestroyed(id);
      forgetExecutionContext(id);
    });
    session.on('closed', () => _onClosed());
  }

  // ------------------------------------------------------------ websockets

  /// The handshake pieces, keyed by the *network* request id, until
  /// `Page.webSocketOpened` names the socket they belong to. Juggler is the
  /// only protocol that splits the handshake across two domains.
  final _webSocketRequests =
      <String, ({String url, List<({String name, String value})> headers})>{};
  final _webSocketResponses = <String,
      ({
    int status,
    String statusText,
    List<({String name, String value})> headers
  })>{};

  /// Juggler identifies a socket by frame plus per-frame id, never by the
  /// network request id. Port of `ffPage.ts#webSocketId`.
  static String _webSocketId(String frameId, String wsid) => '$frameId---$wsid';

  /// Juggler timestamps frames in seconds since the epoch; upstream scales
  /// them to milliseconds (`ffPage.ts:184`). A frame without one gets `-1`.
  static double _wsWallTime(dynamic timestamp) {
    final value = (timestamp as num?)?.toDouble();
    return value == null ? -1 : value * 1000;
  }

  void _wireWebSocketEvents() {
    networkManager.on('webSocketRequestWillBeSent', (dynamic event) {
      final e = event as ({
        String requestId,
        String url,
        List<({String name, String value})> headers
      });
      _webSocketRequests[e.requestId] = (url: e.url, headers: e.headers);
    });
    networkManager.on('webSocketResponseReceived', (dynamic event) {
      final e = event as ({
        String requestId,
        int status,
        String statusText,
        List<({String name, String value})> headers
      });
      _webSocketResponses[e.requestId] =
          (status: e.status, statusText: e.statusText, headers: e.headers);
    });
    networkManager.on('webSocketRequestFinished', (dynamic event) {
      _onWebSocketRequestFinished((event as ({String requestId})).requestId);
    });

    session.on('Page.webSocketCreated', (Map<String, dynamic> params) {
      onWebSocketCreated(
          _webSocketId(params['frameId'] as String? ?? '',
              params['wsid'] as String? ?? ''),
          params['requestURL'] as String? ?? '');
    });
    session.on('Page.webSocketOpened', (Map<String, dynamic> params) {
      final requestId = params['requestId'] as String? ?? '';
      final request = _webSocketRequests.remove(requestId);
      final response = _webSocketResponses.remove(requestId);
      if (request == null || response == null) return;
      final id = _webSocketId(
          params['frameId'] as String? ?? '', params['wsid'] as String? ?? '');
      // Juggler reports no wall time for the handshake, so the socket keeps
      // a null one rather than a made-up zero.
      onWebSocketRequest(id, headers: request.headers);
      onWebSocketResponse(id,
          status: response.status,
          statusText: response.statusText,
          headers: response.headers);
    });
    session.on('Page.webSocketClosed', (Map<String, dynamic> params) {
      final id = _webSocketId(
          params['frameId'] as String? ?? '', params['wsid'] as String? ?? '');
      final error = params['error'] as String?;
      if (error != null && error.isNotEmpty) webSocketError(id, error);
      webSocketClosed(id);
    });
    session.on('Page.webSocketFrameReceived', (Map<String, dynamic> params) {
      webSocketFrameReceived(
          _webSocketId(params['frameId'] as String? ?? '',
              params['wsid'] as String? ?? ''),
          (params['opcode'] as num?)?.toInt() ?? 0,
          params['data'] as String? ?? '',
          _wsWallTime(params['timestamp']));
    });
    session.on('Page.webSocketFrameSent', (Map<String, dynamic> params) {
      onWebSocketFrameSent(
          _webSocketId(params['frameId'] as String? ?? '',
              params['wsid'] as String? ?? ''),
          (params['opcode'] as num?)?.toInt() ?? 0,
          params['data'] as String? ?? '',
          _wsWallTime(params['timestamp']));
    });
  }

  /// A handshake that was refused never produces `Page.webSocketOpened`, so
  /// Juggler would leave the socket invisible. Upstream synthesises the whole
  /// life of the socket from the network events instead
  /// (`ffPage.ts#_onWebSocketRequestFinished`), keyed by the request id, and
  /// rewrites the scheme, because the network layer reports `http(s)`.
  void _onWebSocketRequestFinished(String requestId) {
    final response = _webSocketResponses[requestId];
    if (response == null || response.status < 400) return;
    final request = _webSocketRequests.remove(requestId);
    _webSocketResponses.remove(requestId);
    if (request == null) return;

    final parsed = Uri.tryParse(request.url);
    if (parsed == null) return;
    final url = parsed
        .replace(scheme: parsed.scheme == 'https' ? 'wss' : 'ws')
        .toString();

    onWebSocketCreated(requestId, url);
    onWebSocketRequest(requestId, headers: request.headers);
    onWebSocketResponse(requestId,
        status: response.status,
        statusText: response.statusText,
        headers: response.headers);
    webSocketClosed(requestId);
  }

  // --------------------------------------------------------------- workers

  final _workerSessions =
      <String, ({FfWorkerSession session, String frameId})>{};

  void _wireWorkerEvents() {
    session.on('Page.workerCreated', (Map<String, dynamic> params) {
      final workerId = params['workerId'] as String?;
      if (workerId == null) return;
      final frameId = params['frameId'] as String? ?? '';
      final worker = CoreWorker(params['url'] as String? ?? '');
      final workerSession = FfWorkerSession(session, frameId, workerId);
      _workerSessions[workerId] = (session: workerSession, frameId: frameId);
      workerSession.once('Runtime.executionContextCreated',
          (Map<String, dynamic> event) {
        worker.createExecutionContext(FfExecutionContext(
            workerSession, event['executionContextId'] as String?));
        worker.workerScriptLoaded();
      });
      // Juggler gives the worker its own `Runtime.console`, which upstream
      // routes through the page tagged with the worker (`ffPage.ts:344`).
      workerSession.on('Runtime.console', (Map<String, dynamic> event) {
        final location = event['location'] as Map<String, dynamic>?;
        emit(
            'console',
            CoreConsoleMessage(
              type: normalizeConsoleType(event['type'] as String?),
              text: describeConsoleArgs(
                  event['args'], RemoteObjectDialect.firefox),
              location: CoreSourceLocation(
                url: location?['url'] as String? ?? '',
                lineNumber: (location?['lineNumber'] as num?)?.toInt() ?? 0,
                columnNumber: (location?['columnNumber'] as num?)?.toInt() ?? 0,
              ),
              worker: worker,
            ));
      });
      addWorker(workerId, worker);
    });
    session.on('Page.workerDestroyed', (Map<String, dynamic> params) {
      final workerId = params['workerId'] as String?;
      if (workerId == null) return;
      _workerSessions.remove(workerId)?.session.dispose();
      removeWorker(workerId);
    });
    session.on('Page.dispatchMessageFromWorker', (Map<String, dynamic> params) {
      final entry = _workerSessions[params['workerId'] as String? ?? ''];
      if (entry == null) return;
      final message = params['message'] as String?;
      if (message == null) return;
      entry.session
          .dispatchMessage(jsonDecode(message) as Map<String, dynamic>);
    });
    // Juggler keeps the worker alive past a navigation of its frame, but the
    // page is gone by then; upstream tears them down with the frame
    // (`ffPage.ts:245`).
    session.on('Page.frameDetached', (Map<String, dynamic> params) {
      _destroyWorkersOfFrame(params['frameId'] as String?);
    });
  }

  /// ffPage.ts#_onWorkerDestroyed for every worker [frameId] runs.
  void _destroyWorkersOfFrame(String? frameId) {
    if (frameId == null) return;
    for (final workerId in _workerSessions.keys.toList()) {
      if (_workerSessions[workerId]?.frameId != frameId) continue;
      _workerSessions.remove(workerId)?.session.dispose();
      removeWorker(workerId);
    }
  }

  void _onDialogOpened(Map<String, dynamic> params) {
    final dialogId = params['dialogId'];
    dispatchDialog(Dialog(
      params['type'] as String? ?? 'alert',
      params['message'] as String? ?? '',
      params['defaultValue'] as String? ?? '',
      (accept, promptText) async {
        await session.send('Page.handleDialog', {
          'dialogId': dialogId,
          'accept': accept,
          if (promptText != null) 'promptText': promptText,
        });
      },
    ));
  }

  void _onConsole(Map<String, dynamic> params) {
    if (frameManager.interceptConsoleMessage(
        normalizeConsoleType(params['type'] as String?),
        describeConsoleArgs(params['args'], RemoteObjectDialect.firefox))) {
      return;
    }
    final location = params['location'] as Map<String, dynamic>?;
    emit(
        'console',
        CoreConsoleMessage(
          // Juggler says 'warn' for browser-generated messages; every other
          // engine and the documented vocabulary say 'warning'.
          type: normalizeConsoleType(params['type'] as String?),
          text:
              describeConsoleArgs(params['args'], RemoteObjectDialect.firefox),
          location: CoreSourceLocation(
            url: location?['url'] as String? ?? '',
            lineNumber: (location?['lineNumber'] as num?)?.toInt() ?? 0,
            columnNumber: (location?['columnNumber'] as num?)?.toInt() ?? 0,
          ),
        ));
  }

  void _onUncaughtError(Map<String, dynamic> params) {
    final message = params['message'] as String? ?? '';
    final split = splitErrorMessage(message);
    // SpiderMonkey stacks read `func@url:line:col`; upstream rewrites them to
    // the V8 shape so a stack looks the same whichever engine produced it.
    final frames = (params['stack'] as String? ?? '')
        .split('\n')
        .where((line) => line.isNotEmpty)
        .map((line) {
      final at = line.indexOf('@');
      if (at == -1) return '    at $line';
      return '    at ${line.substring(0, at)} (${line.substring(at + 1)})';
    }).join('\n');
    emit(
        'pageerror',
        CorePageError(
          name: split.name,
          message: split.message,
          stack: frames.isEmpty ? message : '$message\n$frames',
        ));
  }

  Future<void> initialize() async {
    // Wait for Page.ready
    // Instead of enabling Page/Runtime like Chromium, Juggler just emits Page.ready
    // A target that goes away first (a popup closed right away) never gets
    // ready: the wait fails with it, and the page is reported closed.
    final closed = Completer<void>();
    void onClosed([dynamic _]) {
      if (!closed.isCompleted) closed.complete();
    }

    session.on('closed', onClosed);
    if (session.isClosed) onClosed();
    try {
      await Future.any<void>([
        session.waitForEvent<dynamic>('Page.ready'),
        closed.future.then<void>((_) => throw TargetClosedException()),
      ]);
    } finally {
      session.off('closed', onClosed);
    }
  }

  @override
  CoreFrame get mainFrame => frameManager.mainFrame!;

  @override
  Future<void> inputActionEpilogue() async {}

  @override
  List<CoreFrame> get frames => frameManager.frames;

  @override
  CoreCoverage get coverage {
    throw UnsupportedError(
        'page.coverage is Chromium-only: the counts come from V8 and from '
        "Blink's CSS engine, and the Juggler protocol has no "
        'equivalent. Upstream Playwright has the same limit.');
  }

  // --------------------------------------------------- init scripts

  /// Binding channels already opened on this page.
  final _bindingChannels = <String>{};

  @override
  Future<void> applyInitScripts(List<CoreInitScript> scripts) =>
      _sendInitScripts(scripts);

  /// Juggler replaces the whole list in one command, which is why there is
  /// nothing to remove first; the utility world's empty script is always
  /// part of it (ffPage.ts#_updateInitScripts).
  Future<void> _sendInitScripts(List<CoreInitScript> scripts) async {
    await session.send('Page.setInitScripts', {
      'scripts': [
        {'script': '', 'worldName': kFfUtilityWorldName},
        for (final script in scripts) {'script': script.source},
      ],
    });
  }

  @override
  Future<void> installBindingChannel(String name) async {
    if (!_bindingChannels.add(name)) return;
    try {
      await session.send('Page.addBinding', {'name': name, 'script': ''});
    } catch (error) {
      _bindingChannels.remove(name);
      rethrow;
    }
  }

  @override
  Object? contextIdOf(CoreFrame frame) =>
      _contexts.contextFor(frame.id)?.contextId;

  void _onBindingCalled(Map<String, dynamic> params) {
    if (params['name'] != kBindingChannelName) return;
    final payload = params['payload'];
    final contextId = params['executionContextId'] as String?;
    if (payload is! String || contextId == null) return;
    dispatchBindingCall(payload, FfExecutionContext(session, contextId));
  }

  @override
  Future<CoreExecutionContext> executionContextFor(CoreFrame frame,
      {Duration? timeout, CoreWorld world = CoreWorld.main}) {
    if (world == CoreWorld.utility) {
      return _utilityContexts.waitFor(frame.id,
          timeout: timeout ?? const Duration(seconds: 10));
    }
    return _contexts.waitFor(frame.id,
        timeout: timeout ?? const Duration(seconds: 10),
        fallback:
            frame.parentId == null ? FfExecutionContext(session, null) : null);
  }

  /// The frame of the context [handle] lives in.
  String? _frameIdOfHandle(CoreJSHandle handle) {
    if (handle is! FfJSHandle) return null;
    final contextId = handle.context.contextId;
    return _contexts.frameIdFor(contextId) ??
        _utilityContexts.frameIdFor(contextId);
  }

  /// ffPage.ts#adoptElementHandle.
  @override
  Future<CoreJSHandle> adoptElementHandle(
      CoreJSHandle handle, CoreExecutionContext to) async {
    final target = to as FfExecutionContext;
    final frameId = _frameIdOfHandle(handle);
    final result = await session.send('Page.adoptNode', {
      if (frameId != null) 'frameId': frameId,
      'objectId': handle.objectId,
      'executionContextId': target.executionContextId,
    });
    final remoteObject = result['remoteObject'] as Map<String, dynamic>?;
    if (remoteObject == null) {
      throw PlaywrightException(
          'Unable to adopt element handle from a different document');
    }
    return target.createHandle(remoteObject);
  }

  @override
  Future<CoreFrame?> contentFrame(CoreJSHandle handle) async {
    if (handle is! FfJSHandle) return null;
    final result = await session.send('Page.describeNode', {
      'frameId': frameIdForContext(handle.context),
      'objectId': handle.objectId,
    });
    final contentFrameId = result['contentFrameId'];
    if (contentFrameId is! String) return null;
    return frameManager.frame(contentFrameId);
  }

  @override
  bool get integerMouseCoordinates => true;

  @override
  Future<void> scrollIntoViewIfNeeded(CoreJSHandle handle) async {
    try {
      await scrollRectIntoViewIfNeeded(handle);
    } catch (_) {}
  }

  @override
  Future<String> scrollRectIntoViewIfNeeded(CoreJSHandle handle) async {
    if (handle is! FfJSHandle) return 'done';
    return session.send('Page.scrollIntoViewIfNeeded', {
      'frameId': frameIdForContext(handle.context),
      'objectId': handle.objectId,
    }).then<String>((_) => 'done', onError: scrollOutcomeOf);
  }

  @override
  Future<List<CoreQuad>?> getContentQuads(CoreJSHandle handle) async {
    if (handle is! FfJSHandle) return null;
    try {
      final result = await session.send('Page.getContentQuads', {
        'frameId': frameIdForContext(handle.context),
        'objectId': handle.objectId,
      });
      CorePoint point(Object? p) => (
            x: ((p as Map)['x'] as num).toDouble(),
            y: (p['y'] as num).toDouble(),
          );
      return [
        for (final quad in result['quads'] as List? ?? const [])
          [
            point(quad['p1']),
            point(quad['p2']),
            point(quad['p3']),
            point(quad['p4']),
          ]
      ];
    } catch (_) {
      return null;
    }
  }

  /// ffPage.ts#getOwnerFrame.
  @override
  Future<String?> ownerFrameId(CoreJSHandle handle) async {
    if (handle is! FfJSHandle) return null;
    final result = await session.send('Page.describeNode', {
      'frameId': frameIdForContext(handle.context),
      'objectId': handle.objectId,
    });
    final ownerFrameId = result['ownerFrameId'];
    return ownerFrameId is String ? ownerFrameId : null;
  }

  /// The frame a handle's context belongs to; Juggler's `Page.describeNode`
  /// needs the frame id alongside the object id.
  String? frameIdForContext(FfExecutionContext context) {
    for (final frame in frameManager.frames) {
      if (_contexts.contextFor(frame.id)?.contextId == context.contextId) {
        return frame.id;
      }
    }
    return frameManager.mainFrame?.id;
  }

  // ------------------------------------------------------------ navigation

  /// ffPage.ts#navigateFrame: no navigationId is a same-document navigation.
  @override
  Future<String?> navigateFrame(
      CoreFrame frame, String url, String? referer) async {
    final result = await session.send('Page.navigate', {
      'url': url,
      'frameId': frame.id,
      if (referer != null) 'referer': referer,
    });
    final navigationId = result['navigationId'];
    return navigationId is String && navigationId.isNotEmpty
        ? navigationId
        : null;
  }

  @override
  Future<void> reloadPage() async {
    await session.send('Page.reload');
  }

  @override
  Future<bool> navigateHistory(int delta) async {
    final result = await session.send(
        delta < 0 ? 'Page.goBack' : 'Page.goForward',
        {'frameId': mainFrame.id});
    return result['success'] == true;
  }

  /// Get the page title.
  Future<String> title() => mainFrame.title();

  /// Fill an element using trusted Juggler input events.
  @override
  Future<void> fill(String selector, String text) => fillTarget(
      mainFrame, CorePageInputHelpers.resolverForSelector(selector), text);

  @override
  Future<void> fillTarget(
      CoreFrame frame, String resolverJs, String text) async {
    await focusAndSelectTarget(frame, resolverJs);
    if (text.isEmpty) {
      await keyboard.press('Delete');
      return;
    }
    await session.send('Page.insertText', {'text': text});
  }

  /// Evaluate JavaScript in the page's main frame.
  @override
  Future<dynamic> evaluate(String expression) async {
    final frame = await frameManager.waitForMainFrame();
    return evaluateInFrame(frame, expression);
  }

  @override
  Future<CoreJSHandle> evaluateHandle(String expression) async {
    final frame = await frameManager.waitForMainFrame();
    return evaluateHandleInFrame(frame, expression);
  }

  /// Take a screenshot.
  @override
  Future<List<int>> screenshot(
          {String? path,
          CoreScreenshotOptions options = const CoreScreenshotOptions()}) =>
      screenshotWith(options, path);

  /// Juggler has no background-colour override, so `omitBackground` cannot be
  /// honoured on Firefox. Upstream's `ffPage.setBackgroundColor` throws the
  /// same way, so a Firefox screenshot never has a transparent background in
  /// Playwright either — this is not a gap of this port.
  @override
  Future<void> setDefaultBackgroundColor(
      ({int r, int g, int b, int a})? color) async {
    if (color != null) {
      throw PlaywrightException(
          'omitBackground is not supported on Firefox: the Juggler protocol '
          'has no background colour override. Upstream Playwright has the '
          'same limit.');
    }
  }

  @override
  Future<List<int>> screenshotRect(CoreRect rect, CoreScreenshotOptions options,
      {bool fitsViewport = true}) async {
    // Juggler takes a document rectangle and a mime type, and expresses
    // scale: 'css' as a flag rather than a factor.
    final result = await session.send('Page.screenshot', {
      'mimeType': 'image/${options.type}',
      'clip': {
        'x': rect.x,
        'y': rect.y,
        'width': rect.width,
        'height': rect.height,
      },
      if (options.effectiveQuality != null) 'quality': options.effectiveQuality,
      'omitDeviceScaleFactor': options.scale == 'css',
    });
    return base64Decode(result['data'] as String);
  }

  @override
  Future<List<int>> pdf(
      {String? path, CorePdfOptions options = const CorePdfOptions()}) {
    throw UnsupportedError(
        'page.pdf() is Chromium-only: the Juggler protocol has no '
        'print-to-PDF command, and upstream Playwright has the same limit.');
  }

  bool _routeListenerInstalled = false;

  @override
  Future<void> route(Object urlPattern, void Function(CoreRoute) handler,
      {bool fromContext = false}) async {
    if (!_routeListenerInstalled) {
      _routeListenerInstalled = true;
      session.on('Network.requestWillBeSent', _onRequestWillBeSent);
    }
    if (!hasRoutes) await _setRequestInterception(true);
    addRouteEntry(urlPattern, handler, fromContext: fromContext);
  }

  /// ffNetworkManager.ts#setRequestInterception: the cache is off while
  /// requests are intercepted, so that every one reaches the handlers.
  Future<void> _setRequestInterception(bool enabled) async {
    await Future.wait<dynamic>([
      session.send('Network.setRequestInterception', {'enabled': enabled}),
      session.send('Page.setCacheDisabled', {'cacheDisabled': enabled}),
    ]);
  }

  @override
  Future<void> unroute(Object urlPattern,
      {bool fromContext = false, void Function(CoreRoute)? handler}) async {
    removeRouteEntry(urlPattern, fromContext: fromContext, handler: handler);
    if (!hasRoutes) await _setRequestInterception(false);
  }

  void _onRequestWillBeSent(Map<String, dynamic> params) {
    if (params['isIntercepted'] != true) return;
    final requestId = params['requestId'] as String;
    // The network manager heard this event first and holds the request the
    // page's events carry; the route shares it (and its URL has no hash).
    final request = networkManager.requestFor(requestId) ?? FfRequest(params);

    if (!hasHandlerFor(request.url)) {
      // Fire-and-forget: the page may be closing and the session already
      // gone; that must not surface as an unhandled async error.
      session.send('Network.resumeInterceptedRequest',
          {'requestId': requestId}).catchError((_) => <String, dynamic>{});
      return;
    }

    dispatchRoute(FfRoute(session, requestId, request));
  }

  /// Close the page.
  Future<void> close({bool runBeforeUnload = false}) async {
    if (_isClosed) return;
    try {
      await session.sendEvenAfterCrash(
          'Page.close', {'runBeforeUnload': runBeforeUnload});
    } on PlaywrightException {
      // page.ts#_close: a page whose content process crashed may already be
      // gone from Juggler; it still reports the closure.
      if (!_crashed) rethrow;
    }
    // Upstream waits for the closure unless beforeunload may veto it.
    if (!runBeforeUnload && !_isClosed) {
      await waitForEvent<dynamic>('close', timeout: const Duration(seconds: 10))
          .catchError((Object _) => null);
    }
  }

  @override
  Future<void> setInputFilePaths(
      CoreFrame frame, CoreJSHandle handle, List<String> paths) async {
    // Juggler is the one engine that also wants the frame.
    await session.send('Page.setFileInputFiles', {
      'frameId': frame.id,
      'objectId': handle.objectId,
      'files': normalizeInputFilePaths(paths),
    });
  }

  @override
  Future<void> setInterceptFileChooser(bool enabled) async {
    await session
        .send('Page.setInterceptFileChooserDialog', {'enabled': enabled});
  }

  void _onFileChooserOpened(Map<String, dynamic> params) {
    // Juggler identifies the element only by its execution context, so the
    // frame has to be found the other way round.
    final contextId = params['executionContextId'];
    final element = params['element'];
    if (contextId == null || element is! Map) return;
    final frameId = _contexts.frameIdFor(contextId);
    final context = frameId == null ? null : _contexts.contextFor(frameId);
    if (context is! FfExecutionContext) return;
    final handle = context.createHandle(Map<String, dynamic>.from(element));
    emitFileChooser(handle);
  }

  @override
  Future<void> bringToFront() async {
    await session.send('Page.bringToFront', {});
  }

  @override
  Future<void> requestGC() async {
    await session.send('Heap.collectGarbage');
  }

  /// Juggler takes every feature in one command (ffPage.ts
  /// `updateEmulateMedia`); an omitted feature and an empty `type` reset.
  @override
  Future<void> applyEmulatedMedia(CoreEmulatedMedia media) async {
    String? value(String v) => v == 'no-override' ? null : v;
    await session.send('Page.setEmulatedMedia', {
      'type': media.media == 'no-override' ? '' : media.media,
      if (value(media.colorScheme) != null)
        'colorScheme': value(media.colorScheme),
      if (value(media.reducedMotion) != null)
        'reducedMotion': value(media.reducedMotion),
      if (value(media.forcedColors) != null)
        'forcedColors': value(media.forcedColors),
      if (value(media.contrast) != null) 'contrast': value(media.contrast),
    });
  }

  @override
  Future<void> setViewportSize(int width, int height) async {
    await session.send('Page.setViewportSize', {
      'viewportSize': {'width': width, 'height': height},
      'screenSize': {'width': width, 'height': height},
      'isMobile': browserContext?.options.isMobile ?? false,
    });
  }

  @override
  Future<void> setExtraHTTPHeaders(Map<String, String> headers) async {
    // Juggler merges these with the context's own set
    // (`Browser.setExtraHTTPHeaders`) by itself, so only the page's go here.
    pageExtraHTTPHeaders = headers;
    // Juggler wants an array of {name, value}, not a plain object.
    await session.send('Network.setExtraHTTPHeaders', {
      'headers': headers.entries
          .map((entry) => {'name': entry.key, 'value': entry.value})
          .toList(),
    });
  }

  @override
  bool get isClosed => _isClosed;

  void _onClosed() {
    if (_isClosed) return;
    _isClosed = true;
    // Upstream closes the page's workers before the page itself reports
    // closed, so a `worker.on('close')` listener still fires.
    clearWorkers();
    emit('close', true);
    disposeStreams();
  }
}
