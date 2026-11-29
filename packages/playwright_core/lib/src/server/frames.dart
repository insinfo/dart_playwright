import 'dart:async';
import 'package:playwright_isomorphic/playwright_isomorphic.dart';
import 'package:playwright_protocol/playwright_protocol.dart';
import 'core_js_handle.dart';
import 'core_page.dart';
import 'trace/trace_utils.dart';

class CoreFrame {
  final CorePage page;
  final CoreFrameManager manager;
  final String id;
  final String? parentId;
  String url = '';
  String name = '';
  String currentLoaderId = '';
  int _navigationOrdinal = 0;
  bool _detached = false;
  final Set<String> _lifecycleEvents = {};

  /// Stable identifier for this frame, in upstream's `frame@<32 hex>` shape.
  ///
  /// The trace format keys frame snapshots and HAR entries by it. The engine
  /// ids ([id]) are not usable there: they are per-engine and are reused.
  final String guid = 'frame@${createGuid()}';

  final EventEmitter _emitter = EventEmitter();

  CoreFrame({
    required this.page,
    required this.manager,
    required this.id,
    this.parentId,
  });

  CoreFrame? get parentFrame =>
      parentId == null ? null : manager.frame(parentId!);

  List<CoreFrame> get childFrames =>
      manager.frames.where((frame) => frame.parentId == id).toList();

  /// True once the frame has been removed from the page.
  bool get isDetached => _detached;

