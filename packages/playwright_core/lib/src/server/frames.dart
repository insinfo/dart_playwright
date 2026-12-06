import 'dart:async';
import 'dart:convert';
import 'package:playwright_isomorphic/playwright_isomorphic.dart';
import 'package:playwright_protocol/playwright_protocol.dart';
import 'core_js_handle.dart';
import 'core_page.dart';
import 'core_request.dart';
import 'core_response.dart';
import 'trace/trace_utils.dart';

/// frames.ts#DocumentInfo: a document a frame has (or is about to have), and
/// the request that brought it, when there was one.
class CoreDocumentInfo {
  /// The engine's id for the document: Chromium's and WebKit's `loaderId`,
  /// Juggler's `navigationId`. Null while the engine has not said.
  String? documentId;

  /// The navigation request, or null for a document that came from no
  /// network request (`about:blank`, `data:`, `document.open`).
  CoreRequest? request;

  CoreDocumentInfo(this.documentId, this.request);
}

/// frames.ts#NavigationEvent: one navigation of a frame, committed or not.
class CoreNavigationEvent {
  /// The frame URL after the navigation.
  final String url;

  /// The frame name after the navigation.
  final String name;

  /// The new document of a cross-document navigation; null for a
  /// same-document one (an anchor, `history.pushState`).
  final CoreDocumentInfo? newDocument;

  /// Why the navigation failed. When it is set the navigation did not commit.
  final NavigationAbortedException? error;

  CoreNavigationEvent(this.url, this.name, {this.newDocument, this.error});
}

/// frames.ts#NavigationAbortedError: a navigation the engine gave up on.
class NavigationAbortedException extends PlaywrightException {
  /// The document the failed navigation would have created.
  final String? documentId;

  NavigationAbortedException(this.documentId, super.message);

  @override
  String toString() => 'NavigationAbortedException: $message';
}

class CoreFrame {
  final CorePage page;
  final CoreFrameManager manager;

  /// The engine's id for this frame. Only the main frame's ever changes: a
  /// WebKit cross-process navigation commits a new main frame with an id of
  /// its own, and upstream re-keys the frame it had to keep its identity.
  String id;
  final String? parentId;
  String url = '';
  String name = '';
  String currentLoaderId = '';
  bool _detached = false;
  final Set<String> _lifecycleEvents = {};

  /// Stable identifier for this frame, in upstream's `frame@<32 hex>` shape.
  ///
  /// The trace format keys frame snapshots and HAR entries by it. The engine
  /// ids ([id]) are not usable there: they are per-engine and are reused.
  final String guid = 'frame@${createGuid()}';

  /// frames.ts#seq: this frame's number within the page, in the order the
  /// frames were attached. The refs of an `ai` aria snapshot of the frame
  /// carry it (`f3e2`), so `aria-ref=f3e2` finds its way back here; the main
  /// frame starts at 0 and gets a new number when it navigates away from a
  /// real document (see [onNavigated]).
  int seq;

  final EventEmitter _emitter = EventEmitter();

  CoreFrame({
    required this.page,
    required this.manager,
    required this.id,
    this.parentId,
  }) : seq = manager.allocateFrameSeq() {
    startNetworkIdleTimer();
  }

  // --------------------------------------------------------- network idle

  /// frames.ts#_inflightRequests: the requests of this frame still running.
  /// `networkidle` fires 500ms after the last one ended, once every child
  /// frame is idle too; the engines' own notions of it are not used, as
  /// upstream does not use them.
  final Set<CoreRequest> _inflightRequests = {};
  Timer? _networkIdleTimer;
  bool _firedNetworkIdleSelf = false;

  void startNetworkIdleTimer() {
    if (_networkIdleTimer != null) return;
    // frames.ts: never for a detached frame, nor twice for a document.
    if (_lifecycleEvents.contains('networkIdle') || _detached) return;
    _networkIdleTimer = Timer(const Duration(milliseconds: 500), () {
      _networkIdleTimer = null;
      _firedNetworkIdleSelf = true;
      manager.mainFrame?.recalculateNetworkIdle();
    });
  }

  void stopNetworkIdleTimer() {
    _networkIdleTimer?.cancel();
    _networkIdleTimer = null;
    _firedNetworkIdleSelf = false;
  }

  void inflightRequestStarted(CoreRequest request) {
    _inflightRequests.add(request);
    if (_inflightRequests.length == 1) stopNetworkIdleTimer();
  }

  void inflightRequestFinished(CoreRequest request) {
    if (!_inflightRequests.remove(request)) return;
    if (_inflightRequests.isEmpty) startNetworkIdleTimer();
  }

