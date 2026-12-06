import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:playwright_protocol/playwright_protocol.dart';
import '../context_registry.dart';
import '../page_navigation.dart';
import '../core_page.dart';
import '../core_js_handle.dart';
import '../core_route.dart';
import 'wk_browser.dart' show WkBrowserContext;
import 'wk_connection.dart';
import 'wk_execution_context.dart';
import 'wk_input.dart';
import 'wk_network_manager.dart';
import 'wk_route.dart';
import 'wk_webp.dart';

/// A WebKit page, backed by a pageProxy session.
///
/// Page-level commands are wrapped in `Target.sendMessageToTarget` by
/// [WkPageProxySession.sendToTarget]; page-level events arrive unwrapped
/// on the same session (via `Target.dispatchMessageFromTarget`).
/// wkPage.ts `UTILITY_WORLD_NAME`.
const String kWkUtilityWorldName = '__playwright_utility_world__';

class WkPage extends EventEmitter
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
  final WkPageProxySession session;
  final String? browserContextId;
  @override
  late final Keyboard keyboard;
  @override
  late final Mouse mouse;
  @override
  late final Touchscreen touchscreen;
  late final CoreFrameManager frameManager;
  late final WkNetworkManager networkManager;
  final ContextRegistry _contexts = ContextRegistry();

  /// The contexts of the utility world, one per frame (wkPage.ts).
  final ContextRegistry _utilityContexts = ContextRegistry();

  bool _isClosed = false;

  WkPage(this.session, {this.browserContextId}) {
    frameManager = CoreFrameManager(this);
    keyboard = Keyboard(WkRawKeyboard(session));
    mouse = Mouse(WkRawMouse(session)..setPage(this),
        modifiers: () => keyboard.modifiers);
    touchscreen = Touchscreen(WkRawTouchscreen(session));
    networkManager = WkNetworkManager(session);
    forwardNetworkEvents(networkManager, this);
    _wireWebSocketEvents();
    _wireWorkerEvents();
    // WebKit reports dialogs via the Dialog domain on the pageProxy session.
    session.on('Dialog.javascriptDialogOpening', _onDialogOpening);
    session.on('Page.fileChooserOpened', _onFileChooserOpened);
    session.on('Console.messageAdded', _onConsoleMessageAdded);
    session.on(
        'Console.messageRepeatCountUpdated', _onConsoleRepeatCountUpdated);
    session.on('Runtime.bindingCalled', _onBindingCalled);
    // WebKit has no crash event: the target simply goes away with a flag.
    session.on('Target.targetDestroyed', (params) {
      // The target a cross-process navigation left behind is no crash of the
      // page.
      if (params['crashed'] == true && params['targetId'] == session.targetId) {
        emit('crash', true);
      }
    });
    session.mainFrameId = () => frameManager.mainFrame?.id;
    // The page moved to another web process: its contexts (and their ids,
    // which the new process reuses) are gone.
    session.on('Target.didCommitProvisionalTarget', (_) {
      for (final frame in frameManager.frames) {
        for (final registry in [_contexts, _utilityContexts]) {
          final context = registry.contextFor(frame.id);
          if (context is WkExecutionContext) context.markDestroyed();
        }
      }
      _contexts.clear();
      _utilityContexts.clear();
      forgetAllExecutionContexts();
    });
    session.on('Page.frameNavigated', (params) {
      final frame = params['frame'] as Map<String, dynamic>;
      // The document changed: the old context is gone (and never answers what
      // was pending in it), and an evaluate issued from a framenavigated
      // listener has to wait for the new one instead of landing in the old.
      for (final registry in [_contexts, _utilityContexts]) {
        final previous = registry.contextFor(frame['id'] as String);
        if (previous is WkExecutionContext) previous.markDestroyed();
        registry.frameDetached(frame['id'] as String);
      }
      // See the same call in cr_page: only the top document may clear it.
      if (frame['parentId'] == null) clearWebSockets();
      // wkPage.ts#_onFrameNavigated: a new top document takes the page's
      // workers with it (wkWorkers.ts#clear). A cross-process navigation
      // never reports them terminated: their process is just gone.
      if (frame['parentId'] == null) _clearWorkerSessions();
      // A main frame we do not know is the one a cross-process navigation
      // committed: wkProvisionalPage.ts#commit keeps the frame, re-keyed.
      if (frame['parentId'] == null &&
          frameManager.frame(frame['id'] as String) == null) {
        frameManager.mainFrameIdChanged(frame['id'] as String);
      }
      frameManager.frameNavigated(
        frame['id'] as String,
        frame['url'] as String,
        frame['name'] as String? ?? '',
        frame['loaderId'] as String? ?? frame['navigationId'] as String? ?? '',
        parentId: frame['parentId'] as String?,
      );
      // wkPage.ts#_onFrameNavigated: the first real document has committed.
      if (!_firstNonInitialNavigationCommitted.isCompleted) {
        _firstNonInitialNavigationCommitted.complete();
      }
    });
    session.on('Page.frameAttached', (params) {
      frameManager.frameAttached(
          params['frameId'] as String, params['parentFrameId'] as String?);
    });
    // wkPage.ts#_onWillCheckNavigationPolicy/_onDidCheckNavigationPolicy:
    // during a provisional load the navigation is the provisional page's.
    session.on('Page.willCheckNavigationPolicy', (params) {
      if (session.provisionalTargetId != null) return;
      frameManager.frame(params['frameId'] as String)?.onNavigationRequested();
    });
    session.on('Page.didCheckNavigationPolicy', (params) {
      if (params['cancel'] != true || session.provisionalTargetId != null) {
        return;
      }
      frameManager
          .frame(params['frameId'] as String)
          ?.onNavigationAborted('Navigation canceled by policy check');
    });
    // wkPage.ts#_onFrameNavigatedWithinDocument: an anchor or history.pushState
    // changes the URL without a new document.
    session.on('Page.navigatedWithinDocument', (params) {
      frameManager.frameNavigatedWithinDocument(
          params['frameId'] as String, params['url'] as String);
    });
    // wkPage.ts#_onFrameAttached: a frame exists from the moment it is
    // attached, before it navigates anywhere (a lazy iframe out of view
    // never does until scrolled to).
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
    session.on('Runtime.executionContextCreated', (params) {
      final context = params['context'] as Map<String, dynamic>;
      final frameId = context['frameId'] as String?;
      // wkPage.ts#_onExecutionContextCreated: the page's own world is
      // `normal`; ours is the `user` world of that name.
      final type = context['type'];
      final registry = type == null || type == 'normal'
          ? _contexts
          : type == 'user' && context['name'] == kWkUtilityWorldName
              ? _utilityContexts
              : null;
      if (frameId == null || registry == null) return;
      final previous = registry.contextFor(frameId);
      if (previous is WkExecutionContext) previous.markDestroyed();
      registry.contextCreated(
          frameId, WkExecutionContext(session, context['id'] as int));
    });
    // WebKit reports which frame fired the event; attributing everything to
    // the main frame left child frames without lifecycle events, so
    // frame.goto()/waitForLoadState() on an iframe never completed.
    session.on('Page.loadEventFired', (params) {
      final frameId =
          params['frameId'] as String? ?? frameManager.mainFrame?.id;
      if (frameId != null) frameManager.frameLifecycleEvent(frameId, 'load');
    });
    session.on('Page.domContentEventFired', (params) {
      final frameId =
          params['frameId'] as String? ?? frameManager.mainFrame?.id;
      if (frameId != null) {
        frameManager.frameLifecycleEvent(frameId, 'DOMContentLoaded');
      }
    });
    session.on('closed', () => _onClosed());
  }

  // ------------------------------------------------------------ websockets

  /// See the same map in cr_page: WebKit also timestamps frames on a
  /// monotonic clock and only gives the wall time once, on the handshake
  /// (`wkPage.ts:1236`). Note the spelling: `walltime`, not CDP's `wallTime`.
  final _wsWallTimeBaseline = <String, double>{};

  double _wsWallTime(String requestId, dynamic timestamp) {
    final baseline = _wsWallTimeBaseline[requestId];
    final value = (timestamp as num?)?.toDouble();
    if (baseline == null || value == null) return -1;
    return baseline + value * 1000;
  }

  void _wireWebSocketEvents() {
    session.on('Network.webSocketCreated', (Map<String, dynamic> params) {
      onWebSocketCreated(
          params['requestId'] as String, params['url'] as String? ?? '');
    });
    session.on('Network.webSocketWillSendHandshakeRequest',
        (Map<String, dynamic> params) {
      final requestId = params['requestId'] as String;
      final wallTimeMs = ((params['walltime'] as num?)?.toDouble() ?? 0) * 1000;
      final timestamp = (params['timestamp'] as num?)?.toDouble() ?? 0;
      _wsWallTimeBaseline[requestId] = wallTimeMs - timestamp * 1000;
      final request = params['request'] as Map<String, dynamic>? ?? const {};
      onWebSocketRequest(requestId,
          headers: headersObjectToArray(request['headers']),
          wallTimeMs: wallTimeMs);
    });
    session.on('Network.webSocketHandshakeResponseReceived',
        (Map<String, dynamic> params) {
      final response = params['response'] as Map<String, dynamic>? ?? const {};
      onWebSocketResponse(
        params['requestId'] as String,
        status: (response['status'] as num?)?.toInt() ?? 0,
        statusText: response['statusText'] as String? ?? '',
        // WebKit joins repeated headers with a comma, except set-cookie,
        // which it joins with a newline — same rule the response path uses.
        headers: headersObjectToArray(response['headers'],
            separator: ',', setCookieSeparator: '\n'),
      );
    });
    session.on('Network.webSocketFrameSent', (Map<String, dynamic> params) {
      final response = params['response'] as Map<String, dynamic>? ?? const {};
      final payload = response['payloadData'] as String?;
      if (payload == null || payload.isEmpty) return;
      final requestId = params['requestId'] as String;
      onWebSocketFrameSent(
          requestId,
          (response['opcode'] as num?)?.toInt() ?? 0,
          payload,
          _wsWallTime(requestId, params['timestamp']));
    });
    session.on('Network.webSocketFrameReceived', (Map<String, dynamic> params) {
      final response = params['response'] as Map<String, dynamic>? ?? const {};
      final payload = response['payloadData'] as String?;
      if (payload == null || payload.isEmpty) return;
      final requestId = params['requestId'] as String;
      webSocketFrameReceived(
          requestId,
          (response['opcode'] as num?)?.toInt() ?? 0,
          payload,
          _wsWallTime(requestId, params['timestamp']));
    });
    session.on('Network.webSocketClosed', (Map<String, dynamic> params) {
      final requestId = params['requestId'] as String;
      _wsWallTimeBaseline.remove(requestId);
      webSocketClosed(requestId);
    });
    session.on('Network.webSocketFrameError', (Map<String, dynamic> params) {
      webSocketError(params['requestId'] as String,
          params['errorMessage'] as String? ?? '');
    });
  }

  // --------------------------------------------------------------- workers

  final _workerSessions = <String, WkWorkerSession>{};

  void _wireWorkerEvents() {
    // Port of `wkWorkers.ts`. The three events ride the page target session.
    session.on('Worker.workerCreated', (Map<String, dynamic> params) {
      final workerId = params['workerId'] as String?;
      if (workerId == null) return;
      final worker = CoreWorker(params['url'] as String? ?? '');
      final workerSession = WkWorkerSession(session, workerId);
      _workerSessions[workerId] = workerSession;
      // WebKit has no executionContextCreated for a worker: its context is
      // the implicit one, addressed by leaving the id out.
      worker.createExecutionContext(WkExecutionContext(workerSession, null));
      worker.workerScriptLoaded();
      // `wkWorkers.ts#_onConsoleMessage`: the worker's own Console domain,
      // routed through the page tagged with the worker.
      workerSession.on(
          'Console.messageAdded',
          (Map<String, dynamic> event) => _onWorkerConsoleMessage(
              worker, event['message'] as Map<String, dynamic>?));
      addWorker(workerId, worker);
      Future.wait(<Future<dynamic>>[
        workerSession.sendToTarget('Runtime.enable'),
        workerSession.sendToTarget('Console.enable'),
        session.sendToTarget('Worker.initialized', {'workerId': workerId}),
      ]).catchError((Object _) {
        // The worker can go away while it is being initialized.
        _workerSessions.remove(workerId)?.dispose();
        removeWorker(workerId);
        return <dynamic>[];
      });
    });
    session.on('Worker.dispatchMessageFromWorker',
        (Map<String, dynamic> params) {
      final workerSession =
          _workerSessions[params['workerId'] as String? ?? ''];
      final message = params['message'] as String?;
      if (workerSession == null || message == null) return;
      workerSession
          .dispatchMessage(jsonDecode(message) as Map<String, dynamic>);
    });
    session.on('Worker.workerTerminated', (Map<String, dynamic> params) {
      final workerId = params['workerId'] as String?;
      if (workerId == null) return;
      _workerSessions.remove(workerId)?.dispose();
      removeWorker(workerId);
    });
  }

  /// Port of `wkWorkers.ts#clear`.
  void _clearWorkerSessions() {
    for (final workerSession in _workerSessions.values) {
      workerSession.dispose();
    }
    _workerSessions.clear();
    clearWorkers();
  }

  /// Port of `wkWorkers.ts#_onConsoleMessage`.
  void _onWorkerConsoleMessage(
      CoreWorker worker, Map<String, dynamic>? message) {
    if (message == null) return;
    final rawType = message['type'] as String? ?? '';
    final type = rawType == 'log'
        ? message['level'] as String? ?? 'log'
        : (rawType == 'timing' ? 'timeEnd' : rawType);
    final parameters = message['parameters'];
    emit(
        'console',
        CoreConsoleMessage(
          type: normalizeConsoleType(type),
          text: parameters is List && parameters.isNotEmpty
              ? describeConsoleArgs(parameters, RemoteObjectDialect.webkit)
              : message['text'] as String? ?? '',
          location: CoreSourceLocation(
            url: message['url'] as String? ?? '',
            lineNumber: ((message['line'] as num?)?.toInt() ?? 1) - 1,
            columnNumber: ((message['column'] as num?)?.toInt() ?? 1) - 1,
          ),
          worker: worker,
        ));
  }

  void _onDialogOpening(Map<String, dynamic> params) {
    dispatchDialog(Dialog(
      params['type'] as String? ?? 'alert',
      params['message'] as String? ?? '',
      params['defaultPrompt'] as String? ?? '',
      (accept, promptText) async {
        await session.send('Dialog.handleJavaScriptDialog', {
          'accept': accept,
          if (promptText != null) 'promptText': promptText,
        });
      },
    ));
  }

  void _onConsoleMessageAdded(Map<String, dynamic> params) {
    final message = params['message'] as Map<String, dynamic>?;
    if (message == null) return;
    final text = message['text'] as String? ?? '';
    // WebKit reports line/column 1-based; upstream normalizes to 0-based so
    // locations agree across engines.
    final location = CoreSourceLocation(
      url: message['url'] as String? ?? '',
      lineNumber: ((message['line'] as num?)?.toInt() ?? 1) - 1,
      columnNumber: ((message['column'] as num?)?.toInt() ?? 1) - 1,
    );

    // An uncaught exception reaches WebKit as a console message; it is a page
    // error, not console output, so it leaves through the other door.
    if (message['level'] == 'error' && message['source'] == 'javascript') {
      final split = splitErrorMessage(text);
      final stackTrace = message['stackTrace'] as Map<String, dynamic>?;
      final callFrames = stackTrace?['callFrames'] as List?;
      final stack = callFrames == null
          ? ''
          : '$text\n${callFrames.map((frame) {
              final f = frame as Map<String, dynamic>;
              final name = (f['functionName'] as String?)?.isNotEmpty == true
                  ? f['functionName']
                  : 'unknown';
              return '    at $name (${f['url']}:${f['lineNumber']}:${f['columnNumber']})';
            }).join('\n')}';
      _lastConsoleMessage = null;
      emit(
          'pageerror',
          CorePageError(
              name: split.name, message: split.message, stack: stack));
      return;
    }

    // `log` carries the real severity in `level`; `timing` is what upstream
    // surfaces as `timeEnd`.
    final rawType = message['type'] as String? ?? '';
    final type = rawType == 'log'
        ? message['level'] as String? ?? 'log'
        : (rawType == 'timing' ? 'timeEnd' : rawType);
    final parameters = message['parameters'];
    if (frameManager.interceptConsoleMessage(
        normalizeConsoleType(type),
        parameters is List && parameters.isNotEmpty
            ? describeConsoleArgs(parameters, RemoteObjectDialect.webkit)
            : text)) {
      return;
    }
    final consoleText = parameters is List && parameters.isNotEmpty
        ? describeConsoleArgs(parameters, RemoteObjectDialect.webkit)
        : text;
    _lastConsoleMessage = (
      type: normalizeConsoleType(type),
      text: consoleText,
      location: location,
      count: 1,
    );
    emit(
        'console',
        CoreConsoleMessage(
          type: normalizeConsoleType(type),
          text: consoleText,
          location: location,
        ));
  }

  /// The last console message, for WebKit's repeat counter: wkPage.ts keeps
  /// it to report each repetition as a message of its own.
  ({
    String type,
    String text,
    CoreSourceLocation location,
    int count
  })? _lastConsoleMessage;

  /// wkPage.ts#_onConsoleRepeatCountUpdated: WebKit folds a message logged
  /// again into a counter; upstream reports every repetition.
  void _onConsoleRepeatCountUpdated(Map<String, dynamic> params) {
    final last = _lastConsoleMessage;
    if (last == null) return;
    final count = (params['count'] as num?)?.toInt() ?? last.count;
    for (var i = last.count; i < count; i++) {
      emit(
          'console',
          CoreConsoleMessage(
              type: last.type, text: last.text, location: last.location));
    }
    _lastConsoleMessage = (
      type: last.type,
      text: last.text,
      location: last.location,
      count: count,
    );
  }

  final _firstNonInitialNavigationCommitted = Completer<void>();

  /// Set once the browser has handed the page out; before that, a failed
  /// initial load fails the page instead of a navigation.
  bool reported = false;

  /// wkPage.ts#_onTargetCreated: a page whose main frame still has the
  /// initial empty document (url `''`) is only handed out once the first
  /// real document (even `about:blank`) commits. Before that its lifecycle
  /// is the empty document's, and a popup has no URL yet.
  Future<void> waitForInitialNavigation() async {
    if (frameManager.mainFrame?.url.isNotEmpty ?? true) return;
    await _firstNonInitialNavigationCommitted.future;
  }

  Future<void> initialize() async {
    // Avoid an unhandled error on a close in the middle of initialization.
    _firstNonInitialNavigationCommitted.future.ignore();
    await session.send('Dialog.enable');
    // wkPage.ts#_initializePageProxySession: the page behaves as the active,
    // focused window whatever the OS thinks. Without it a page in a window
    // that is not in the foreground (any headless WebKit on Windows) never
    // fires focus/blur, and an input focused from script keeps no caret.
    await session.send('Emulation.setActiveAndFocused', {'active': true});
    await session.sendToTarget('Page.enable');
    await session.sendToTarget('Runtime.enable');
    // wkPage.ts#_initializeSession: worlds are per process.
    await session.sendToTarget('Page.createUserWorld', {
      'name': kWkUtilityWorldName
    }).catchError((Object _) => <String, dynamic>{});
    await session.sendToTarget('Console.enable');
    // Network events (requestWillBeSent & friends) only flow after enable.
    await session.sendToTarget('Network.enable');
    // Without this WebKit never reports Worker.workerCreated.
    await session.sendToTarget('Worker.enable');
    // WebKit only reports frame changes that happen after Page.enable. The
    // main frame predates it, so seed the existing tree (mirrors upstream
    // _handleFrameTree) or waitForMainFrame() would never complete.
    final result = await session.sendToTarget('Page.getResourceTree');
    _handleFrameTree(result['frameTree'] as Map<String, dynamic>);
  }

  /// Lets a target that WebKit created paused start loading.
  ///
  /// Separate from [initialize] because the context's emulation has to land
  /// in between, as in wkPage.ts#_onTargetCreated: upstream resumes only
  /// after `_initializePageProxySession` (which sets the viewport) and
  /// `_initializeSession` have finished. A page resumed first starts painting
  /// at the default 1280x720 and is then resized under the compositor; on
  /// Linux, WebKit's software path then copies 1280-pixel rows into the new
  /// 800x600 buffer and the web process dies with SIGSEGV.
  Future<void> resumeIfPaused() async {
    if (!session.targetIsPaused) return;
    session.targetIsPaused = false;
    // sendMayFail upstream: a target that went away has nothing to resume.
    try {
      await session.send('Target.resume', {'targetId': session.targetId});
    } catch (_) {}
  }

  void _handleFrameTree(Map<String, dynamic> frameTree) {
    final frame = frameTree['frame'] as Map<String, dynamic>;
    final frameId = frame['id'] as String;
    final parentId = frame['parentId'] as String?;
    frameManager.frameAttached(frameId, parentId);
    frameManager.frameNavigated(
      frameId,
      frame['url'] as String? ?? '',
      frame['name'] as String? ?? '',
      frame['loaderId'] as String? ?? '',
      parentId: parentId,
    );
    frameManager.frameLifecycleEvent(frameId, 'DOMContentLoaded');
    frameManager.frameLifecycleEvent(frameId, 'load');
    for (final child in frameTree['childFrames'] as List? ?? const []) {
      _handleFrameTree(child as Map<String, dynamic>);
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
        "Blink's CSS engine, and the WebKit inspector protocol has no "
        'equivalent. Upstream Playwright has the same limit.');
  }

  // --------------------------------------------------- init scripts

  /// Binding channels already opened on this page.
  final _bindingChannels = <String>{};

  @override
  Future<void> applyInitScripts(List<CoreInitScript> scripts) async {
    // WebKit has one bootstrap script per page, not a list, so the whole set
    // is concatenated. Each script is already its own IIFE, which is what
    // keeps them from seeing one another's declarations.
    await session.sendToTarget('Page.setBootstrapScript', {
      'source': [for (final script in scripts) script.source].join(';\n'),
    });
  }

  @override
  Future<void> installBindingChannel(String name) async {
    if (!_bindingChannels.add(name)) return;
    try {
      await session.sendToTarget('Runtime.addBinding', {'name': name});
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
    // WebKit calls the payload `argument` and the context `contextId`.
    final payload = params['argument'];
    final contextId = (params['contextId'] as num?)?.toInt();
    if (payload is! String || contextId == null) return;
    dispatchBindingCall(payload, WkExecutionContext(session, contextId));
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
            frame.parentId == null ? WkExecutionContext(session, null) : null);
  }

  /// wkPage.ts#adoptElementHandle.
  @override
  Future<CoreJSHandle> adoptElementHandle(
      CoreJSHandle handle, CoreExecutionContext to) async {
    final target = to as WkExecutionContext;
    Map<String, dynamic>? result;
    try {
      result = await session.sendToTarget('DOM.resolveNode', {
        'objectId': handle.objectId,
        'executionContextId': target.executionContextId,
      });
    } catch (_) {}
    final object = result?['object'] as Map<String, dynamic>?;
    if (object == null || object['subtype'] == 'null') {
      throw PlaywrightException(
          'Unable to adopt element handle from a different document');
    }
    return target.createHandle(object);
  }

  @override
  Future<CoreFrame?> contentFrame(CoreJSHandle handle) async {
    if (handle is! WkJSHandle) return null;
    final info = await session
        .sendToTarget('DOM.describeNode', {'objectId': handle.objectId});
    final contentFrameId = info['contentFrameId'];
    if (contentFrameId is! String) return null;
    return frameManager.frame(contentFrameId);
  }

  /// wkPage.ts#getOwnerFrame.
  @override
  Future<String?> ownerFrameId(CoreJSHandle handle) async {
    if (handle is! WkJSHandle) return null;
    final info = await session
        .sendToTarget('DOM.describeNode', {'objectId': handle.objectId});
    final ownerFrameId = info['ownerFrameId'];
    return ownerFrameId is String ? ownerFrameId : null;
  }

  @override
  Future<List<CoreQuad>?> getContentQuads(CoreJSHandle handle) async {
    try {
      final result = await session
          .sendToTarget('DOM.getContentQuads', {'objectId': handle.objectId});
      return quadsFromFlatLists(result['quads']);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> scrollIntoViewIfNeeded(CoreJSHandle handle) async {
    try {
      await scrollRectIntoViewIfNeeded(handle);
    } catch (_) {}
  }

  @override
  Future<String> scrollRectIntoViewIfNeeded(CoreJSHandle handle) =>
      session.sendToTarget('DOM.scrollIntoViewIfNeeded', {
        'objectId': handle.objectId
      }).then<String>((_) => 'done', onError: scrollOutcomeOf);

  // ------------------------------------------------------------ navigation

  /// wkPage.ts#handleProvisionalLoadFailed: a cross-process navigation that
  /// failed before committing is reported here, not by the network.
  void handleProvisionalLoadFailed(Map<String, dynamic> params) {
    if (!reported) {
      if (!_firstNonInitialNavigationCommitted.isCompleted) {
        _firstNonInitialNavigationCommitted
            .completeError(PlaywrightException('Initial load failed'));
      }
      return;
    }
    if (session.provisionalTargetId == null) return;
    var errorText = params['error'] as String? ?? 'Navigation failed';
    if (errorText.contains('cancelled')) {
      errorText += '; maybe frame was detached?';
    }
    frameManager.mainFrame?.onNavigationAborted(errorText,
        documentId: params['loaderId'] as String?);
  }

  /// wkPage.ts#navigateFrame: navigation is a Playwright-domain command on
  /// the browser session, scoped by pageProxyId (WebKit's Page domain has no
  /// Page.navigate). No loaderId is a same-document navigation (an anchor).
  @override
  Future<String?> navigateFrame(
      CoreFrame frame, String url, String? referer) async {
    if (session.isClosed) {
      throw TargetClosedException(
          'Target page, context or browser has been closed');
    }
    final result = await session.connection.send('Playwright.navigate', {
      'url': url,
      'pageProxyId': session.pageProxyId,
      'frameId': frame.id,
      if (referer != null) 'referrer': referer,
    });
    return result['loaderId'] as String?;
  }

  @override
  Future<void> reloadPage() async {
    await session.sendToTarget('Page.reload');
  }

  @override
  Future<bool> navigateHistory(int delta) async {
    try {
      await session.sendToTarget(delta < 0 ? 'Page.goBack' : 'Page.goForward');
    } on PlaywrightException catch (error) {
      // WebKit reports an exhausted history as "Failed to go back/forward".
      if (error.message.contains('Failed to go')) return false;
      rethrow;
    }
    return true;
  }

  Future<String> title() => mainFrame.title();

  /// Fill an element using trusted WebKit input events.
  @override
  Future<void> fill(String selector, String text) => fillTarget(
      mainFrame, CorePageInputHelpers.resolverForSelector(selector), text);

  @override
  Future<void> fillTarget(
      CoreFrame frame, String resolverJs, String text) async {
    await focusAndSelectTarget(frame, resolverJs);
    if (text.isEmpty) {
      // Goes through the keyboard so macCommands (deleteForward:) are
      // attached; a bare key event does not edit on macOS.
      await keyboard.press('Delete');
      return;
    }
    await session.sendToTarget('Page.insertText', {'text': text});
  }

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

  @override
  Future<List<int>> screenshot(
          {String? path,
          CoreScreenshotOptions options = const CoreScreenshotOptions()}) =>
      screenshotWith(options, path);

  @override
  Future<void> setDefaultBackgroundColor(
          ({int r, int g, int b, int a})? color) =>
      session.sendToTarget('Page.setDefaultBackgroundColorOverride', {
        if (color != null)
          'color': {'r': color.r, 'g': color.g, 'b': color.b, 'a': color.a},
      });

  /// WebKit is the one engine that needs a stylesheet toggled before a capture
  /// so that pending animations are flushed. Port of
  /// `wkPage.shouldToggleStyleSheetToSyncAnimations`.
  @override
  bool get shouldToggleStyleSheetToSyncAnimations => true;

  @override
  Future<List<int>> screenshotRect(CoreRect rect, CoreScreenshotOptions options,
      {bool fitsViewport = true}) async {
    // WebKit takes the rectangle as plain fields plus the coordinate system
    // it is expressed in, and answers with a data URL rather than raw base64.
    //
    // WebKit on macOS has no WebP encoder: as upstream, capture a PNG and
    // re-encode it. The re-encoding is always lossless (upstream goes lossy
    // below quality 100).
    final recodePngToWebp = options.type == 'webp' && Platform.isMacOS;
    _validateScreenshotDimension(rect.width, options.scale == 'css');
    _validateScreenshotDimension(rect.height, options.scale == 'css');
    final result = await session.sendToTarget('Page.snapshotRect', {
      'x': rect.x,
      'y': rect.y,
      'width': rect.width,
      'height': rect.height,
      'coordinateSystem': 'Page',
      'omitDeviceScaleFactor': options.scale == 'css',
      'format': recodePngToWebp ? 'png' : options.type,
      if (options.effectiveQuality != null && !recodePngToWebp)
        'quality': options.effectiveQuality,
    });
    final dataUrl = result['dataURL'] as String;
    final bytes = base64Decode(dataUrl.substring(dataUrl.indexOf(',') + 1));
    return recodePngToWebp ? pngToLosslessWebp(bytes) : bytes;
  }

  /// wkPage.ts#validateScreenshotDimension: the Cairo based ports (Linux and
  /// Windows) cannot draw a surface larger than 32767 pixels on a side
  /// (microsoft/playwright#16727); macOS has no such limit.
  void _validateScreenshotDimension(double side, bool omitDeviceScaleFactor) {
    if (Platform.isMacOS) return;
    final scale = browserContext?.options.deviceScaleFactor;
    if (!omitDeviceScaleFactor && scale != null)
      side = (side * scale).ceilToDouble();
    if (side > 32767) {
      throw PlaywrightException(
          'Cannot take screenshot larger than 32767 pixels on any dimension');
    }
  }

  @override
  Future<List<int>> pdf(
      {String? path, CorePdfOptions options = const CorePdfOptions()}) {
    throw UnsupportedError(
        'page.pdf() is Chromium-only: the WebKit inspector protocol has no '
        'print-to-PDF command, and upstream Playwright has the same limit.');
  }

  bool _routeListenerInstalled = false;

  @override
  Future<void> route(Object urlPattern, void Function(CoreRoute) handler,
      {bool fromContext = false}) async {
    if (!_routeListenerInstalled) {
      _routeListenerInstalled = true;
      session.on('Network.requestIntercepted', _onRequestIntercepted);
    }
    if (!hasRoutes) {
      await session.sendToTarget('Network.enable');
      await session
          .sendToTarget('Network.setInterceptionEnabled', {'enabled': true});
      await session.sendToTarget('Network.addInterception', {
        'url': '.*',
        'stage': 'request',
        'isRegex': true,
      });
    }
    addRouteEntry(urlPattern, handler, fromContext: fromContext);
  }

  @override
  Future<void> unroute(Object urlPattern,
      {bool fromContext = false, void Function(CoreRoute)? handler}) async {
    removeRouteEntry(urlPattern, fromContext: fromContext, handler: handler);
    if (!hasRoutes) {
      await session.sendToTarget('Network.removeInterception', {
        'url': '.*',
        'stage': 'request',
        'isRegex': true,
      });
      await session
          .sendToTarget('Network.setInterceptionEnabled', {'enabled': false});
    }
  }

  void _onRequestIntercepted(Map<String, dynamic> params) {
    final requestId = params['requestId'] as String;
    // wkPage.ts#_onRequestIntercepted: the request is the one
    // `requestWillBeSent` reported, which the page's events carry too.
    // Redirects are not intercepted, and a request nobody routes goes on.
    final request = networkManager.requestFor(requestId);
    if (request == null ||
        request.redirectedFrom != null ||
        !hasHandlerFor(request.url)) {
      // Fire-and-forget: the page may be closing and the session already
      // gone; that must not surface as an unhandled async error.
      session.sendToTarget('Network.interceptContinue', {
        'requestId': requestId,
        'stage': 'request',
      }).catchError((_) => <String, dynamic>{});
      return;
    }
    // wkPage.ts#_onRequest: no point waiting for the raw headers of an
    // intercepted request; the provisional ones let allHeaders() answer from
    // the route handler.
    request.setRawHeaders(null);
    dispatchRoute(WkRoute(session, requestId, request));
  }

  Future<void> close({bool runBeforeUnload = false}) async {
    if (_isClosed) return;
    await session.connection.send('Playwright.closePage', {
      'pageProxyId': session.pageProxyId,
      'runBeforeUnload': runBeforeUnload,
    });
    // Upstream waits for the closure unless beforeunload may veto it.
    if (!runBeforeUnload && !_isClosed) {
      await waitForEvent<dynamic>('close', timeout: const Duration(seconds: 10))
          .catchError((Object _) => null);
    }
  }

  @override
  Future<void> setInputFilePaths(
      CoreFrame frame, CoreJSHandle handle, List<String> paths) async {
    // WebKit sandboxes file reads, so the browser process has to be told
    // about the paths before the page may touch them. The two commands go to
    // different layers and can run together.
    final resolved = normalizeInputFilePaths(paths);
    await Future.wait([
      session.connection.send('Playwright.grantFileReadAccess', {
        'pageProxyId': session.pageProxyId,
        'paths': resolved,
      }),
      // Note the field is `paths` here, not `files`.
      session.sendToTarget('DOM.setInputFiles', {
        'objectId': handle.objectId,
        'paths': resolved,
      }),
    ]);
  }

  @override
  Future<void> setInterceptFileChooser(bool enabled) async {
    await session.sendToTarget(
        'Page.setInterceptFileChooserDialog', {'enabled': enabled});
  }

  void _onFileChooserOpened(Map<String, dynamic> params) {
    final frameId = params['frameId'] as String?;
    final element = params['element'];
    if (frameId == null || element is! Map) return;
    final context = _contexts.contextFor(frameId);
    if (context is! WkExecutionContext) return;
    emitFileChooser(context.createHandle(Map<String, dynamic>.from(element)));
  }

  /// The page proxy activates the target (wkPage.ts `bringToFront`).
  @override
  Future<void> bringToFront() async {
    final targetId = session.targetId ?? await session.waitForTarget();
    await session.send('Target.activate', {'targetId': targetId});
  }

  @override
  Future<void> requestGC() async {
    await session.sendToTarget('Heap.gc');
  }

  /// WebKit spreads the features over four commands (wkPage.ts
  /// `_setEmulateMedia`); a missing `value` removes the override.
  @override
  Future<void> applyEmulatedMedia(CoreEmulatedMedia media) async {
    String? pick(String v, Map<String, String> map) => map[v];
    await session.sendToTarget('Page.setEmulatedMedia',
        {'media': media.media == 'no-override' ? '' : media.media});
    final colorScheme =
        pick(media.colorScheme, const {'light': 'Light', 'dark': 'Dark'});
    await session.sendToTarget('Page.overrideUserPreference', {
      'name': 'PrefersColorScheme',
      if (colorScheme != null) 'value': colorScheme,
    });
    final reducedMotion = pick(media.reducedMotion,
        const {'reduce': 'Reduce', 'no-preference': 'NoPreference'});
    await session.sendToTarget('Page.overrideUserPreference', {
      'name': 'PrefersReducedMotion',
      if (reducedMotion != null) 'value': reducedMotion,
    });
    final forcedColors =
        pick(media.forcedColors, const {'active': 'Active', 'none': 'None'});
    await session.sendToTarget('Page.setForcedColors', {
      if (forcedColors != null) 'forcedColors': forcedColors,
    });
    final contrast = pick(media.contrast,
        const {'more': 'More', 'no-preference': 'NoPreference'});
    await session.sendToTarget('Page.overrideUserPreference', {
      'name': 'PrefersContrast',
      if (contrast != null) 'value': contrast,
    });
  }

  @override
  Future<void> setViewportSize(int width, int height) async {
    // WebKit splits this across both layers: device metrics are a pageProxy
    // command, the screen size a target one (wkPage.ts:713).
    // wkPage.ts#_updateViewport keeps the context's mobile flag and scale.
    final options = browserContext?.options;
    final isMobile = options?.isMobile ?? false;
    await session.send('Emulation.setDeviceMetricsOverride', {
      'width': width,
      'height': height,
      'fixedLayout': isMobile,
      'deviceScaleFactor': options?.deviceScaleFactor ?? 1,
    });
    await session.sendToTarget('Page.setScreenSizeOverride', {
      'width': width,
      'height': height,
    });
    if (isMobile) {
      await session.send('Emulation.setOrientationOverride',
          {'angle': width > height ? 90 : 0});
    }
    final context = browserContext;
    if (context is WkBrowserContext) await context.browser.settleViewport();
  }

  @override
  Future<void> setExtraHTTPHeaders(Map<String, String> headers) async {
    pageExtraHTTPHeaders = headers;
    await updateExtraHTTPHeaders();
  }

  /// Sends the context's extra headers merged with this page's, with the
  /// locale's `Accept-Language` underneath both (`wkPage.ts:678`): WebKit
  /// keeps one set per page, so a change on either side resends all of it.
  Future<void> updateExtraHTTPHeaders() async {
    final locale = browserContext?.options.locale;
    await session.sendToTarget('Network.setExtraHTTPHeaders', {
      'headers': mergeHeaders([
        if (locale != null) {'Accept-Language': locale},
        browserContext?.extraHTTPHeaders,
        pageExtraHTTPHeaders,
      ]),
    });
  }

  @override
  bool get isClosed => _isClosed;

  void _onClosed() {
    if (_isClosed) return;
    _isClosed = true;
    if (!_firstNonInitialNavigationCommitted.isCompleted) {
      _firstNonInitialNavigationCommitted.completeError(TargetClosedException(
          'Target page, context or browser has been closed'));
    }
    // Upstream closes the page's workers before the page itself reports
    // closed, so a `worker.on('close')` listener still fires.
    clearWorkers();
    emit('close', true);
    disposeStreams();
  }
}