  void markDetached() {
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

  /// Evaluates [expression] in this frame's own execution context.
  Future<dynamic> evaluate(String expression) =>
      raceWithDetach(page.evaluateInFrame(this, expression));

  /// Evaluates [expression] in this frame, returning a handle.
  Future<CoreJSHandle> evaluateHandle(String expression) =>
      page.evaluateHandleInFrame(this, expression);

  /// Evaluates [expression] with the selector engine installed in this frame.
  Future<dynamic> evaluateInjected(String expression) =>
      raceWithDetach(page.evaluateInjected(this, expression));

  /// Evaluates [expression] with the selector engine installed, returning a
  /// handle.
  Future<CoreJSHandle> evaluateHandleInjected(String expression) =>
      raceWithDetach(page.evaluateHandleInjected(this, expression));

  /// Navigates this frame to [url].
  Future<void> goto(String url,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      page.gotoFrame(this, url, waitUntil: waitUntil, timeout: timeout);

  /// The frame's document title.
  Future<String> title() async {
    final result = await evaluate('document.title');
    return result?.toString() ?? '';
  }

  /// The frame's full HTML.
  Future<String> content() async {
    final dynamic result;
    try {
      result = await evaluate(kContentExpression);
    } catch (error) {
      if (isExecutionContextGone(error)) {
        throw PlaywrightException('Unable to retrieve content because the '
            'page is navigating and changing the content.');
      }
      rethrow;
    }
    return result?.toString() ?? '';
  }

  /// Replaces this frame's document with [html].
  Future<void> setContent(String html,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      setContentVia(evaluate, html, waitUntil: waitUntil, timeout: timeout);

  /// Polls [expression] in this frame until it is truthy.
  Future<dynamic> waitForFunction(String expression,
          {Duration? timeout, Duration? polling}) =>
      pollForTruthy(evaluate, expression, timeout: timeout, polling: polling);

  bool onLifecycleEvent(String eventName) {
    if (eventName == 'init') {
      _lifecycleEvents.clear();
    }
    if (eventName == 'networkidle') {
      eventName = 'networkIdle';
    }
    // Chromium can report the same lifecycle transition through both
    // Page.lifecycleEvent and its legacy Page.*EventFired counterpart.
    if (_lifecycleEvents.contains(eventName)) return false;
    _lifecycleEvents.add(eventName);
    _emitter.emit('lifecycle', eventName);
    return true;
  }

  void onNavigated(String newUrl, String newName, String newLoaderId) {
    final isNewDocument =
        newLoaderId.isNotEmpty && newLoaderId != currentLoaderId;
    url = newUrl;
    name = newName;
    if (isNewDocument || currentLoaderId.isEmpty) {
      _navigationOrdinal++;
      currentLoaderId = newLoaderId;
      _lifecycleEvents.clear();
    }
    onLifecycleEvent('commit');
    _emitter.emit('navigated', url);
  }

  void onNavigatedWithinDocument(String newUrl) {
    url = newUrl;
    _emitter.emit('navigated', url);
  }

  /// After a same-document navigation the engine answers the navigate command
  /// before (or after) it reports the new URL; upstream waits for
  /// `navigatedWithinDocument`, so `page.url()` is already the new one when
  /// goto returns. [urlBefore] is the URL read before the command went out.
  Future<void> settleSameDocument(String urlBefore,
      {Duration timeout = const Duration(seconds: 2)}) async {
    if (url != urlBefore) return;
    final done = Completer<void>();
    void onNavigated(dynamic _) {
      if (!done.isCompleted) done.complete();
    }

    _emitter.on('navigated', onNavigated);
    try {
      await done.future.timeout(timeout, onTimeout: () {});
    } finally {
      _emitter.off('navigated', onNavigated);
    }
  }

  /// Waits until this frame's URL matches [expected].
  ///
  /// [expected] is a glob [String] in upstream's dialect (see `urlMatch.dart`),
  /// a [RegExp], or a `bool Function(Uri)`. A relative glob is resolved
  /// against the context's `baseURL`, exactly as `route` resolves its own.
  Future<void> waitForURL(Object expected, {Duration? timeout}) async {
    if (_matchesURL(expected, url)) return;

    final completer = Completer<void>();
    void onNavigated(dynamic value) {
      if (!completer.isCompleted && _matchesURL(expected, value as String)) {
        completer.complete();
      }
    }

    _emitter.on('navigated', onNavigated);
    try {
      if (timeout == null) {
        await completer.future;
      } else {
        await completer.future.timeout(timeout);
      }
    } finally {
      _emitter.off('navigated', onNavigated);
    }
  }

  bool _matchesURL(Object expected, String value) =>
      urlMatches(page.browserContext?.options.baseURL, value, expected);

  /// Waits for a specific WaitUntilState for this frame's current navigation.
  Future<void> waitForLoadState(WaitUntilState state,
      {Duration? timeout}) async {
    final targetEvent = _eventForState(state);

    // If we already have the event, we are done!
    if (_lifecycleEvents.contains(targetEvent)) {
      return;
    }

    await _waitForLifecycleEvent(targetEvent, timeout: timeout);
  }

  /// Waits for a new navigation to complete to a specific state.
  Future<void> waitForNavigation(
      {WaitUntilState? waitUntil, Duration? timeout}) async {
    final targetEvent = _eventForState(waitUntil ?? WaitUntilState.load);
    final loaderId = currentLoaderId;
    final ordinal = _navigationOrdinal;
    await _waitForLifecycleEvent(
      targetEvent,
      requiredLoaderId: loaderId.isEmpty ? null : loaderId,
      requiredNavigationOrdinal: ordinal,
      timeout: timeout,
    );
  }

  Future<void> _waitForLifecycleEvent(String targetEvent,
      {String? requiredLoaderId,
      int? requiredNavigationOrdinal,
      Duration? timeout}) async {
    final completer = Completer<void>();

    void onEvent(dynamic eventName) {
      final loaderMatches = requiredLoaderId == null ||
          currentLoaderId.isEmpty ||
          currentLoaderId != requiredLoaderId;
      final navigationMatches = requiredNavigationOrdinal == null ||
          _navigationOrdinal != requiredNavigationOrdinal;
      if (loaderMatches &&
          navigationMatches &&
          eventName == targetEvent &&
          !completer.isCompleted) {
        completer.complete();
      }
    }

    _emitter.on('lifecycle', onEvent);

    try {
      // Upstream's `timeout: 0` waits forever.
      if (timeout != null && timeout != Duration.zero) {
        await completer.future.timeout(timeout);
      } else {
        await completer.future;
      }
    } finally {
      _emitter.off('lifecycle', onEvent);
    }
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
  String? _mainFrameId;
  final _mainFrameCompleter = Completer<CoreFrame>();

  CoreFrameManager(this.page);

  CoreFrame? get mainFrame =>
      _mainFrameId != null ? _frames[_mainFrameId!] : null;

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
    frame.onNavigated(url, name, loaderId);
    page.emit('frameNavigated', frame);
  }

  void frameNavigatedWithinDocument(String frameId, String url) {
    _frames[frameId]?.onNavigatedWithinDocument(url);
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
  }

  void frameLifecycleEvent(String frameId, String eventName,
      {String? loaderId}) {
    final frame = _frames[frameId];
    if (frame == null) return;
    // Recent Chromium versions can send the lifecycle `commit` without a
    // Page.frameNavigated event. Treat its loader as the new-document commit
    // so navigation waiters advance before DOMContentLoaded/load arrive.
    if (eventName == 'commit' &&
        loaderId != null &&
        loaderId.isNotEmpty &&
        loaderId != frame.currentLoaderId) {
      frame.onNavigated(frame.url, frame.name, loaderId);
      return;
    }
    final isNewEvent = frame.onLifecycleEvent(eventName);
    if (!isNewEvent) return;
    if (frameId == _mainFrameId) {
      if (eventName == 'load') {
        page.emit('load');
      } else if (eventName == 'DOMContentLoaded') {
        page.emit('domcontentloaded');
      } else if (eventName == 'networkIdle' || eventName == 'networkidle') {
        page.emit('networkidle');
      }
    }
  }
}