  /// frames.ts#_recalculateNetworkIdle: a frame is idle once it and its
  /// whole subtree are; [allowRemoving] is the frame whose new document may
  /// take the event back.
  void recalculateNetworkIdle([CoreFrame? allowRemoving]) {
    var idle = _firedNetworkIdleSelf;
    for (final child in childFrames) {
      child.recalculateNetworkIdle(allowRemoving);
      if (!child._lifecycleEvents.contains('networkIdle')) idle = false;
    }
    if (idle && !_lifecycleEvents.contains('networkIdle')) {
      manager.fireLifecycle(this, 'networkIdle');
    }
    if (!identical(allowRemoving, this) &&
        _lifecycleEvents.contains('networkIdle') &&
        !idle) {
      _lifecycleEvents.remove('networkIdle');
    }
  }

  CoreFrame? get parentFrame =>
      parentId == null ? null : manager.frame(parentId!);

  List<CoreFrame> get childFrames =>
      manager.frames.where((frame) => frame.parentId == id).toList();

  /// True once the frame has been removed from the page.
  bool get isDetached => _detached;

  void markDetached() {
    stopNetworkIdleTimer();
    _detached = true;
    if (!_detachedSignal.isCompleted) _detachedSignal.complete();
    _emitter.emit('detached');
  }

  final Completer<void> _detachedSignal = Completer<void>();

  /// Runs [operation], failing it with upstream's `Frame was detached` as
  /// soon as the frame goes away: an evaluation waiting on a promise, or on
  /// an execution context the frame will never get, would otherwise hang.
  Future<T> raceWithDetach<T>(Future<T> operation) {
    if (_detached) {
      operation.ignore();
      return Future<T>.error(PlaywrightException('Frame was detached'));
    }
    return Future.any<T>([
      operation,
      _detachedSignal.future
          .then<T>((_) => throw PlaywrightException('Frame was detached')),
    ]);
  }

  /// Evaluates [expression] in this frame's execution context of [world].
  Future<dynamic> evaluate(String expression,
          {CoreWorld world = CoreWorld.main}) =>
      raceWithDetach(page.evaluateInFrame(this, expression, world: world));

  /// Evaluates [expression] in this frame, returning a handle.
  Future<CoreJSHandle> evaluateHandle(String expression,
          {CoreWorld world = CoreWorld.main}) =>
      page.evaluateHandleInFrame(this, expression, world: world);

  /// Evaluates [expression] with the selector engine installed in this frame.
  Future<dynamic> evaluateInjected(String expression,
          {CoreWorld world = CoreWorld.main}) =>
      raceWithDetach(page.evaluateInjected(this, expression, world: world));

  /// Evaluates [expression] with the selector engine installed, returning a
  /// handle.
  Future<CoreJSHandle> evaluateHandleInjected(String expression,
          {CoreWorld world = CoreWorld.main}) =>
      raceWithDetach(
          page.evaluateHandleInjected(this, expression, world: world));

  /// The element behind [handle] (a handle of this frame) in [world]'s
  /// context: upstream's `adoptIfNeeded` for a world switch.
  Future<CoreJSHandle> adoptElementHandle(
          CoreJSHandle handle, CoreWorld world) async =>
      page.adoptElementHandle(
          handle, await page.executionContextFor(this, world: world));

  /// Navigates this frame to [url]; the main document's response, or null
  /// for a navigation that loads nothing from the network.
  Future<CoreResponse?> goto(String url,
          {WaitUntilState? waitUntil, Duration? timeout, String? referer}) =>
      page.gotoFrame(this, url,
          waitUntil: waitUntil, timeout: timeout, referer: referer);

  /// The frame's document title.
  ///
  /// frames.ts#_title: never fails. While a navigation takes the document
  /// away, the title is `Loading <url>` of the document on its way, or empty.
  Future<String> title() async {
    try {
      final result = await evaluate('document.title');
      return result?.toString() ?? '';
    } catch (_) {
      // A closed page still fails, as the call's progress does upstream.
      if (page.isClosed) rethrow;
      final url = _pendingDocument?.request?.url;
      if (url != null) return 'Loading $url';
      return '';
    }
  }

  /// The frame's full HTML.
  Future<String> content() async {
    const navigating = 'Unable to retrieve content because the page is '
        'navigating and changing the content.';
    final dynamic result;
    try {
      result = await evaluate(kContentExpression);
    } catch (error) {
      if (isExecutionContextGone(error)) {
        throw PlaywrightException(navigating);
      }
      rethrow;
    }
    final content = result?.toString() ?? '';
    // A document that just committed has no root until the parser starts.
    // Upstream reads the content in the utility world, whose context comes
    // later than the main world's this port uses, so it never sees that
    // moment; a navigation in progress is what it is, and what it says.
    if (content.isEmpty && !_lifecycleEvents.contains('DOMContentLoaded')) {
      throw PlaywrightException(navigating);
    }
    return content;
  }

