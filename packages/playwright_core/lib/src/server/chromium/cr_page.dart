import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:playwright_protocol/playwright_protocol.dart';
import 'cr_connection.dart';
import 'cr_coverage.dart';
import 'cr_drag_drop.dart';
import 'cr_element_handle.dart';
import 'cr_execution_context.dart';
import 'cr_js_handle.dart';
import 'cr_input.dart';
import 'cr_network_manager.dart';
import 'cr_route.dart';
import '../context_registry.dart';
import '../core_browser.dart' show CoreBrowserContext;
import '../core_route.dart';
import '../page_navigation.dart';
import '../core_page.dart';
import '../core_js_handle.dart';

/// Represents a Chromium Page (tab).
class CrPage extends EventEmitter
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
  final dynamic session;

  /// The CDP target id backing this page, used to match popups to openers.
  final String? targetId;
  final CrNetworkManager networkManager;
  @override
  late final Keyboard keyboard;
  @override
  late final Mouse mouse;
  @override
  late final Touchscreen touchscreen;
  late final CoreFrameManager frameManager;
  final ContextRegistry _contexts = ContextRegistry();

  /// The contexts of the utility world, one per frame (crPage.ts).
  final ContextRegistry _utilityContexts = ContextRegistry();

  /// crPage.ts: unique per page, in case several drivers share the page.
  late final String utilityWorldName = '__playwright_utility_world_$guid';

  bool _isClosed = false;

  /// The browser's major version (0 when unknown); see
  /// [CrBrowser.majorVersion].
  final int browserMajorVersion;

  CrPage._(this.session, this.targetId, this.browserMajorVersion)
      : networkManager = CrNetworkManager(session) {
    frameManager = CoreFrameManager(this);
    final dragManager = CrDragManager(session, _evaluateInAllFrames);
    keyboard = Keyboard(CrRawKeyboard(session, dragManager: dragManager));
    mouse = Mouse(CrRawMouse(session, dragManager: dragManager),
        modifiers: () => keyboard.modifiers);
    touchscreen = Touchscreen(CrRawTouchscreen(session));
    forwardNetworkEvents(networkManager, this);
    networkManager.on('route', (dynamic route) => _onRoute(route as CrRoute));

    session.on('closed', () => _onClosed());
    // A close in the middle of initialization must not be an unhandled
    // error: nobody may be waiting for the first navigation yet.
    _firstNonInitialNavigationCommitted.future.ignore();
    session.on('Page.javascriptDialogOpening', _onDialogOpening);
    // The renderer died: the tab is showing "Aw, Snap!". The session survives,
    // so the page object stays usable enough to report the crash.
    session.on('Inspector.targetCrashed', (_) {
      final crashed = session;
      if (crashed is CDPSession) crashed.markAsCrashed();
      emit('crash', true);
    });
    _wireWebSocketEvents();
    _wireFrameSession(session);

    // Some Chromium builds do not deliver Page.lifecycleEvent reliably for
    // the main frame even after Page.setLifecycleEventsEnabled. The legacy
    // load events are always emitted, so use them as a main-frame fallback.
    session.on('Page.loadEventFired', (_) {
      final frame = frameManager.mainFrame;
      if (frame != null) {
        frameManager.frameLifecycleEvent(frame.id, 'load');
      }
    });
    session.on('Page.domContentEventFired', (_) {
      final frame = frameManager.mainFrame;
      if (frame != null) {
        frameManager.frameLifecycleEvent(frame.id, 'DOMContentLoaded');
      }
    });
  }

  /// The events every renderer session reports for its frames: the page's
  /// own session and, as upstream's `FrameSession`, the session of each
  /// out-of-process iframe. [scope] tells an iframe session's execution
  /// contexts apart from the page's; [ownFrameId] is that iframe's frame.
  void _wireFrameSession(dynamic s, {String? scope, String? ownFrameId}) {
    s.on('Runtime.executionContextCreated', (params) {
      final context = params['context'] as Map<String, dynamic>;
      final auxData = context['auxData'] as Map<String, dynamic>?;
      final frameId = auxData?['frameId'] as String?;
      if (frameId == null) return;
      // crPage.ts#_onExecutionContextCreated: the default context is the
      // main world, the one named after this page the utility world.
      final registry = auxData?['isDefault'] != false
          ? _contexts
          : context['name'] == utilityWorldName
              ? _utilityContexts
              : null;
      registry?.contextCreated(
          frameId, CrExecutionContext(s, context['id'] as int, scope: scope));
    });
    s.on('Runtime.executionContextDestroyed', (params) {
      final id = params['executionContextId'] as int;
      final contextId = scope == null ? id : '$scope:$id';
      _contexts.contextDestroyed(contextId);
      _utilityContexts.contextDestroyed(contextId);
      forgetExecutionContext(contextId);
    });
    s.on('Runtime.executionContextsCleared', (_) => _forgetSession(s));
    s.on('Page.fileChooserOpened',
        (Map<String, dynamic> params) => _onFileChooserOpened(s, params));
    s.on('Runtime.consoleAPICalled', _onConsoleAPICalled);
    s.on('Log.entryAdded', _onLogEntryAdded);
    s.on('Runtime.exceptionThrown', _onExceptionThrown);
    s.on('Runtime.bindingCalled',
        (Map<String, dynamic> params) => _onBindingCalled(s, scope, params));
    _wireWorkerEvents(s, ownerFrameId: ownFrameId);

    // Frame events
    s.on('Page.frameAttached', (params) {
      final frameId = params['frameId'] as String;
      if (frameId != ownFrameId && _oopifSessions.containsKey(frameId)) {
        // A remote -> local transition: the iframe is back in this renderer.
        _swappedIn.add(frameId);
        final frame = frameManager.frame(frameId);
        if (frame != null) frameManager.removeChildFrames(frame);
        return;
      }
      frameManager.frameAttached(frameId, params['parentFrameId'] as String?);
    });
    s.on('Page.frameNavigated', (params) {
      final frame = params['frame'] as Map<String, dynamic>;
      // Upstream drops the socket registry when the top document changes
      // (`frames.ts#_clearWebSockets`); sockets are not attributed to frames,
      // so only a main-frame navigation may clear it.
      if (frame['parentId'] == null) clearWebSockets();
      frameManager.frameNavigated(
        frame['id'] as String,
        // crPage.ts#_onFrameNavigated: the URL does not carry the fragment.
        '${frame['url']}${frame['urlFragment'] ?? ''}',
        frame['name'] as String? ?? '',
        frame['loaderId'] as String? ?? '',
        parentId: frame['parentId'] as String?,
      );
      // crPage.ts#_onFrameNavigated: the first real document has committed.
      if (frame['parentId'] == null &&
          !_firstNonInitialNavigationCommitted.isCompleted) {
        _firstNonInitialNavigationCommitted.complete();
      }
    });
    s.on('Page.frameDetached', (params) {
      final frameId = params['frameId'] as String;
      // crPage.ts `_onFrameDetached`: an iframe moving to its own renderer
      // detaches here with reason `swap` (before or after its target
      // attaches) and must stay in the tree for the new session.
      if (_oopifSessions.containsKey(frameId) && frameId != ownFrameId) return;
      if (params['reason'] == 'swap') {
        final frame = frameManager.frame(frameId);
        if (frame != null) frameManager.removeChildFrames(frame);
        return;
      }
      _forgetFrame(frameId);
      frameManager.frameDetached(frameId);
    });
    // crPage.ts#_onFrameRequestedNavigation.
    s.on('Page.frameRequestedNavigation', (params) {
      if (params['disposition'] == 'currentTab') {
        frameManager
            .frame(params['frameId'] as String)
            ?.onNavigationRequested();
      }
    });
    s.on('Page.navigatedWithinDocument', (params) {
      frameManager.frameNavigatedWithinDocument(
          params['frameId'] as String, params['url'] as String);
    });
    s.on('Page.lifecycleEvent', (params) {
      frameManager.frameLifecycleEvent(
        params['frameId'] as String,
        params['name'] as String,
        loaderId: params['loaderId'] as String?,
      );
    });
  }

  // ------------------------------------------------------- drag and drop

  /// Upstream's `safeNonStallingEvaluateInAllFrames`, for the drag manager:
  /// a frame that cannot answer (no context yet, gone, stalled) is null
  /// instead of holding the drag up.
  Future<List<Object?>> _evaluateInAllFrames(String expression) => Future.wait([
        for (final frame in frames)
          evaluateInFrame(frame, expression)
              .timeout(const Duration(seconds: 2))
              .then<Object?>((value) => value, onError: (Object _) => null),
      ]);

  // ------------------------------------------------------------ websockets

  /// CDP reports frame timestamps on the monotonic clock. The baseline is the
  /// difference between the wall time and the monotonic time of the handshake,
  /// which is the only event carrying both (`crNetworkManager.ts:541`).
  final _wsWallTimeBaseline = <String, double>{};

  double _wsWallTime(String requestId, dynamic timestamp) {
    final baseline = _wsWallTimeBaseline[requestId];
    final value = (timestamp as num?)?.toDouble();
    if (baseline == null || value == null) return -1;
    return baseline + value * 1000;
  }

  void _wireWebSocketEvents() {
    // Upstream wires these in crNetworkManager and forwards straight to the
    // frame manager; here the page owns the registry, so the page is where
    // they land. The protocol events and their payloads are unchanged.
    session.on('Network.webSocketCreated', (Map<String, dynamic> params) {
      onWebSocketCreated(
          params['requestId'] as String, params['url'] as String? ?? '');
    });
    session.on('Network.webSocketWillSendHandshakeRequest',
        (Map<String, dynamic> params) {
      final requestId = params['requestId'] as String;
      final wallTimeMs = ((params['wallTime'] as num?)?.toDouble() ?? 0) * 1000;
      final timestamp = (params['timestamp'] as num?)?.toDouble() ?? 0;
      _wsWallTimeBaseline[requestId] = wallTimeMs - timestamp * 1000;
      final request = params['request'] as Map<String, dynamic>? ?? const {};
      onWebSocketRequest(requestId,
          headers: headersObjectToArray(request['headers'], separator: '\n'),
          wallTimeMs: wallTimeMs);
    });
    session.on('Network.webSocketHandshakeResponseReceived',
        (Map<String, dynamic> params) {
      final response = params['response'] as Map<String, dynamic>? ?? const {};
      onWebSocketResponse(
        params['requestId'] as String,
        status: (response['status'] as num?)?.toInt() ?? 0,
        statusText: response['statusText'] as String? ?? '',
        headers: headersObjectToArray(response['headers'], separator: '\n'),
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

  final _workerSessions = <String, dynamic>{};

  /// Listens for the workers [s] auto-attaches: the page's session, an
  /// out-of-process iframe's, or a worker's own (nested workers). As in
  /// crPage.ts, the listeners belong to a frame session: [ownerFrameId] is
  /// its frame, null for the page's main frame.
  void _wireWorkerEvents(dynamic s, {String? ownerFrameId}) {
    s.on('Target.attachedToTarget', (Map<String, dynamic> params) {
      _onAttachedToTarget(s, params, ownerFrameId: ownerFrameId)
          .catchError((Object _) {});
    });
    s.on('Target.detachedFromTarget', (Map<String, dynamic> params) {
      final sessionId = params['sessionId'] as String?;
      if (sessionId == null) return;
      final targetId = (params['targetId'] ??
          (params['targetInfo'] as Map?)?['targetId']) as String?;
      if (targetId != null && _oopifSessions.containsKey(targetId)) {
        _onOopifDetached(targetId).catchError((Object _) {});
        return;
      }
      if (_workerSessions.remove(sessionId) == null) return;
      (session.connection as dynamic).closeSession(sessionId);
      removeWorker(sessionId);
    });
  }

  Future<void> _onAttachedToTarget(
      dynamic parentSession, Map<String, dynamic> params,
      {String? ownerFrameId}) async {
    final targetInfo = params['targetInfo'] as Map<String, dynamic>?;
    final sessionId = params['sessionId'] as String?;
    if (targetInfo == null || sessionId == null) return;
    if (targetInfo['type'] == 'iframe') {
      await _onOopifAttached(sessionId, targetInfo);
      return;
    }
    if (targetInfo['type'] != 'worker') {
      // Not something this port models. Detaching releases it; leaving it
      // attached and paused would hang the page.
      await parentSession
          .send('Target.detachFromTarget', {'sessionId': sessionId}).catchError(
              (Object _) => <String, dynamic>{});
      return;
    }

    final connection = session.connection as dynamic;
    final workerSession = connection.createSession(sessionId, 'worker');
    _workerSessions[sessionId] = workerSession;
    final worker = CoreWorker(targetInfo['url'] as String? ?? '');

    workerSession.once('Runtime.executionContextCreated',
        (Map<String, dynamic> event) {
      final context = event['context'] as Map<String, dynamic>? ?? const {};
      worker.createExecutionContext(
          CrExecutionContext(workerSession, (context['id'] as num?)?.toInt()));
    });
    // The worker starts paused (see the setAutoAttach in _initialize), so
    // its context can be announced before its script ran. From Chromium 143
    // on, `Inspector.workerScriptLoaded` says when it did; older ones only
    // announce the context once it is usable.
    if (browserMajorVersion >= 143) {
      workerSession.on('Inspector.workerScriptLoaded',
          ([dynamic _]) => worker.workerScriptLoaded());
    } else {
      worker.workerScriptLoaded();
    }
    addWorker(sessionId, worker);

    // The worker's console rides its own session, and upstream routes it
    // through the page tagged with the worker (`crPage.ts:797`), so a
    // `page.on('console')` listener sees it.
    workerSession.on('Runtime.consoleAPICalled', (Map<String, dynamic> event) {
      final stack = event['stackTrace'] as Map<String, dynamic>?;
      final frames = stack?['callFrames'] as List?;
      final top = (frames != null && frames.isNotEmpty)
          ? frames.first as Map<String, dynamic>
          : null;
      emit(
          'console',
          CoreConsoleMessage(
            type: normalizeConsoleType(event['type'] as String?),
            text: describeConsoleArgs(
                event['args'], RemoteObjectDialect.chromium),
            location: CoreSourceLocation(
              url: top?['url'] as String? ?? '',
              lineNumber: (top?['lineNumber'] as num?)?.toInt() ?? 0,
              columnNumber: (top?['columnNumber'] as num?)?.toInt() ?? 0,
            ),
            worker: worker,
          ));
    });
    // An uncaught error inside the worker is a page error upstream too.
    workerSession.on('Runtime.exceptionThrown', (Map<String, dynamic> event) {
      final details = event['exceptionDetails'] as Map<String, dynamic>?;
      if (details == null) return;
      emit('pageerror', pageErrorFromCdpExceptionDetails(details));
    });

    // crPage.ts#_onAttachedToTarget: the worker's requests are the page's
    // too, reported on the worker's own session and attributed to the frame
    // that created it (`targetInfo.parentFrameId`; for a nested worker, the
    // frame of the first one in the chain), or else to the frame whose
    // session attached it.
    final workerFrameId = targetInfo['parentFrameId'] as String? ??
        ownerFrameId ??
        targetId ??
        mainFrame.id;
    networkManager.addSession(workerSession, workerFrameId: workerFrameId);
    // A nested worker attaches to its parent worker's session.
    _wireWorkerEvents(workerSession, ownerFrameId: ownerFrameId);

    // Everything goes out at once and in order, before the worker is let
    // go: its script request and first fetches must already find the
    // Network domain on and the extra headers in place
    // (crNetworkManager.ts#addSession). Offline and the Fetch domain are the
    // frame's business: a worker's requests pause on the frame's session.
    // Best effort: the worker may be gone before any of this lands.
    Future<dynamic> quiet(String method, [Map<String, dynamic>? params]) =>
        Future<dynamic>.sync(() => workerSession.send(method, params))
            .catchError((Object _) => <String, dynamic>{});
    final headers = mergedExtraHTTPHeaders();
    await Future.wait(<Future<dynamic>>[
      quiet('Runtime.enable'),
      quiet('Network.enable'),
      if (headers.isNotEmpty)
        quiet('Network.setExtraHTTPHeaders', {'headers': headers}),
      quiet('Runtime.runIfWaitingForDebugger'),
      quiet('Target.setAutoAttach', {
        'autoAttach': true,
        'waitForDebuggerOnStart': true,
        'flatten': true,
      }),
    ]);
  }

  void _onDialogOpening(Map<String, dynamic> params) {
    dispatchDialog(Dialog(
      params['type'] as String? ?? 'alert',
      params['message'] as String? ?? '',
      params['defaultPrompt'] as String? ?? '',
      (accept, promptText) async {
        await session.send('Page.handleJavaScriptDialog', {
          'accept': accept,
          if (promptText != null) 'promptText': promptText,
        });
      },
    ));
  }

  void _onConsoleAPICalled(Map<String, dynamic> params) {
    // CDP replays the last 1000 console messages when Runtime is enabled,
    // tagged with executionContextId 0. Upstream drops them (crPage.ts:797)
    // and so must we, or every page starts by reporting the previous page's
    // console.
    final contextId = params['executionContextId'];
    if (contextId == null || contextId == 0) return;
    if (frameManager.interceptConsoleMessage(
        normalizeConsoleType(params['type'] as String?),
        describeConsoleArgs(params['args'], RemoteObjectDialect.chromium))) {
      return;
    }

    final stack = params['stackTrace'] as Map<String, dynamic>?;
    final frames = stack?['callFrames'] as List?;
    final top = (frames != null && frames.isNotEmpty)
        ? frames.first as Map<String, dynamic>
        : null;
    emit(
        'console',
        CoreConsoleMessage(
          type: normalizeConsoleType(params['type'] as String?),
          text:
              describeConsoleArgs(params['args'], RemoteObjectDialect.chromium),
          location: CoreSourceLocation(
            url: top?['url'] as String? ?? '',
            lineNumber: (top?['lineNumber'] as num?)?.toInt() ?? 0,
            columnNumber: (top?['columnNumber'] as num?)?.toInt() ?? 0,
          ),
        ));
  }

  void _onLogEntryAdded(Map<String, dynamic> params) {
    final entry = params['entry'] as Map<String, dynamic>?;
    if (entry == null) return;
    // Worker entries belong to the worker's own console (crPage.ts:858).
    // Everything else the browser itself reports - failed subresources, CSP
    // violations, deprecations - reaches the page console with the log level
    // standing in for the console type.
    if (entry['source'] == 'worker') return;
    emit(
        'console',
        CoreConsoleMessage(
          type: normalizeConsoleType(entry['level'] as String?),
          text: entry['text'] as String? ?? '',
          location: CoreSourceLocation(
            url: entry['url'] as String? ?? '',
            lineNumber: (entry['lineNumber'] as num?)?.toInt() ?? 0,
          ),
        ));
  }

  void _onExceptionThrown(Map<String, dynamic> params) {
    final details = params['exceptionDetails'] as Map<String, dynamic>?;
    if (details == null) return;
    emit('pageerror', pageErrorFromCdpExceptionDetails(details));
  }

  final _firstNonInitialNavigationCommitted = Completer<void>();

  /// crPage.ts `FrameSession._initialize`: a page whose main frame still has
  /// the initial empty document (url `''`, or `':'` before Chromium r1651606)
  /// is only handed out once its first real document (even `about:blank`)
  /// commits. A popup opened with `noopener` is that: reported on the empty
  /// document, its first evaluate raced the commit of its URL and failed with
  /// "Execution context was destroyed".
  Future<void> waitForInitialNavigation() async {
    final url = frameManager.mainFrame?.url;
    if (url == null || (url.isNotEmpty && url != ':')) return;
    await _firstNonInitialNavigationCommitted.future;
  }

  /// Create and initialize a new page.
  static Future<CrPage> create(dynamic session,
      {String? targetId,
      int browserMajorVersion = 0,
      CoreBrowserContext? browserContext,
      Future<void> Function(CDPSession session)? beforeResume,
      void Function(CrPage page)? onCreated}) async {
    final page = CrPage._(session, targetId, browserMajorVersion);
    onCreated?.call(page);
    // Known before the page runs, as upstream's CRPage is built with it: the
    // requests of a page not yet reported go to the context
    // (forwardNetworkEvents), a popup's navigation among them.
    page.browserContext = browserContext;
    await page._initialize(beforeResume);
    return page;
  }

  /// [beforeResume] sends the context's options to the page in the same
  /// batch, before `Runtime.runIfWaitingForDebugger`, as crPage.ts does.
  Future<void> _initialize(
      [Future<void> Function(CDPSession session)? beforeResume]) async {
    // Enable essential domains. The frame tree is asked for before the
    // lifecycle events are enabled, as crPage.ts does: enabling them replays
    // the current document's (`load` of a page that already loaded), which
    // only count once the frames are known.
    final frameTree = (session.send('Page.getFrameTree') as Future<dynamic>)
        .then((result) =>
            _handleFrameTree(result['frameTree'] as Map<String, dynamic>));
    await Future.wait(<Future<dynamic>>[
      session.send('Page.enable') as Future<dynamic>,
      frameTree,
      _createUtilityWorld(session, frameTree: frameTree),
      session.send('Page.setLifecycleEventsEnabled', {'enabled': true})
          as Future<dynamic>,
      session.send('Runtime.enable') as Future<dynamic>,
      session.send('Network.enable') as Future<dynamic>,
      session.send('Log.enable') as Future<dynamic>,
      session.send('Accessibility.enable') as Future<dynamic>,
      // crPage.ts:553: every page behaves as the focused one. Without it a
      // page left behind a popup is a background tab, and Chromium delays
      // its input until the tab would paint again (seconds per click).
      session.send('Emulation.setFocusEmulationEnabled', {'enabled': true})
          as Future<dynamic>,
      // Chromium only emits Page.frameAttached/frameNavigated for frames
      // created after Page.enable. The main frame predates it, so the tree
      // read above seeds it, or waitForMainFrame() would never complete.
      // Workers are sub-targets of the page, so the page session is where
      // they auto-attach; the browser-level auto-attach only sees page
      // targets.
      //
      // crPage.ts: the targets start paused, so that nothing a worker does
      // before its session is set up is lost — its script request, its
      // first fetches, its first console messages — and its requests already
      // carry the extra headers. Every target that attaches is resumed: a
      // worker or an out-of-process iframe once initialized, anything else
      // by detaching from it (see _onAttachedToTarget). It cannot be sent
      // after the resume below.
      session.send('Target.setAutoAttach', {
        'autoAttach': true,
        'waitForDebuggerOnStart': true,
        'flatten': true,
      }) as Future<dynamic>,
      // Upstream sends this last, in the same batch (crPage.ts:580): a page
      // the browser-level auto-attach paused (a popup, a new page) answers
      // none of the commands above until it runs. It is not only about the
      // page itself either: while a target auto-attached from `window.open`
      // has not been resumed, the opener's renderer stays blocked inside the
      // `window.open` call, so the evaluate or the click that opened the
      // popup never returns.
      if (beforeResume != null) beforeResume(session as CDPSession),
      session.send('Runtime.runIfWaitingForDebugger') as Future<dynamic>,
    ]);
  }

  void _handleFrameTree(Map<String, dynamic> frameTree) {
    final frame = frameTree['frame'] as Map<String, dynamic>;
    final parentId = frame['parentId'] as String?;
    frameManager.frameAttached(frame['id'] as String, parentId);
    frameManager.frameNavigated(
      frame['id'] as String,
      '${frame['url'] ?? ''}${frame['urlFragment'] ?? ''}',
      frame['name'] as String? ?? '',
      frame['loaderId'] as String? ?? '',
      parentId: parentId,
    );
    for (final child in frameTree['childFrames'] as List? ?? const []) {
      _handleFrameTree(child as Map<String, dynamic>);
    }
  }

  @override
  CoreFrame get mainFrame => frameManager.mainFrame!;

  /// crPage.ts#inputActionEpilogue.
  @override
  Future<void> inputActionEpilogue() async {
    try {
      await session.send('Page.enable');
    } catch (_) {}
  }

  @override
  List<CoreFrame> get frames => frameManager.frames;

  @override
  late final CoreCoverage coverage = CrCoverage(session);

  // --------------------------------------------------- init scripts

  /// Identifiers CDP gave the scripts currently installed, per session, so
  /// the next [applyInitScripts] can take them back off.
  final _initScriptIds = <dynamic, List<String>>{};

  /// The scripts last applied, replayed on each out-of-process iframe.
  List<CoreInitScript> _initScripts = const [];

  /// Binding channels already opened on this page.
  final _bindingChannels = <String>{};

  @override
  Future<void> applyInitScripts(List<CoreInitScript> scripts) async {
    _initScripts = List.of(scripts);
    for (final s in [session, ..._oopifSessions.values]) {
      await _installInitScripts(s);
    }
  }

  Future<void> _installInitScripts(dynamic s,
      {bool runImmediately = false}) async {
    for (final identifier in _initScriptIds.remove(s) ?? const <String>[]) {
      try {
        await s.send('Page.removeScriptToEvaluateOnNewDocument',
            {'identifier': identifier});
      } catch (_) {
        // The page may already be gone; the script goes with it.
      }
    }
    final ids = _initScriptIds[s] = <String>[];
    for (final script in _initScripts) {
      final result = await s.send('Page.addScriptToEvaluateOnNewDocument', {
        'source': script.source,
        // An iframe attached late already has its document: upstream runs
        // the scripts in it right away too.
        if (runImmediately) 'runImmediately': true,
      });
      final identifier = result['identifier'] as String?;
      if (identifier != null) ids.add(identifier);
    }
  }

  @override
  Future<void> installBindingChannel(String name) async {
    if (!_bindingChannels.add(name)) return;
    try {
      await session.send('Runtime.addBinding', {'name': name});
      for (final s in _oopifSessions.values) {
        await s.send('Runtime.addBinding', {'name': name}).catchError(
            (Object _) => <String, dynamic>{});
      }
    } catch (error) {
      _bindingChannels.remove(name);
      rethrow;
    }
  }

  @override
  Object? contextIdOf(CoreFrame frame) =>
      _contexts.contextFor(frame.id)?.contextId;

  void _onBindingCalled(dynamic s, String? scope, Map<String, dynamic> params) {
    if (params['name'] != kBindingChannelName) return;
    final payload = params['payload'];
    final contextId = (params['executionContextId'] as num?)?.toInt();
    if (payload is! String || contextId == null) return;
    // The context is addressed by id rather than looked up in the registry:
    // a binding can legitimately be called from a context the driver never
    // saw announced, and the answer still has to reach it.
    dispatchBindingCall(
        payload, CrExecutionContext(s, contextId, scope: scope));
  }

  void _forgetFrame(String frameId) {
    _contexts.frameDetached(frameId);
    _utilityContexts.frameDetached(frameId);
  }

  /// Drops the contexts of the renderer session [s].
  void _forgetSession(dynamic s) {
    bool ofSession(CoreExecutionContext context) =>
        context is CrExecutionContext && identical(context.session, s);
    _contexts.clearWhere(ofSession);
    _utilityContexts.clearWhere(ofSession);
  }

  /// crPage.ts `FrameSession._initialize`: the utility world is created for
  /// every new document through an empty script registered for it (sent in
  /// the initialization batch, returned here), and for the documents already
  /// there with `Page.createIsolatedWorld` once [frameTree] is known. Those
  /// are not awaited, as upstream's `_sendMayFail`: a paused target, or one
  /// held by a dialog, answers them only later, if ever.
  Future<dynamic> _createUtilityWorld(dynamic s,
      {required Future<void> frameTree, String? ownFrameId}) {
    Future<dynamic> mayFail(String method, Map<String, dynamic> params) =>
        Future<dynamic>.sync(() => s.send(method, params))
            .catchError((Object _) => <String, dynamic>{});
    frameTree.then((_) {
      for (final frame in ownFrameId == null
          ? frames.where((frame) => !_oopifSessions.containsKey(frame.id))
          : frames.where((frame) => frame.id == ownFrameId)) {
        // Frames might be removed before this lands.
        unawaited(mayFail('Page.createIsolatedWorld', {
          'frameId': frame.id,
          'grantUniveralAccess': true,
          'worldName': utilityWorldName,
        }));
      }
    }, onError: (Object _) {});
    return mayFail('Page.addScriptToEvaluateOnNewDocument',
        {'source': '', 'worldName': utilityWorldName});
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
        // The main frame's default context is addressable without an id, so a
        // missing creation event must not make the page unusable.
        fallback:
            frame.parentId == null ? CrExecutionContext(session, null) : null);
  }

  /// crPage.ts `_adoptElementHandle`: the node's backend id, resolved in the
  /// other context. Both live in the frame's renderer session.
  @override
  Future<CoreJSHandle> adoptElementHandle(
      CoreJSHandle handle, CoreExecutionContext to) async {
    final target = to as CrExecutionContext;
    final s = target.session;
    final described =
        await s.send('DOM.describeNode', {'objectId': handle.objectId});
    final backendNodeId = (described['node'] as Map)['backendNodeId'];
    final resolved = await s.send('DOM.resolveNode', {
      'backendNodeId': backendNodeId,
      'executionContextId': target.executionContextId,
    });
    final object = resolved['object'] as Map;
    return CrElementHandle(target, object['objectId'] as String);
  }

  // ------------------------------------------------ out-of-process iframes

  /// The session of each out-of-process iframe, by its frame id (which is
  /// also its target id), as upstream's `CRPage._sessions`.
  final _oopifSessions = <String, dynamic>{};

  /// Iframes whose parent renderer reported them again after their own
  /// session attached: a remote -> local transition, not a removal.
  final _swappedIn = <String>{};

  /// The renderer session that owns [frame]: the one of the nearest
  /// out-of-process iframe at or above it, or the page's.
  dynamic _sessionForFrame(CoreFrame? frame) {
    for (var f = frame; f != null; f = f.parentFrame) {
      final s = _oopifSessions[f.id];
      if (s != null) return s;
    }
    return session;
  }

  /// The session a handle lives in; protocol commands about its node have
  /// to go there.
  dynamic _sessionOf(CoreJSHandle handle) {
    if (handle is CrJSHandle) {
      final context = handle.context;
      if (context is CrExecutionContext) return context.session;
    }
    return session;
  }

  /// crPage.ts `FrameSession._onAttachedToTarget` for an `iframe` target.
  Future<void> _onOopifAttached(
      String sessionId, Map<String, dynamic> targetInfo) async {
    final connection = session.connection as dynamic;
    final s = connection.createSession(sessionId, 'iframe');
    // The frame id equals the target id.
    final frameId = targetInfo['targetId'] as String;
    var frame = frameManager.frame(frameId);
    final parentFrameId = targetInfo['parentFrameId'] as String?;
    if (frame == null && parentFrameId != null) {
      frameManager.frameAttached(frameId, parentFrameId);
      frame = frameManager.frame(frameId);
    }
    if (frame == null) {
      // The subtree may already be gone.
      await session
          .send('Target.detachFromTarget', {'sessionId': sessionId}).catchError(
              (Object _) => <String, dynamic>{});
      connection.closeSession(sessionId);
      return;
    }
    frameManager.removeChildFrames(frame);
    // The contexts the parent renderer had for it are gone with the swap.
    _forgetFrame(frameId);
    _oopifSessions[frameId] = s;
    _swappedIn.remove(frameId);
    _wireFrameSession(s, scope: sessionId, ownFrameId: frameId);
    networkManager.addSession(s);
    _wireRequestInterception(s);
    await _initializeOopif(s, frame);
  }

  /// crPage.ts `FrameSession._initialize` for a frame without a window.
  Future<void> _initializeOopif(dynamic s, CoreFrame frame) async {
    Future<dynamic> quiet(String method, [Map<String, dynamic>? params]) =>
        (s.send(method, params) as Future<dynamic>)
            .catchError((Object _) => <String, dynamic>{});
    await Future.wait(<Future<dynamic>>[
      quiet('Page.enable'),
      quiet('Page.setLifecycleEventsEnabled', {'enabled': true}),
      quiet('Runtime.enable'),
      quiet('Network.enable'),
      quiet('Log.enable'),
      quiet('Emulation.setFocusEmulationEnabled', {'enabled': true}),
    ]);
    final tree = await quiet('Page.getFrameTree');
    final frameTree = (tree as Map)['frameTree'];
    if (frameTree is Map<String, dynamic>) _handleFrameTree(frameTree);
    await _createUtilityWorld(s,
        frameTree: Future<void>.value(), ownFrameId: frame.id);
    await _installInitScripts(s, runImmediately: true)
        .catchError((Object _) {});
    for (final name in _bindingChannels) {
      await quiet('Runtime.addBinding', {'name': name});
    }
    final headers = mergedExtraHTTPHeaders();
    if (headers.isNotEmpty) {
      await quiet('Network.setExtraHTTPHeaders', {'headers': headers});
    }
    if (_fetchEnabled) {
      await quiet('Network.setCacheDisabled', {'cacheDisabled': true});
      await quiet('Fetch.enable', _fetchEnableParams);
    }
    await quiet('Target.setAutoAttach', {
      'autoAttach': true,
      'waitForDebuggerOnStart': true,
      'flatten': true,
    });
    await quiet('Runtime.runIfWaitingForDebugger');
    // The target was not paused (see the page's setAutoAttach), so its
    // document may have loaded before lifecycle events were on: report what
    // it already reached, so a wait for `load` on it does not hang.
    if (frame.isDetached) return;
    final state = await quiet('Runtime.evaluate',
        {'expression': 'document.readyState', 'returnByValue': true});
    final readyState = ((state as Map)['result'] as Map?)?['value'];
    if (readyState == 'interactive' || readyState == 'complete') {
      frameManager.frameLifecycleEvent(frame.id, 'DOMContentLoaded');
    }
    if (readyState == 'complete') {
      frameManager.frameLifecycleEvent(frame.id, 'load');
    }
  }

  /// crPage.ts `FrameSession._onDetachedFromTarget` for an iframe target.
  Future<void> _onOopifDetached(String frameId) async {
    final s = _oopifSessions[frameId];
    if (s == null) return;
    if (!_swappedIn.contains(frameId)) {
      // The detach may come before the parent's frameAttached of a remote ->
      // local transition; a roundtrip lets that one arrive first.
      await session
          .send('Page.enable')
          .catchError((Object _) => <String, dynamic>{});
      if (!_swappedIn.contains(frameId)) {
        _oopifSessions.remove(frameId);
        _forgetFrame(frameId);
        frameManager.frameDetached(frameId);
      }
    }
    if (identical(_oopifSessions[frameId], s)) _oopifSessions.remove(frameId);
    _swappedIn.remove(frameId);
    _initScriptIds.remove(s);
    _forgetSession(s);
    (session.connection as dynamic).closeSession(s.sessionId as String);
  }

  /// Where the viewport of the out-of-process iframe behind [s] sits in the
  /// top-level viewport: the content box of its owner element, measured by
  /// the parent's renderer (and that one's position, up the chain). Upstream
  /// (`_framePosition`) uses the owner's border box; the content box is
  /// where the iframe's own coordinates start.
  Future<CorePoint?> _framePosition(dynamic s) async {
    if (identical(s, session)) return (x: 0.0, y: 0.0);
    String? frameId;
    _oopifSessions.forEach((id, value) {
      if (identical(value, s)) frameId = id;
    });
    final frame = frameId == null ? null : frameManager.frame(frameId!);
    final parent = frame?.parentFrame;
    if (frame == null || parent == null) return null;
    final parentSession = _sessionForFrame(parent);
    try {
      final owner =
          await parentSession.send('DOM.getFrameOwner', {'frameId': frame.id});
      final resolved = await parentSession
          .send('DOM.resolveNode', {'backendNodeId': owner['backendNodeId']});
      final objectId = (resolved['object'] as Map?)?['objectId'] as String?;
      if (objectId == null) return null;
      try {
        final box =
            await parentSession.send('DOM.getBoxModel', {'objectId': objectId});
        final content = quadsFromFlatLists([box['model']['content']]).first;
        final rect = quadsBoundingRect([content])!;
        final outer = await _framePosition(parentSession);
        if (outer == null) return null;
        return (x: rect.x + outer.x, y: rect.y + outer.y);
      } finally {
        await parentSession
            .send('Runtime.releaseObject', {'objectId': objectId}).catchError(
                (Object _) => <String, dynamic>{});
      }
    } catch (_) {
      return null;
    }
  }

  @override
  Future<CoreFrame?> contentFrame(CoreJSHandle handle) async {
    if (handle is! CrJSHandle) return null;
    final info = await _sessionOf(handle)
        .send('DOM.describeNode', {'objectId': handle.objectId});
    final frameId = info['node']?['frameId'];
    if (frameId is! String) return null;
    return frameManager.frame(frameId);
  }

  /// crPage.ts#_getOwnerFrame: CDP reports the frame on the document
  /// element, so the node's document element is described.
  @override
  Future<String?> ownerFrameId(CoreJSHandle handle) async {
    if (handle is! CrJSHandle) return null;
    final client = handle.context.session;
    final result = await client.send('Runtime.callFunctionOn', {
      'functionDeclaration': '''(node) => {
        const doc = node;
        if (doc.documentElement && doc.documentElement.ownerDocument === doc)
          return doc.documentElement;
        return node.ownerDocument ? node.ownerDocument.documentElement : null;
      }''',
      'objectId': handle.objectId,
      'arguments': [
        {'objectId': handle.objectId}
      ],
      'returnByValue': false,
    });
    final objectId = result['result']?['objectId'];
    if (objectId is! String) return null;
    try {
      final info =
          await client.send('DOM.describeNode', {'objectId': objectId});
      final frameId = info['node']?['frameId'];
      return frameId is String ? frameId : null;
    } finally {
      final Future<dynamic> released =
          client.send('Runtime.releaseObject', {'objectId': objectId});
      released.ignore();
    }
  }

  @override
  Future<List<CoreQuad>?> getContentQuads(CoreJSHandle handle) async {
    final s = _sessionOf(handle);
    try {
      final result =
          await s.send('DOM.getContentQuads', {'objectId': handle.objectId});
      final position = await _framePosition(s);
      if (position == null) return null;
      return [
        for (final quad in quadsFromFlatLists(result['quads']))
          [for (final p in quad) (x: p.x + position.x, y: p.y + position.y)]
      ];
    } catch (_) {
      // sendMayFail upstream: a node with no layout object has no quads.
      return null;
    }
  }

  @override
  Future<CoreRect?> getBoundingBox(CoreJSHandle handle) async {
    final s = _sessionOf(handle);
    final Map<String, dynamic> result;
    try {
      result = await s.send('DOM.getBoxModel', {'objectId': handle.objectId});
    } catch (_) {
      return null;
    }
    final rect = quadsBoundingRect([
      quadsFromFlatLists([result['model']['border']]).first
    ])!;
    final position = await _framePosition(s);
    if (position == null) return null;
    return CoreRect(
        x: rect.x + position.x,
        y: rect.y + position.y,
        width: rect.width,
        height: rect.height);
  }

  @override
  Future<void> scrollIntoViewIfNeeded(CoreJSHandle handle) async {
    try {
      await scrollRectIntoViewIfNeeded(handle);
    } catch (_) {}
  }

  @override
  Future<String> scrollRectIntoViewIfNeeded(CoreJSHandle handle) =>
      _sessionOf(handle).send('DOM.scrollIntoViewIfNeeded', {
        'objectId': handle.objectId
      }).then<String>((_) => 'done', onError: scrollOutcomeOf);

  // ------------------------------------------------------------ navigation

  /// crPage.ts#_navigate: the referer goes out as given, also to another
  /// origin; no loaderId is a same-document navigation (an anchor).
  @override
  Future<String?> navigateFrame(
      CoreFrame frame, String url, String? referer) async {
    // An out-of-process iframe navigates through its own session.
    final result = await _sessionForFrame(frame).send('Page.navigate', {
      'url': url,
      'frameId': frame.id,
      if (referer != null) 'referrer': referer,
      if (referer != null) 'referrerPolicy': 'unsafeUrl',
    });
    final loaderId = result['loaderId'] as String?;
    final errorText = result['errorText'] as String?;
    if (errorText != null) {
      throw NavigationAbortedException(loaderId, '$errorText at $url');
    }
    return loaderId;
  }

  @override
  Future<void> reloadPage() async {
    await session.send('Page.reload');
  }

  @override
  Future<bool> navigateHistory(int delta) async {
    final history = await session.send('Page.getNavigationHistory');
    final entries = history['entries'] as List;
    final targetIndex = (history['currentIndex'] as int) + delta;
    if (targetIndex < 0 || targetIndex >= entries.length) return false;
    final entry = entries[targetIndex] as Map<String, dynamic>;
    await session.send('Page.navigateToHistoryEntry', {'entryId': entry['id']});
    return true;
  }

  /// Get the page title.
  Future<String> title() => mainFrame.title();

  /// Evaluate JavaScript in the page's main frame.
  @override
  Future<dynamic> evaluate(String expression) async {
    final frame = await frameManager.waitForMainFrame();
    return evaluateInFrame(frame, expression);
  }

  /// Fill an element using trusted CDP input events.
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
    await session.send('Input.insertText', {'text': text});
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

  @override
  Future<void> setDefaultBackgroundColor(
          ({int r, int g, int b, int a})? color) =>
      session.send('Emulation.setDefaultBackgroundColorOverride', {
        if (color != null)
          'color': {'r': color.r, 'g': color.g, 'b': color.b, 'a': color.a},
      }) as Future<void>;

  @override
  Future<List<int>> screenshotRect(CoreRect rect, CoreScreenshotOptions options,
      {bool fitsViewport = true}) async {
    var clipScale = 1.0;
    if (options.scale == 'css') {
      // A HiDPI screen would otherwise give an image larger than the CSS box.
      final ratio = await evaluate('() => window.devicePixelRatio') as num?;
      if (ratio != null && ratio > 0) clipScale = 1 / ratio.toDouble();
    }
    final result = await _captureScreenshot({
      'format': options.type,
      if (options.effectiveQuality != null) 'quality': options.effectiveQuality,
      'clip': {
        'x': rect.x,
        'y': rect.y,
        'width': rect.width,
        'height': rect.height,
        'scale': clipScale,
      },
      // This is how a full-page shot works without resizing the window.
      'captureBeyondViewport': !fitsViewport,
    });
    if (!fitsViewport && browserContext?.options.hasTouch == true) {
      // Capturing beyond the viewport resets touch emulation in Chromium,
      // so crPage.ts re-applies it (https://issues.chromium.org/558509412).
      await session
          .send('Emulation.setTouchEmulationEnabled', {'enabled': true});
    }
    return base64Decode(result['data'] as String);
  }

  /// Sends `Page.captureScreenshot` once the document that is there can be
  /// captured, and again if a new document replaces it meanwhile.
  ///
  /// crPage.ts#takeScreenshot reads `Page.getLayoutMetrics` first. Blink
  /// answers it, so a navigation that is committing answers from the new
  /// document, and the capture is not sent into the commit. Chromium never
  /// answers a capture whose document is replaced under it (one sent just
  /// before a reload, say): the main frame's commit is then the signal to
  /// read the metrics of the new document and capture again, which Chromium
  /// does answer, while the first capture is left unanswered. A document
  /// caught in the middle of being swapped is "not attached to an active
  /// page" for a moment; that is retried too, for a bounded time.
  Future<Map<String, dynamic>> _captureScreenshot(
      Map<String, dynamic> params) async {
    for (var swaps = 0;; swaps++) {
      try {
        return await _captureDocument(params);
      } on ProtocolException catch (error) {
        if (!error.message.contains('Not attached to an active page') ||
            swaps >= 50) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  }

  Future<Map<String, dynamic>> _captureDocument(
      Map<String, dynamic> params) async {
    while (true) {
      await session.send('Page.getLayoutMetrics');
      final committed = Completer<Object?>();
      void onNavigated(dynamic event) {
        final frame = (event as Map)['frame'] as Map?;
        if (frame != null &&
            frame['parentId'] == null &&
            !committed.isCompleted) {
          committed.complete(_newDocument);
        }
      }

      session.on('Page.frameNavigated', onNavigated);
      try {
        final capture = session.send('Page.captureScreenshot', params);
        final first = await Future.any<Object?>([capture, committed.future]);
        if (!identical(first, _newDocument)) {
          return first as Map<String, dynamic>;
        }
        // The first capture may still answer, or fail: neither matters now.
        unawaited(capture.then((_) {}, onError: (Object _) {}));
      } finally {
        session.off('Page.frameNavigated', onNavigated);
      }
    }
  }

  @override
  Future<List<int>> pdf(
      {String? path, CorePdfOptions options = const CorePdfOptions()}) async {
    final paper = options.paperSize;
    final result = await session.send('Page.printToPDF', {
      // Asking for a stream keeps a large document out of a single protocol
      // message, which is what upstream does too.
      'transferMode': 'ReturnAsStream',
      'landscape': options.landscape,
      'displayHeaderFooter': options.displayHeaderFooter,
      'headerTemplate': options.headerTemplate,
      'footerTemplate': options.footerTemplate,
      'printBackground': options.printBackground,
      'scale': options.scale,
      'paperWidth': paper.width,
      'paperHeight': paper.height,
      'marginTop': options.marginTop,
      'marginBottom': options.marginBottom,
      'marginLeft': options.marginLeft,
      'marginRight': options.marginRight,
      'pageRanges': options.pageRanges,
      'preferCSSPageSize': options.preferCSSPageSize,
      'generateTaggedPDF': options.tagged,
      'generateDocumentOutline': options.outline,
    });

    final handle = result['stream'] as String?;
    final bytes = handle == null
        ? base64Decode(result['data'] as String? ?? '')
        : await _readProtocolStream(handle);
    if (path != null) await File(path).writeAsBytes(bytes);
    return bytes;
  }

  /// Drains an `IO` stream handle. The browser decides the chunk size; the
  /// loop ends on `eof` and the handle is closed afterwards.
  Future<List<int>> _readProtocolStream(String handle) async {
    final chunks = <int>[];
    var eof = false;
    while (!eof) {
      final response = await session.send('IO.read', {'handle': handle});
      final data = response['data'] as String? ?? '';
      chunks.addAll(response['base64Encoded'] == true
          ? base64Decode(data)
          : utf8.encode(data));
      eof = response['eof'] == true;
    }
    await session.send('IO.close', {'handle': handle});
    return chunks;
  }

  bool _routeListenerInstalled = false;
  bool _fetchEnabled = false;
  final _attemptedAuthentications = <String>{};

  static const _fetchEnableParams = {
    'handleAuthRequests': true,
    'patterns': [
      {'requestStage': 'Request'}
    ]
  };

  /// Add a route interception handler.
  @override
  Future<void> route(Object urlPattern, void Function(CoreRoute) handler,
      {bool fromContext = false}) async {
    addRouteEntry(urlPattern, handler, fromContext: fromContext);
    await updateRequestInterception();
  }

  @override
  Future<void> unroute(Object urlPattern,
      {bool fromContext = false, void Function(CoreRoute)? handler}) async {
    removeRouteEntry(urlPattern, fromContext: fromContext, handler: handler);
    await updateRequestInterception();
  }

  /// Answers the Fetch events of [s]: the page's session or an
  /// out-of-process iframe's, whose requests pause on its own session.
  void _wireRequestInterception(dynamic s) {
    s.on('Fetch.requestPaused',
        (Map<String, dynamic> params) => _onRequestPaused(s, params));
    s.on('Fetch.authRequired', (Map<String, dynamic> params) {
      continueWithAuth(s, params, browserContext?.httpCredentials,
          _attemptedAuthentications);
    });
  }

  /// Turns the Fetch domain on while anything needs it: a route handler, or
  /// HTTP credentials to answer `Fetch.authRequired` with. Port of
  /// `crNetworkManager._updateProtocolRequestInterception`.
  Future<void> updateRequestInterception() async {
    if (!_routeListenerInstalled) {
      _routeListenerInstalled = true;
      _wireRequestInterception(session);
    }
    final wanted = hasRoutes || browserContext?.httpCredentials != null;
    networkManager.userInterception = hasRoutes;
    if (wanted == _fetchEnabled) return;
    networkManager.protocolInterception = wanted;
    _fetchEnabled = wanted;
    for (final s in [session, ..._oopifSessions.values]) {
      // crNetworkManager.ts#_updateProtocolRequestInterceptionForSession:
      // while requests pause, the cache is off, so that every one of them
      // reaches the handlers instead of being answered from disk.
      final cache =
          s.send('Network.setCacheDisabled', {'cacheDisabled': wanted});
      final sent = wanted
          ? s.send('Fetch.enable', _fetchEnableParams)
          : s.send('Fetch.disable');
      if (identical(s, session)) {
        await Future.wait<dynamic>([cache as Future<dynamic>, sent]);
      } else {
        await Future.wait<dynamic>([cache as Future<dynamic>, sent])
            .catchError((Object _) => <dynamic>[]);
      }
    }
    for (final s in _workerSessions.values) {
      await (s.send('Network.setCacheDisabled', {'cacheDisabled': wanted})
              as Future<dynamic>)
          .catchError((Object _) => <String, dynamic>{});
    }
  }

  void _onRequestPaused(dynamic s, Map<String, dynamic> params) =>
      networkManager.onRequestPaused(s, params);

  /// A request the network manager reported with a route: the handlers that
  /// claim its URL get it; with none, it goes out untouched.
  void _onRoute(CrRoute route) {
    if (!hasHandlerFor(route.request.url)) {
      route.continue_().catchError((Object _) {});
      return;
    }
    dispatchRoute(route);
  }

  @override
  Future<void> setInputFilePaths(
      CoreFrame frame, CoreJSHandle handle, List<String> paths) async {
    await _sessionOf(handle).send('DOM.setFileInputFiles', {
      'objectId': handle.objectId,
      'files': normalizeInputFilePaths(paths),
    });
  }

  @override
  Future<void> setInterceptFileChooser(bool enabled) async {
    await session
        .send('Page.setInterceptFileChooserDialog', {'enabled': enabled});
  }

  void _onFileChooserOpened(dynamic s, Map<String, dynamic> params) {
    // CDP hands over a backendNodeId, not an object id, so the node has to be
    // resolved into the frame's context before it can be used.
    final backendNodeId = params['backendNodeId'];
    final frameId = params['frameId'] as String?;
    if (backendNodeId == null || frameId == null) return;
    _resolveFileChooser(s, backendNodeId, frameId, params['mode'] as String?)
        .catchError((Object _) {});
  }

  Future<void> _resolveFileChooser(
      dynamic s, Object backendNodeId, String frameId, String? mode) async {
    final frame = frameManager.frame(frameId);
    if (frame == null) return;
    final context = await executionContextFor(frame) as CrExecutionContext;
    final resolved = await s.send('DOM.resolveNode', {
      'backendNodeId': backendNodeId,
      if (context.executionContextId != null)
        'executionContextId': context.executionContextId,
    });
    final object = resolved['object'] as Map?;
    if (object?['objectId'] == null) return;
    emit(
        'filechooser',
        CoreFileChooser(
          // A node: an element handle, as the other engines hand over.
          element: context.createHandle(object!.cast<String, dynamic>()),
          isMultiple: mode == 'selectMultiple',
        ));
  }

  @override
  Future<void> bringToFront() async {
    await session.send('Page.bringToFront');
  }

  @override
  Future<void> requestGC() async {
    await session.send('HeapProfiler.collectGarbage');
  }

  /// One command carries every media feature (crPage.ts `_updateEmulateMedia`);
  /// an empty string removes an override.
  @override
  Future<void> applyEmulatedMedia(CoreEmulatedMedia media) async {
    String value(String v) => v == 'no-override' ? '' : v;
    await session.send('Emulation.setEmulatedMedia', {
      'media': value(media.media),
      'features': [
        {'name': 'prefers-color-scheme', 'value': value(media.colorScheme)},
        {'name': 'prefers-reduced-motion', 'value': value(media.reducedMotion)},
        {'name': 'forced-colors', 'value': value(media.forcedColors)},
        {'name': 'prefers-contrast', 'value': value(media.contrast)},
      ],
    });
  }

  @override
  Future<void> setViewportSize(int width, int height) async {
    // Upstream keeps screen size equal to the viewport for a plain
    // setViewportSize (page.ts#setViewportSize) and keeps the context's
    // mobile flag and scale (crPage.ts#_updateViewport).
    final options = browserContext?.options;
    final isMobile = options?.isMobile ?? false;
    await session.send('Emulation.setDeviceMetricsOverride', {
      'mobile': isMobile,
      'width': width,
      'height': height,
      'screenWidth': width,
      'screenHeight': height,
      'deviceScaleFactor': options?.deviceScaleFactor ?? 1,
      'screenOrientation': isMobile
          ? (width > height
              ? {'angle': 90, 'type': 'landscapePrimary'}
              : {'angle': 0, 'type': 'portraitPrimary'})
          : {'angle': 0, 'type': 'landscapePrimary'},
      'dontSetVisibleSize': false,
    });
  }

  @override
  Future<void> setExtraHTTPHeaders(Map<String, String> headers) async {
    pageExtraHTTPHeaders = headers;
    await updateExtraHTTPHeaders();
  }

  /// Sends the context's extra headers merged with this page's. CDP keeps one
  /// set per page, so a change on either side resends both.
  Future<void> updateExtraHTTPHeaders() async {
    // CDP takes a plain object and upstream does not lower-case the names.
    final headers = {'headers': mergedExtraHTTPHeaders()};
    await session.send('Network.setExtraHTTPHeaders', headers);
    // crNetworkManager.ts#setExtraHTTPHeaders: every session, workers' too.
    for (final s in [..._oopifSessions.values, ..._workerSessions.values]) {
      await Future<dynamic>.sync(
              () => s.send('Network.setExtraHTTPHeaders', headers))
          .catchError((Object _) => <String, dynamic>{});
    }
  }

  @override
  bool get isClosed => _isClosed;

  /// Close the page.
  Future<void> close({bool runBeforeUnload = false}) async {
    if (_isClosed) return;
    if (runBeforeUnload) {
      // `Page.close` runs the beforeunload handlers, which may keep the page
      // open; upstream does not wait for the closure in this mode.
      await session.send('Page.close');
      return;
    }
    // Closing the target skips beforeunload, as upstream's `_closePage` does.
    final id = targetId;
    if (id == null) {
      await session.send('Page.close');
    } else {
      await (session.connection as dynamic)
          .send('Target.closeTarget', {'targetId': id});
    }
    if (!_isClosed) {
      await waitForEvent<dynamic>('close', timeout: const Duration(seconds: 10))
          .catchError((Object _) => null);
    }
  }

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

/// What [CrPage._captureScreenshot] races a capture against: the main frame
/// committed a new document.
const _newDocument = Object();