  /// Replaces this frame's document with [html] and waits for it to reach
  /// [waitUntil].
  ///
  /// frames.ts#setContent: the lifecycle starts over right after
  /// `document.open()`, which the page tells through a tagged
  /// `console.debug` that the engine swallows, so the wait is for the events
  /// of the new content (its images and stylesheets loading), not for those
  /// the old document already fired.
  Future<void> setContent(String html,
      {WaitUntilState? waitUntil, Duration? timeout}) {
    final tag = '--playwright--set--content--${createGuid()}--';
    final targetEvent = _eventForState(waitUntil ?? WaitUntilState.load);
    return raceNavigationAction(() async {
      final opened = Completer<void>();
      manager.consoleMessageTags[tag] = () {
        // Clear the lifecycle right after document.open().
        clearLifecycle();
        if (!opened.isCompleted) opened.complete();
      };
      try {
        final lifecycle = opened.future.then((_) async {
          if (!_lifecycleEvents.contains(targetEvent)) {
            await _waitForLifecycleEvent(targetEvent);
          }
        });
        lifecycle.ignore();
        await evaluate('''() => {
          document.open();
          console.debug(${jsonEncode(tag)});
          document.write(${jsonEncode(html)});
          document.close();
        }''');
        await lifecycle;
      } finally {
        manager.consoleMessageTags.remove(tag);
      }
    }, timeout: timeout);
  }

  /// Polls [expression] in this frame until it is truthy.
  Future<dynamic> waitForFunction(String expression,
          {Duration? timeout, Duration? polling}) =>
      pollForTruthy(evaluate, expression, timeout: timeout, polling: polling);

  bool onLifecycleEvent(String eventName, {void Function()? beforeNotify}) {
    if (eventName == 'init') {
      _lifecycleEvents.clear();
    }
    if (eventName == 'networkidle') {
      eventName = 'networkIdle';
    }
    // Ours, computed from the requests in flight (see recalculateNetworkIdle).
    if (eventName == 'networkIdle' && !_computingNetworkIdle) return false;
    // Chromium can report the same lifecycle transition through both
    // Page.lifecycleEvent and its legacy Page.*EventFired counterpart.
    if (_lifecycleEvents.contains(eventName)) return false;
    _lifecycleEvents.add(eventName);
    beforeNotify?.call();
    _emitter.emit('lifecycle', eventName);
    return true;
  }

  bool _computingNetworkIdle = false;

  /// frames.ts#_onClearLifecycle: a new document starts with only `commit`,
  /// and with only its own request in flight.
  void clearLifecycle() {
    _lifecycleEvents.clear();
    final current = _currentDocument.request;
    _inflightRequests.removeWhere((request) => !identical(request, current));
    stopNetworkIdleTimer();
    if (_inflightRequests.isEmpty) startNetworkIdleTimer();
    manager.mainFrame?.recalculateNetworkIdle(this);
    onLifecycleEvent('commit');
  }

  // ------------------------------------------------------------ documents

  /// The document the frame shows now.
  CoreDocumentInfo _currentDocument = CoreDocumentInfo(null, null);

  /// The document a navigation in flight will commit, if any.
  CoreDocumentInfo? _pendingDocument;

  /// The navigation requests of this frame that have not finished, which is
  /// where [onNavigationRequested] finds the request of a document id.
  final _navigationRequests = <CoreRequest>{};

  /// The document a navigation in flight will commit, if any.
  CoreDocumentInfo? get pendingDocument => _pendingDocument;

  /// Completes once a navigation of this frame is in flight: at once when
  /// one already is, otherwise when the next one starts. What
  /// `frames.ts#raceAgainstEvaluationStallingEvents` races an evaluation
  /// against, since an evaluation sent then may only answer after the new
  /// document commits.
  ///
  /// [cancel] stops listening, for the caller that no longer cares.
  Future<void> navigationPending({Future<void>? cancel}) {
    if (_pendingDocument != null) return Future<void>.value();
    final completer = Completer<void>();
    void listener([dynamic _]) {
      if (!completer.isCompleted) completer.complete();
    }

    _emitter.once('pendingdocument', listener);
    cancel?.then((_) => _emitter.off('pendingdocument', listener));
    return completer.future;
  }

  void _announcePendingDocument() => _emitter.emit('pendingdocument');

  void _fireNavigation(CoreNavigationEvent event) =>
      _emitter.emit('navigation', event);

  /// frames.ts#frameCommittedNewDocumentNavigation.
  void onNavigated(String newUrl, String newName, String newLoaderId) {
    final previousUrl = url;
    url = newUrl;
    name = newName;
    // The same document reported twice (the frame tree read at startup after
    // the engine already announced it) is not a new navigation.
    if (newLoaderId.isNotEmpty && newLoaderId == currentLoaderId) {
      onLifecycleEvent('commit');
      _emitter.emit('navigated', url);
      return;
    }
    var documentId = newLoaderId.isEmpty ? null : newLoaderId;
    CoreDocumentInfo? keepPending;
    final pending = _pendingDocument;
    if (pending != null) {
      // Pending with an unknown id: assume it is the one being committed.
      pending.documentId ??= documentId;
      // And the other way round: Juggler commits `about:blank` once without
      // a navigation id, then again with the pending one's. The first is the
      // pending document, and the second only repeats it.
      documentId ??= pending.documentId;
      if (pending.documentId == documentId) {
        _currentDocument = pending;
      } else {
        // A newer navigation is already pending when the old one commits
        // (Chromium's error page after the next request went out): commit,
        // but keep the pending one, which is not done yet.
        keepPending = pending;
        _currentDocument = CoreDocumentInfo(documentId, null);
      }
      _pendingDocument = null;
    } else {
      _currentDocument = CoreDocumentInfo(documentId, null);
    }
    currentLoaderId = documentId ?? '';
    // Re-number the main frame when it navigates away from a real document,
    // so that aria refs (f<seq>e<n>) minted against the previous document do
    // not accidentally resolve to elements in the new one.
    if (identical(manager.mainFrame, this) &&
        previousUrl.isNotEmpty &&
        previousUrl != 'about:blank') {
      seq = manager.allocateFrameSeq();
    }
    clearLifecycle();
    _fireNavigation(
        CoreNavigationEvent(url, name, newDocument: _currentDocument));
    _emitter.emit('navigated', url);
    _pendingDocument = keepPending;
  }

  /// frames.ts#frameCommittedSameDocumentNavigation.
  void onNavigatedWithinDocument(String newUrl) {
    final pending = _pendingDocument;
    // WebKit announced the same-document navigation as requested; it is done.
    if (pending != null &&
        pending.documentId == null &&
        pending.request == null) {
      _pendingDocument = null;
    }
    url = newUrl;
    _fireNavigation(CoreNavigationEvent(url, name));
    _emitter.emit('navigated', url);
  }

  /// frames.ts#frameRequestedNavigation: the engine says a navigation of this
  /// frame is about to start, maybe naming the document it will create.
  void onNavigationRequested([String? documentId]) {
    for (final barrier in manager._signalBarriers) {
      barrier.addFrameNavigation(this);
    }
    final pending = _pendingDocument;
    // Do not lose the request of the navigation already pending.
    if (pending != null && pending.documentId == documentId) return;
    CoreRequest? request;
    if (documentId != null) {
      for (final candidate in _navigationRequests) {
        if (candidate.documentId == documentId) request = candidate;
      }
    }
    _pendingDocument = CoreDocumentInfo(documentId, request);
    _announcePendingDocument();
  }

  /// frames.ts#frameAbortedNavigation: the pending navigation failed, and
  /// whoever waits for it hears [errorText].
  void onNavigationAborted(String errorText, {String? documentId}) {
    final pending = _pendingDocument;
    if (pending == null) return;
    if (documentId != null && pending.documentId != documentId) return;
    _pendingDocument = null;
    _fireNavigation(CoreNavigationEvent(url, name,
        newDocument: pending,
        error: NavigationAbortedException(documentId, errorText)));
  }

  /// frames.ts#requestStarted: a navigation request makes its document the
  /// pending one.
  void onRequestStarted(CoreRequest request) {
    final documentId = request.documentId;
    if (documentId == null) return;
    _navigationRequests.add(request);
    _pendingDocument = CoreDocumentInfo(documentId, request);
    _announcePendingDocument();
  }

  void onRequestFinished(CoreRequest request) =>
      _navigationRequests.remove(request);

  /// frames.ts#requestFailed: the failure of the pending document's request
  /// is the failure of its navigation.
  void onRequestFailed(CoreRequest request) {
    _navigationRequests.remove(request);
    final pending = _pendingDocument;
    if (pending == null || !identical(pending.request, request)) return;
    onNavigationAborted(request.failure ?? 'Navigation failed',
        documentId: pending.documentId);
  }

  // ----------------------------------------------------------- navigating

  /// Runs [action], a navigation of this frame, failing it as soon as the
  /// frame detaches or the page goes away, and after [timeout].
  ///
  /// frames.ts#raceNavigationAction, plus the client's navigation waiter
  /// when [waiting] (`waitForNavigation`), whose messages differ: upstream's
  /// `page.goto` reports `Page crashed`, `waitForNavigation` reports
  /// `Navigation failed because page crashed!`. Upstream's `timeout: 0`
  /// waits forever; the timeout fails with the bare `dart:async`
  /// `TimeoutException`, which the client turns into upstream's message.
  Future<T> raceNavigationAction<T>(Future<T> Function() action,
      {Duration? timeout, bool waiting = false}) {
    final gone = manager.disconnectedError(waiting: waiting);
    if (gone != null) return Future<T>.error(gone);
    if (_detached) return Future<T>.error(_detachedError(waiting));
    final operation = action();
    // The losers of the race fail later; nobody listens to them any more.
    operation.ignore();
    var raced = Future.any<T>([
      operation,
      manager.disconnected
          .then<T>((_) => throw manager.disconnectedError(waiting: waiting)!),
      _detachedSignal.future.then<T>((_) => throw _detachedError(waiting)),
    ]);
    if (timeout != null && timeout != Duration.zero) {
      raced = raced.timeout(timeout);
    }
    return raced;
  }

  static PlaywrightException _detachedError(bool waiting) =>
      PlaywrightException(
          waiting ? 'Navigating frame was detached!' : 'Frame was detached');

  /// frames.ts#gotoImpl: runs [navigate], the engine command, and waits for
  /// the navigation it started to commit and reach [waitUntil].
  ///
  /// [navigate] completes with the id of the document the navigation will
  /// create, or null for a same-document navigation, and fails with a
  /// [NavigationAbortedException] when the engine refuses it. The result is
  /// the main resource's response, or null when nothing came from the
  /// network.
  Future<CoreResponse?> navigateWith(
      String url, Future<String?> Function() navigate,
      {WaitUntilState? waitUntil}) async {
    final waitUntilEvent = _eventForState(waitUntil ?? WaitUntilState.load);
    final events = <CoreNavigationEvent>[];
    void collect(dynamic event) => events.add(event as CoreNavigationEvent);
    _emitter.on('navigation', collect);
    String? newDocumentId;
    try {
      newDocumentId = await navigate();
    } finally {
      _emitter.off('navigation', collect);
    }

    CoreNavigationEvent event;
    if (newDocumentId != null) {
      // This very document, or any other that committed in its place.
      bool predicate(CoreNavigationEvent e) =>
          e.newDocument != null &&
          (e.newDocument!.documentId == newDocumentId || e.error == null);
      event = events.where(predicate).firstOrNull ??
          await _waitForNavigationEvent(predicate);
      if (event.newDocument!.documentId != newDocumentId) {
        throw NavigationAbortedException(
            newDocumentId,
            'Navigation to "$url" is interrupted by another navigation to '
            '"${event.url}"');
      }
      final error = event.error;
      if (error != null) throw error;
    } else {
      bool predicate(CoreNavigationEvent e) => e.newDocument == null;
      event = events.where(predicate).firstOrNull ??
          await _waitForNavigationEvent(predicate);
    }

    if (!_lifecycleEvents.contains(waitUntilEvent)) {
      await _waitForLifecycleEvent(waitUntilEvent);
    }
    final request = event.newDocument?.request;
    return request == null ? null : responseOfNavigation(request);
  }

  Future<CoreNavigationEvent> _waitForNavigationEvent(
      bool Function(CoreNavigationEvent) predicate) {
    final completer = Completer<CoreNavigationEvent>();
    void listener(dynamic value) {
      final event = value as CoreNavigationEvent;
      if (!completer.isCompleted && predicate(event)) completer.complete(event);
    }

    _emitter.on('navigation', listener);
    return completer.future
        .whenComplete(() => _emitter.off('navigation', listener));
  }

  /// The response that ended the redirect chain [request] started, once it
  /// arrived; null when the request failed without one.
  Future<CoreResponse?> responseOfNavigation(CoreRequest request) async {
    var last = request;
    while (last.redirectedTo != null) {
      last = last.redirectedTo!;
    }
    final known = last.response;
    if (known != null) return known;
    final completer = Completer<CoreResponse?>();
    final finalRequest = last;
    void onResponse(dynamic response) {
      if (response is CoreResponse &&
          identical(response.request, finalRequest) &&
          !completer.isCompleted) {
        completer.complete(response);
      }
    }

    page.on('response', onResponse);
    finalRequest.finished().then((_) {
      if (!completer.isCompleted) completer.complete(finalRequest.response);
    }).ignore();
    try {
      return await completer.future;
    } finally {
      page.off('response', onResponse);
    }
  }

  /// Waits until this frame's URL matches [expected].
  ///
  /// [expected] is a glob [String] in upstream's dialect (see `urlMatch.dart`),
  /// a [RegExp], or a `bool Function(Uri)`. A relative glob is resolved
  /// against the context's `baseURL`, exactly as `route` resolves its own.
  Future<void> waitForURL(Object expected,
      {WaitUntilState? waitUntil,
      Duration? timeout,
      void Function(String line)? log}) async {
    // client/frame.ts#waitForURL: already there, only the load state is
    // left; otherwise the navigation to it.
    if (_matchesURL(expected, url)) {
      return waitForLoadState(waitUntil ?? WaitUntilState.load,
          timeout: timeout);
    }
    await waitForNavigation(
        url: expected, waitUntil: waitUntil, timeout: timeout, log: log);
  }

  bool _matchesURL(Object expected, String value) =>
      urlMatches(page.browserContext?.options.baseURL, value, expected);

  /// Waits for a specific WaitUntilState for this frame's current navigation.
  Future<void> waitForLoadState(WaitUntilState state,
      {Duration? timeout}) async {
    final targetEvent = _eventForState(state);
    if (_lifecycleEvents.contains(targetEvent)) return;
    await raceNavigationAction(() => _waitForLifecycleEvent(targetEvent),
        timeout: timeout, waiting: true);
  }

  /// Waits for the next navigation of this frame and for it to reach
  /// [waitUntil]; the main resource's response, or null when the navigation
  /// loaded nothing from the network (or stayed in the same document).
  ///
  /// frames.ts#waitForNavigation, plus the client's waiter: the page
  /// crashing, closing or this frame detaching fail the wait at once. With
  /// [requiresNewDocument] a same-document navigation does not count, which
  /// is what `reload` asks for.
  Future<CoreResponse?> waitForNavigation(
      {Object? url,
      WaitUntilState? waitUntil,
      Duration? timeout,
      bool requiresNewDocument = false,
      void Function(String line)? log}) {
    return raceNavigationAction(
        () => waitForNextNavigation(
            url: url,
            waitUntil: waitUntil,
            requiresNewDocument: requiresNewDocument,
            log: log),
        timeout: timeout,
        waiting: true);
  }

  /// [waitForNavigation] without the race, for a caller that already runs
  /// inside [raceNavigationAction].
  ///
  /// [url], a glob, [RegExp] or predicate, skips the navigations to other
  /// URLs, as upstream's `waitForNavigation({ url })`; [log] hears the
  /// `navigated to` line of each navigation seen.
  Future<CoreResponse?> waitForNextNavigation(
      {Object? url,
      WaitUntilState? waitUntil,
      bool requiresNewDocument = false,
      void Function(String line)? log}) async {
    final targetEvent = _eventForState(waitUntil ?? WaitUntilState.load);
    final event = await _waitForNavigationEvent((event) {
      // Any failed navigation fails the wait.
      if (event.error != null) return true;
      if (requiresNewDocument && event.newDocument == null) return false;
      log?.call('  navigated to "${event.url}"');
      return url == null || _matchesURL(url, event.url);
    });
    final error = event.error;
    if (error != null) throw error;
    if (!_lifecycleEvents.contains(targetEvent)) {
      await _waitForLifecycleEvent(targetEvent);
    }
    final request = event.newDocument?.request;
    return request == null ? null : responseOfNavigation(request);
  }

  Future<void> _waitForLifecycleEvent(String targetEvent) {
    final completer = Completer<void>();
    void onEvent(dynamic eventName) {
      if (eventName == targetEvent && !completer.isCompleted) {
        completer.complete();
      }
    }

    _emitter.on('lifecycle', onEvent);
    return completer.future
        .whenComplete(() => _emitter.off('lifecycle', onEvent));
  }

  String _eventForState(WaitUntilState state) {
    switch (state) {
      case WaitUntilState.load:
        return 'load';
      case WaitUntilState.domcontentloaded:
        return 'DOMContentLoaded';
      case WaitUntilState.networkidle:
        return 'networkIdle';
      case WaitUntilState.commit:
        return 'commit';
    }
  }
}

class CoreFrameManager {
  final CorePage page;
  final _frames = <String, CoreFrame>{};
  int _nextFrameSeq = 0;

  /// frames.ts#_allocateFrameSeq.
  int allocateFrameSeq() => _nextFrameSeq++;
  String? _mainFrameId;
  final _mainFrameCompleter = Completer<CoreFrame>();

  CoreFrameManager(this.page) {
    // frames.ts#requestStarted/requestFailed: the navigation requests are
    // what tells a frame which document it is about to commit, and their
    // failure is how most failed navigations are reported.
    page.on('request', (dynamic request) {
      if (request is! CoreRequest) return;
      final frame = _frameOf(request);
      if (!_excludedFromNetworkIdle(request)) {
        frame?.inflightRequestStarted(request);
      }
      if (request.isNavigationRequest) frame?.onRequestStarted(request);
    });
    page.on('requestFinished', (dynamic request) {
      if (request is! CoreRequest) return;
      final frame = _frameOf(request);
      frame?.inflightRequestFinished(request);
      if (request.isNavigationRequest) frame?.onRequestFinished(request);
    });
    page.on('requestFailed', (dynamic request) {
      if (request is! CoreRequest) return;
      final frame = _frameOf(request);
      frame?.inflightRequestFinished(request);
      // Upstream's client hears `requestfailed` before the `goto` that the
      // failure aborts rejects: the event goes out at once, the reply only
      // after the server's await chain. The public streams deliver in a
      // microtask, so the navigation fails one microtask later, behind them.
      if (request.isNavigationRequest && frame != null) {
        scheduleMicrotask(() => frame.onRequestFailed(request));
      }
    });
    page.on('crash', ([dynamic _]) => _disconnect(crashed: true));
    page.on('close', ([dynamic _]) => _disconnect(crashed: false));
  }

  /// frames.ts#_isExcludedFromNetworkIdle: an open EventSource never ends.
  static bool _excludedFromNetworkIdle(CoreRequest request) =>
      request.resourceType == 'eventsource';

  /// Records [eventName] on [frame] and tells whoever waits, as an engine
  /// lifecycle event would.
  void fireLifecycle(CoreFrame frame, String eventName) {
    frame._computingNetworkIdle = true;
    try {
      frameLifecycleEvent(frame.id, eventName);
    } finally {
      frame._computingNetworkIdle = false;
    }
  }

  CoreFrame? _frameOf(CoreRequest request) {
    final frameId = request.frame;
    return frameId == null ? null : _frames['$frameId'];
  }

  // ------------------------------------------------------------- console

  /// The `console.debug` tags [CoreFrame.setContent] waits for.
  final consoleMessageTags = <String, void Function()>{};

  /// frames.ts#interceptConsoleMessage: true when the message is one of
  /// Playwright's own tags, which the engine must not report to the page's
  /// listeners.
  bool interceptConsoleMessage(String type, String text) {
    if (type != 'debug') return false;
    final handler = consoleMessageTags.remove(text);
    if (handler == null) return false;
    handler();
    return true;
  }

  // ---------------------------------------------------------- disconnect

  bool? _crashed;
  final _disconnected = Completer<void>();

  /// Completes when the page crashed or closed: page.ts#_didDisconnect, which
  /// is what fails every navigation still waiting.
  Future<void> get disconnected => _disconnected.future;

  void _disconnect({required bool crashed}) {
    if (_crashed != null) return;
    _crashed = crashed;
    _disconnected.complete();
  }

  /// Why a navigation cannot go on, or null while the page is open.
  ///
  /// A navigation ([waiting] false) fails as upstream's server fails it,
  /// with the page's own reason; a navigation waiter fails as upstream's
  /// client waiter does (`frame.ts#_setupNavigationWaiter`).
  PlaywrightException? disconnectedError({bool waiting = false}) {
    final crashed = _crashed;
    if (crashed == null) return null;
    if (crashed) {
      return PlaywrightException(
          waiting ? 'Navigation failed because page crashed!' : 'Page crashed');
    }
    final reason = page.closeReason;
    return TargetClosedException(
        'Target page, context or browser has been closed'
        '${reason == null ? '' : '\n$reason'}');
  }

  CoreFrame? get mainFrame =>
      _mainFrameId != null ? _frames[_mainFrameId!] : null;

  // ------------------------------------------------------ signal barriers

  final _signalBarriers = <SignalBarrier>{};

  /// frames.ts#waitForSignalsCreatedBy: runs [action], an input action, and
  /// then, when [waitAfter], waits for the top-level navigations it started
  /// to commit (or fail), so that whatever comes next sees the new page.
  ///
  /// [timeout] bounds the wait after the action, as upstream's progress
  /// does; [log] receives the `navigated to` lines of the call log.
  Future<T> waitForSignalsCreatedBy<T>(
      bool waitAfter, Future<T> Function() action,
      {Duration? timeout, void Function(String line)? log}) async {
    if (!waitAfter) return action();
    final barrier = SignalBarrier(log);
    _signalBarriers.add(barrier);
    try {
      final result = await action();
      await page.inputActionEpilogue();
      var wait = barrier.waitFor();
      if (timeout != null && timeout > Duration.zero) {
        wait = wait.timeout(timeout);
      }
      await wait;
      // Resolve in the next task, after all waitForNavigations.
      await Future<void>.delayed(Duration.zero);
      return result;
    } finally {
      _signalBarriers.remove(barrier);
    }
  }

  /// frames.ts#frameWillPotentiallyRequestNavigation: Juggler is about to
  /// run a link click, which may navigate.
  void frameWillPotentiallyRequestNavigation() {
    for (final barrier in _signalBarriers) {
      barrier.retain();
    }
  }

  /// frames.ts#frameDidPotentiallyRequestNavigation.
  void frameDidPotentiallyRequestNavigation() {
    for (final barrier in _signalBarriers) {
      barrier.release();
    }
  }

  List<CoreFrame> get frames => _frames.values.toList();

  CoreFrame? frame(String frameId) => _frames[frameId];

  Future<CoreFrame> waitForMainFrame(
      {Duration timeout = const Duration(seconds: 30)}) {
    final frame = mainFrame;
    if (frame != null) return Future.value(frame);
    return _mainFrameCompleter.future.timeout(timeout);
  }

  void frameAttached(String frameId, String? parentId) {
    if (_frames.containsKey(frameId)) return;
    final frame = CoreFrame(
      page: page,
      manager: this,
      id: frameId,
      parentId: parentId,
    );
    _frames[frameId] = frame;
    if (parentId == null) {
      _mainFrameId = frameId;
      if (!_mainFrameCompleter.isCompleted) {
        _mainFrameCompleter.complete(frame);
      }
    }
    page.emit('frameAttached', frame);
  }

  /// frames.ts#createDummyMainFrameIfNeeded: a page reported without ever
  /// having attached its main frame still needs one.
  void createDummyMainFrameIfNeeded() {
    if (mainFrame == null) frameAttached('<dummy>', null);
  }

  /// frames.ts#frameAttached for a main frame that already exists: a WebKit
  /// cross-process navigation commits a main frame with an id of its own,
  /// and the frame object stays, under the new id.
  void mainFrameIdChanged(String frameId) {
    final main = mainFrame;
    if (main == null || main.id == frameId) return;
    _frames.remove(main.id);
    main.id = frameId;
    _frames[frameId] = main;
    _mainFrameId = frameId;
  }

  void frameNavigated(String frameId, String url, String name, String loaderId,
      {String? parentId}) {
    var frame = _frames[frameId];
    if (frame == null) {
      // In some engines (like Firefox), we might not get frameAttached before navigated
      frameAttached(frameId, parentId);
      frame = _frames[frameId]!;
    } else if (frame.parentId == null) {
      // Trust the parent recorded when the frame was attached, not the one on
      // this event: Firefox's Page.navigationCommitted carries no
      // parentFrameId, so every child navigation used to promote the child to
      // main frame and misdirect per-frame evaluation.
      _mainFrameId = frameId;
      if (!_mainFrameCompleter.isCompleted) {
        _mainFrameCompleter.complete(frame);
      }
    }
    // frames.ts#frameCommittedNewDocumentNavigation: the old document's
    // frames went with it. Chromium does not report them detached.
    removeChildFrames(frame);
    frame.onNavigated(url, name, loaderId);
    page.emit('frameNavigated', frame);
    page.emit('publicFrameNavigated', frame);
  }

  /// frames.ts#frameCommittedSameDocumentNavigation. The client reports it
  /// as `framenavigated` too, so it goes out as `publicFrameNavigated` (the
  /// public event, both kinds) but not as `frameNavigated`, whose listeners
  /// take it as a new document.
  void frameNavigatedWithinDocument(String frameId, String url) {
    final frame = _frames[frameId];
    if (frame == null) return;
    frame.onNavigatedWithinDocument(url);
    page.emit('publicFrameNavigated', frame);
  }

  /// Detaches [frame]'s subtree but keeps [frame], as upstream's
  /// `removeChildFramesRecursively`: the frame moved to another renderer,
  /// which reports its children afresh.
  void removeChildFrames(CoreFrame frame) {
    for (final child in frame.childFrames) {
      frameDetached(child.id);
    }
  }

  void frameDetached(String frameId) {
    final frame = _frames[frameId];
    if (frame == null) return;
    // Detaching a frame detaches its whole subtree; the engines only report
    // the root of the removed tree.
    for (final child in frame.childFrames) {
      frameDetached(child.id);
    }
    _frames.remove(frameId);
    if (_mainFrameId == frameId) {
      _mainFrameId = null;
    }
    frame.markDetached();
    page.emit('frameDetached', frame);
    // frames.ts#frameDetached: a subtree that went away may have been all
    // that kept the rest from being idle.
    mainFrame?.recalculateNetworkIdle();
  }

  void frameLifecycleEvent(String frameId, String eventName,
      {String? loaderId}) {
    final frame = _frames[frameId];
    if (frame == null) return;
    // Chromium names the document of each event: one of a document that has
    // not committed yet (its `init`) or of the one it replaced must not touch
    // the current document's lifecycle. The commit itself is
    // Page.frameNavigated's.
    if (loaderId != null &&
        loaderId.isNotEmpty &&
        loaderId != frame.currentLoaderId) {
      return;
    }
    // client/frame.ts: the page hears `load` before whoever waits for the
    // frame's load state, so `waitForEvent('load')` resolves first.
    void emitPageEvent() {
      if (frameId != _mainFrameId) return;
      if (eventName == 'load') {
        page.emit('load');
      } else if (eventName == 'DOMContentLoaded') {
        page.emit('domcontentloaded');
      } else if (eventName == 'networkIdle' || eventName == 'networkidle') {
        page.emit('networkidle');
      }
    }

    final isNewEvent =
        frame.onLifecycleEvent(eventName, beforeNotify: emitPageEvent);
    if (!isNewEvent) return;
  }
}

/// frames.ts#SignalBarrier: holds an input action until the top-level
/// navigations it requested are done.
class SignalBarrier {
  final void Function(String line)? _log;
  int _protectCount = 0;
  final _done = Completer<void>();

  SignalBarrier(this._log) {
    retain();
  }

  Future<void> waitFor() {
    release();
    return _done.future;
  }

  void addFrameNavigation(CoreFrame frame) {
    // Auto-wait top-level navigations only.
    if (frame.parentId != null) return;
    retain();
    final navigated = Completer<void>();
    void onNavigation(dynamic event) {
      if (navigated.isCompleted) return;
      if ((event as CoreNavigationEvent).error == null) {
        _log?.call('  navigated to "${frame.url}"');
      }
      navigated.complete();
    }

    frame._emitter.on('navigation', onNavigation);
    Future.any<void>([
      navigated.future,
      frame._detachedSignal.future,
      frame.manager.disconnected,
    ]).whenComplete(() {
      frame._emitter.off('navigation', onNavigation);
      release();
    });
  }

  void retain() => ++_protectCount;

  void release() {
    --_protectCount;
    if (_protectCount == 0 && !_done.isCompleted) _done.complete();
  }
}
