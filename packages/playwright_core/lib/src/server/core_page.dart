import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright_isomorphic/playwright_isomorphic.dart';
import 'package:playwright_protocol/playwright_protocol.dart';
import '../accessibility.dart';
import 'core_browser.dart';
import 'core_coverage.dart';
import 'core_events.dart';
import 'core_file_chooser.dart';
import 'core_quads.dart';
import 'core_screenshot.dart';
import 'core_timeout_settings.dart';
import 'dialog.dart';
import 'trace/trace_utils.dart';
import 'keyboard.dart';
import 'core_js_handle.dart';
import 'remote_object_preview.dart' show jsString;
import 'core_request.dart';
import 'core_response.dart';
import 'core_route.dart';
import 'frames.dart';
import 'mouse.dart';
import 'injected/injected_script_source.dart';
import 'init_scripts.dart';
import 'core_web_socket.dart';
import 'core_worker.dart';
export 'remote_object_preview.dart'
    show describeConsoleArgs, RemoteObjectDialect;
export 'core_web_socket.dart'
    show
        CorePageWebSockets,
        CoreWebSocket,
        CoreWebSocketFrame,
        CoreWebSocketRequest,
        CoreWebSocketResponse,
        headersObjectToArray,
        stripFragmentFromUrl;
export 'core_worker.dart' show CorePageWorkers, CoreWorker;
export 'core_web_socket_route.dart'
    show
        CoreWebSocketData,
        CoreWebSocketRoute,
        CoreWebSocketRouteHandler,
        CoreWebSocketRouteManager;
export 'video/core_video.dart' show CoreVideo;
export 'core_download.dart' show CoreDownload;
export 'core_timeout_settings.dart';
export 'core_file_chooser.dart' show CoreFileChooser;
export 'core_screenshot.dart'
    show CoreRect, CoreScreenshotMask, CoreScreenshotOptions;
export 'core_events.dart'
    show CoreConsoleMessage, CorePageError, CoreSourceLocation;
export 'dialog.dart' show Dialog;
export 'keyboard.dart' show Keyboard;
export 'mouse.dart' show Mouse, RawMouse, RawTouchscreen, Touchscreen;
export 'frames.dart'
    show CoreFrame, CoreFrameManager, NavigationAbortedException;
export 'core_coverage.dart';
export 'core_quads.dart';
export 'init_scripts.dart'
    show
        CoreBinding,
        CoreBindingCallback,
        CoreBindingSource,
        CoreBrowserContextBindings,
        CoreInitScript,
        CorePageInitScripts,
        initScriptSource,
        kBindingChannelName;

enum WaitUntilState {
  load,
  domcontentloaded,
  networkidle,
  commit,
}

/// The JavaScript world of a frame an evaluation runs in: upstream's
/// `types.World`.
///
/// The main world is the page's own. The utility world is an isolated world
/// the driver creates in every frame: it shares the DOM with the page but
/// not its globals, so it cannot see nor be broken by what page scripts do
/// to `window` or to the built-in prototypes.
enum CoreWorld { main, utility }

/// A JavaScript execution context bound to one world of one frame.
abstract class CoreExecutionContext {
  /// Identifies the context. A navigation replaces the context and therefore
  /// the id, which is how cached in-page state is invalidated.
  Object get contextId;

  /// Evaluates [expression], returning the value by value.
  Future<dynamic> rawEvaluate(String expression);

  /// Evaluates [expression], returning a handle to the result.
  Future<CoreJSHandle> rawEvaluateHandle(String expression);
}

abstract class CorePage extends EventEmitter {
  /// Stable identifier for this page, in upstream's `page@<32 hex>` shape.
  ///
  /// The trace format keys pages by it: every `page`, `pageClosed`, console
  /// and snapshot event carries a `pageId`, and the viewer groups the timeline
  /// by page from that. Nothing else in the port needs it, so it is minted
  /// here and never sent to an engine.
  String get guid;

  CoreFrame get mainFrame;
  List<CoreFrame> get frames;

  /// page.ts#PageDelegate.inputActionEpilogue: what an engine runs after an
  /// input action, before waiting for the navigations it started.
  Future<void> inputActionEpilogue() async {}

  /// The `reason` given to `page.close`, or null.
  String? get closeReason;
  set closeReason(String? value);

  /// This page's default timeouts, falling back to its context's.
  ///
  /// The engines read the navigation timeout from here when a navigation
  /// does not pass one, so `context.setDefaultNavigationTimeout` reaches
  /// every page.
  CoreTimeoutSettings get timeoutSettings;

  /// The context this page belongs to, assigned when the context registers
  /// the page. Null only for a page that was built outside a context.
  CoreBrowserContext? get browserContext;
  set browserContext(CoreBrowserContext? value);

  /// The page that opened this one through `window.open` or a
  /// `target=_blank` link, or null for a page opened programmatically.
  CorePage? get opener;
  set opener(CorePage? value);

  /// The video of this page, when its context was created with `recordVideo`.
  ///
  /// Available from the moment the page appears, but the file it names is
  /// only complete once the page closes — see [CoreVideo].
  CoreVideo? get video;
  set video(CoreVideo? value);

  /// Whether the page has been closed (by [close], by the script, or because
  /// its context or browser went away).
  bool get isClosed;

  /// Navigates the main frame to [url]: the main resource's response (the
  /// last one of a redirect chain), or null when the navigation loaded
  /// nothing from the network (`about:blank`, `data:`, an anchor).
  Future<CoreResponse?> goto(String url,
      {WaitUntilState? waitUntil, Duration? timeout, String? referer});

  /// Reloads the page and waits for the navigation to reach [waitUntil].
  Future<CoreResponse?> reload({WaitUntilState? waitUntil, Duration? timeout});

  /// Navigates back in history. Null when there is no entry, or when the
  /// entry is in the same document.
  Future<CoreResponse?> goBack({WaitUntilState? waitUntil, Duration? timeout});

  /// Navigates forward in history; see [goBack].
  Future<CoreResponse?> goForward(
      {WaitUntilState? waitUntil, Duration? timeout});

  /// Replaces the document content and waits for it to reach [waitUntil].
  Future<void> setContent(String html,
      {WaitUntilState? waitUntil, Duration? timeout});

  /// Polls [expression] until it evaluates to a truthy value and returns it.
  Future<dynamic> waitForFunction(String expression,
      {Duration? timeout, Duration? polling});
  Future<void> waitForLoadState(
      {WaitUntilState state = WaitUntilState.load, Duration? timeout});

  /// Waits for the next navigation of the main frame; see [goto] for the
  /// result.
  Future<CoreResponse?> waitForNavigation(
      {WaitUntilState? waitUntil, Duration? timeout});
  Future<String> title();
  Future<dynamic> evaluate(String expression);
  Future<CoreJSHandle> evaluateHandle(String expression);
  Future<List<int>> screenshot(
      {String? path,
      CoreScreenshotOptions options = const CoreScreenshotOptions()});

  /// Captures exactly [rect], given in document coordinates.
  ///
  /// Document coordinates are the one system all three engines accept:
  /// Chromium's `clip` and Firefox's `clip` are always document-relative, and
  /// WebKit takes `coordinateSystem: 'Page'` for the same thing.
  Future<List<int>> screenshotRect(CoreRect rect, CoreScreenshotOptions options,
      {bool fitsViewport = true});

  /// Applies `style`, `caret` and `animations` to every frame of this page.
  /// See [CorePageScreenshot.preparePageForScreenshot].
  Future<void> preparePageForScreenshot(CoreScreenshotOptions options);

  /// Undoes [preparePageForScreenshot].
  Future<void> restorePageAfterScreenshot();

  /// Runs [capture] with the masks painted and `omitBackground` applied.
  /// See [CorePageScreenshot.screenshotWithDecorations].
  Future<List<int>> screenshotWithDecorations(
      CoreScreenshotOptions options, Future<List<int>> Function() capture);

  /// Renders the page to PDF.
  ///
  /// Chromium only; Firefox and WebKit have no print-to-PDF command in their
  /// protocols, so they throw.
  Future<List<int>> pdf({String? path, CorePdfOptions options});

  /// The accessibility tree of the page's main frame.
  ///
  /// See [CorePageAccessibility.accessibilitySnapshot].
  Future<AccessibilitySnapshot> accessibilitySnapshot(
      {bool interestingOnly = true, CoreFrame? frame});

  /// The aria snapshot YAML of the page's main frame.
  ///
  /// See [CorePageAccessibility.ariaSnapshot].
  Future<String> ariaSnapshot({CoreFrame? frame, String? selectorJs});

  /// Resizes the page viewport, overriding whatever the context set.
  Future<void> setViewportSize(int width, int height);

  /// Points the `<input type=file>` behind [handle] at [paths].
  ///
  /// The engines take file paths, not contents, so the files must exist on
  /// the machine running the browser.
  Future<void> setInputFilePaths(
      CoreFrame frame, CoreJSHandle handle, List<String> paths);

  /// Turns file chooser interception on or off.
  ///
  /// While on, the page never shows the native dialog and a `filechooser`
  /// event carrying a [CoreFileChooser] is emitted instead.
  Future<void> setInterceptFileChooser(bool enabled);

  /// Sets headers sent with every request this page makes.
  ///
  /// Replaces the previous set; pass an empty map to clear it. Header names
  /// keep the casing given here, as upstream does.
  Future<void> setExtraHTTPHeaders(Map<String, String> headers);

  // -------------------------------------------------------------- per frame

  /// The execution context of [frame] in [world].
  ///
  /// Waits briefly for the context to be created; a frame that has just been
  /// attached does not have one yet.
  Future<CoreExecutionContext> executionContextFor(CoreFrame frame,
      {Duration? timeout, CoreWorld world = CoreWorld.main});

  /// The element behind [handle], as a handle in [to]: upstream's
  /// `delegate.adoptElementHandle`, for an element that has to be used in
  /// another world of its frame.
  Future<CoreJSHandle> adoptElementHandle(
      CoreJSHandle handle, CoreExecutionContext to);

  /// Navigates [frame] (not necessarily the main frame) to [url]; see
  /// [goto] for the result.
  Future<CoreResponse?> gotoFrame(CoreFrame frame, String url,
      {WaitUntilState? waitUntil, Duration? timeout, String? referer});

  /// The frame owned by the `iframe`/`frame` element [handle] points at,
  /// or null when the element is not a frame owner.
  Future<CoreFrame?> contentFrame(CoreJSHandle handle);

  /// The content quads of the node behind [handle], in the top-level
  /// viewport's CSS pixels, as upstream's `delegate.getContentQuads`: every
  /// owning iframe's position and transform is already applied by the
  /// engine. Null when the node has no layout box (or is gone).
  Future<List<CoreQuad>?> getContentQuads(CoreJSHandle handle);

  /// The border box of the node behind [handle] in the top-level viewport's
  /// CSS pixels, as upstream's `delegate.getBoundingBox`; null when it has
  /// no layout box.
  Future<CoreRect?> getBoundingBox(CoreJSHandle handle);

  /// Scrolls the node behind [handle] into view through the protocol, as
  /// upstream's `scrollRectIntoViewIfNeeded`: unlike an in-page
  /// `scrollIntoView`, it also scrolls ancestor frames in another origin.
  /// Best effort; a node with no layout box is left alone.
  Future<void> scrollIntoViewIfNeeded(CoreJSHandle handle);

  /// Upstream's `scrollRectIntoViewIfNeeded`, with its outcome: `done`,
  /// `error:notvisible` for a node with no layout box (display: none) or
  /// `error:notconnected` for a node no longer in its document.
  Future<String> scrollRectIntoViewIfNeeded(CoreJSHandle handle);

  /// The engine id of the frame whose document the node behind [handle]
  /// belongs to (upstream's `getOwnerFrame`). It may be a frame of another
  /// page of the context, for a node adopted by a popup's document.
  Future<String?> ownerFrameId(CoreJSHandle handle) async => null;

  /// Evaluates [expression] in [frame]'s context in [world].
  Future<dynamic> evaluateInFrame(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main});

  /// Evaluates [expression] in [frame]'s context, returning a handle.
  Future<CoreJSHandle> evaluateHandleInFrame(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main});

  /// Like [evaluateInFrame], with `window.__pwDart` (the selector engine)
  /// installed in the context first.
  Future<dynamic> evaluateInjected(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main});

  /// Like [evaluateHandleInFrame], with the selector engine installed first.
  Future<CoreJSHandle> evaluateHandleInjected(
      CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main});

  /// Intercept network requests.
  ///
  /// [fromContext] marks a handler the owning context replayed onto this
  /// page; those are consulted only after every page-level handler declined.
  Future<void> route(Object urlPattern, void Function(CoreRoute) handler,
      {bool fromContext});

  /// Drops route handlers like [unroute], but leaves the engine's
  /// interception as it is until the next [unroute] or [route].
  void removeRouteEntry(Object? pattern,
      {bool fromContext = false, void Function(CoreRoute)? handler});

  /// Remove the route handlers of [urlPattern], or only [handler] among
  /// them when given; disables interception when none remain.
  Future<void> unroute(Object urlPattern,
      {bool fromContext, void Function(CoreRoute)? handler});

  /// Click [selector] using trusted protocol-level input events.
  ///
  /// [button] is 'left', 'middle' or 'right'. [position] is an offset from
  /// the element's top-left corner (defaults to its center). [delay] is
  /// held between press and release.
  Future<void> click(String selector,
      {String button = 'left',
      int clickCount = 1,
      Duration? delay,
      ({double x, double y})? position});

  /// Double-click [selector] using trusted protocol-level input events.
  Future<void> dblclick(String selector,
      {String button = 'left',
      Duration? delay,
      ({double x, double y})? position});

  /// Hover over [selector] using a trusted protocol-level mouse move.
  Future<void> hover(String selector, {({double x, double y})? position});

  /// Fill [selector] with [text] using trusted protocol-level input events.
  Future<void> fill(String selector, String text);

  // ---------------------------------------------------- frame-scoped input
  //
  // The `*Target` methods take a JS expression that evaluates to the element
  // inside [frame], so a locator can drive input on any frame without the
  // element having to be reachable by a CSS selector from the main document.

  /// Clicks the element [resolverJs] resolves to inside [frame], reaching it
  /// in [steps] mouse moves (one by default).
  ///
  /// With [hitTarget], the click is checked as it happens (upstream's hit
  /// target interceptor): the result is null when it reached the element,
  /// [kHitTargetNotConnected] when the element was gone, or the description
  /// of what intercepted it, in which case the page did not get the click.
  Future<String?> clickTarget(CoreFrame frame, String resolverJs,
      {String button = 'left',
      int clickCount = 1,
      Duration? delay,
      ({double x, double y})? position,
      int? steps,
      bool hitTarget = false});

  /// Double-clicks the element [resolverJs] resolves to inside [frame].
  /// See [clickTarget] for [hitTarget] and the result.
  Future<String?> dblclickTarget(CoreFrame frame, String resolverJs,
      {String button = 'left',
      Duration? delay,
      ({double x, double y})? position,
      int? steps,
      bool hitTarget = false});

  /// Hovers the element [resolverJs] resolves to inside [frame].
  /// See [clickTarget] for [hitTarget] and the result.
  Future<String?> hoverTarget(CoreFrame frame, String resolverJs,
      {({double x, double y})? position, bool hitTarget = false});

  /// Fills the element [resolverJs] resolves to inside [frame].
  Future<void> fillTarget(CoreFrame frame, String resolverJs, String text);

  /// The page's keyboard, dispatching trusted key events via the protocol.
  Keyboard get keyboard;

  /// The page's mouse, dispatching trusted mouse events via the protocol.
  Mouse get mouse;

  /// The page's touchscreen. Taps only reach the page when the context was
  /// created with `hasTouch`.
  Touchscreen get touchscreen;

  /// Taps the element [resolverJs] resolves to inside [frame].
  /// See [clickTarget] for [hitTarget] and the result.
  Future<String?> tapTarget(CoreFrame frame, String resolverJs,
      {({double x, double y})? position, bool hitTarget = false});

  /// The rectangle of the element [resolverJs] resolves to inside [frame],
  /// in the top document's coordinates, which is what the screenshot
  /// commands of all three engines speak.
  Future<CoreRect> documentRectForTarget(CoreFrame frame, String resolverJs);

  /// The top-level viewport point to aim at for the element [resolverJs]
  /// resolves to inside [frame].
  Future<({double x, double y})> clickPointForTarget(
      CoreFrame frame, String resolverJs,
      {({double x, double y})? position});

  /// Focuses [selector] then presses [key] (or a chord like 'Control+A').
  Future<void> press(String selector, String key);

  /// Focuses [selector] then types [text] character by character.
  Future<void> type(String selector, String text);

  /// Focuses the element [resolverJs] resolves to, then presses [key].
  Future<void> pressTarget(CoreFrame frame, String resolverJs, String key);

  /// Focuses the element [resolverJs] resolves to, then types [text].
  Future<void> typeTarget(CoreFrame frame, String resolverJs, String text);

  /// Focuses the element [resolverJs] resolves to inside [frame].
  Future<void> focusTarget(CoreFrame frame, String resolverJs);

  /// Registers a handler invoked when a JavaScript dialog opens. Without a
  /// handler, dialogs are auto-dismissed.
  void onDialog(void Function(Dialog dialog) handler);

  // --------------------------------------------------- init scripts

  /// Adds [source] to the scripts every new document of this page runs before
  /// any of its own. See [CorePageInitScripts.addInitScript].
  Future<CoreInitScript> addInitScript(String source);

  /// Exposes [name] as a function on this page. See
  /// [CorePageInitScripts.exposeBinding].
  Future<void> exposeBinding(String name, CoreBindingCallback callback,
      {bool noGlobal});

  /// Functions exposed on this page only.
  Map<String, CoreBinding> get pageBindings;

  /// Every init script this page installs, context's included.
  List<CoreInitScript> get allInitScripts;

  /// Engine hook, see [CorePageInitScripts.applyInitScripts].
  Future<void> applyInitScripts(List<CoreInitScript> scripts);

  /// Engine hook, see [CorePageInitScripts.installBindingChannel].
  Future<void> installBindingChannel(String name);

  /// Declares [binding] in the documents that are already open.
  Future<void> installBindingInLiveFrames(CoreBinding binding);

  /// WebSockets currently open on this page.
  ///
  /// The registry is dropped when the top document navigates, as upstream
  /// does; see [CorePageWebSockets].
  List<CoreWebSocket> get webSockets;

  /// Workers currently attached to this page. See [CorePageWorkers].
  List<CoreWorker> get workers;

  /// JavaScript and CSS coverage.
  ///
  /// **Chromium only.** Firefox and WebKit throw [UnsupportedError]: their
  /// protocols have no equivalent, and upstream Playwright exposes
  /// `page.coverage` on the Chromium page alone. See [CoreCoverage].
  CoreCoverage get coverage;

  /// Closes the page. With [runBeforeUnload] the page's `beforeunload`
  /// handlers run first and may keep it open (a `beforeunload` dialog);
  /// without, it closes unconditionally — upstream's two modes.
  Future<void> close({bool runBeforeUnload = false});

  // ------------------------------------------------------- page API tail

  /// Activates the page's tab, as a user switching to it would.
  Future<void> bringToFront();

  /// Asks the JavaScript engine to run a full garbage collection.
  Future<void> requestGC();

  /// Overrides CSS media features for this page. See [CorePageEmulation].
  Future<void> emulateMedia(
      {String? media,
      String? colorScheme,
      String? reducedMotion,
      String? forcedColors,
      String? contrast});

  /// The viewport this page was last sized to, or the context's, or null
  /// when neither set one. See [CorePageEmulation.viewportSize].
  ({int width, int height})? get viewportSize;

  /// Records the size [setViewportSize] applied, for [viewportSize].
  void recordViewportSize(int width, int height);

  /// The console messages kept for `page.consoleMessages()`. See
  /// [CorePageRecords].
  List<CoreConsoleMessage> consoleMessages({bool sinceNavigation = true});

  /// Forgets the kept console messages.
  void clearConsoleMessages();

  /// The uncaught errors kept for `page.pageErrors()`.
  List<CorePageError> pageErrors({bool sinceNavigation = true});

  /// Forgets the kept page errors.
  void clearPageErrors();

  /// The last requests this page issued, oldest first, for
  /// `page.requests()`. Typed [Object] because the request type lives in a
  /// library that imports this one.
  List<Object> get networkRequests;
}

/// The page an event payload (a console message, a download, a dialog) came
/// from.
///
/// The payloads are engine-neutral value objects with no back reference; the
/// page stamps them here when it emits them, so the public `page()` getters
/// work whichever stream — page's or context's — delivered the object.
final Expando<CorePage> coreEventPage = Expando<CorePage>('playwright.page');

/// One entry of a [CorePageRecords] buffer, with upstream's navigation mark.
class _Recorded<T> {
  final T value;

  /// Set on the last entry recorded before the main frame navigated to a new
  /// document: what follows it is "since navigation".
  bool navigationMark = false;

  _Recorded(this.value);
}

/// The bounded buffers behind `page.consoleMessages()`, `page.pageErrors()`
/// and `page.requests()`.
///
/// Upstream keeps them on the server page (`page.ts`: 200 console messages,
/// 200 errors, 100 requests) so that what happened before anybody subscribed
/// is still there to ask about. Recording happens in [emit], the single door
/// every one of those events goes through, so no engine driver has to know.
///
/// A main-frame navigation marks the last entry of the console and error
/// buffers, which is how the default `since-navigation` filter knows where
/// the current document began.
mixin CorePageRecords on EventEmitter {
  static const int _maxConsoleMessages = 200;
  static const int _maxPageErrors = 200;
  static const int _maxRequests = 100;

  final List<_Recorded<CoreConsoleMessage>> _consoleRecords = [];
  final List<_Recorded<CorePageError>> _pageErrorRecords = [];
  final List<Object> _requestRecords = [];

  @override
  bool emit(String event, [dynamic arg1, dynamic arg2, dynamic arg3]) {
    switch (event) {
      case 'console':
        if (arg1 is CoreConsoleMessage) {
          coreEventPage[arg1] = this as CorePage;
          _push(_consoleRecords, _Recorded(arg1), _maxConsoleMessages);
        }
      case 'pageerror':
        if (arg1 is CorePageError) {
          _push(_pageErrorRecords, _Recorded(arg1), _maxPageErrors);
        }
      case 'request':
        if (arg1 != null) _push(_requestRecords, arg1 as Object, _maxRequests);
      case 'download':
        if (arg1 != null) coreEventPage[arg1 as Object] = this as CorePage;
      case 'frameNavigated':
        if (arg1 is CoreFrame && arg1.parentFrame == null) {
          if (_consoleRecords.isNotEmpty) {
            _consoleRecords.last.navigationMark = true;
          }
          if (_pageErrorRecords.isNotEmpty) {
            _pageErrorRecords.last.navigationMark = true;
          }
        }
    }
    return super.emit(event, arg1, arg2, arg3);
  }

  static void _push<T>(List<T> list, T value, int limit) {
    list.add(value);
    if (list.length > limit) list.removeRange(0, list.length - limit);
  }

  static List<T> _since<T>(List<_Recorded<T>> records, bool sinceNavigation) {
    var start = 0;
    if (sinceNavigation) {
      final marked = records.lastIndexWhere((entry) => entry.navigationMark);
      start = marked + 1;
    }
    return [for (final entry in records.skip(start)) entry.value];
  }

  List<CoreConsoleMessage> consoleMessages({bool sinceNavigation = true}) =>
      _since(_consoleRecords, sinceNavigation);

  void clearConsoleMessages() => _consoleRecords.clear();

  List<CorePageError> pageErrors({bool sinceNavigation = true}) =>
      _since(_pageErrorRecords, sinceNavigation);

  void clearPageErrors() => _pageErrorRecords.clear();

  List<Object> get networkRequests => List.unmodifiable(_requestRecords);
}

/// The media features a page emulates, as upstream's `EmulatedMedia`.
///
/// Every field is either a value or `no-override`, which hands the feature
/// back to the browser.
typedef CoreEmulatedMedia = ({
  String media,
  String colorScheme,
  String reducedMotion,
  String forcedColors,
  String contrast,
});

/// Per-page emulation state: `page.emulateMedia()` and the viewport the page
/// was sized to.
///
/// Upstream's `page.emulatedMedia()` merges the page's overrides over the
/// context options; this does the same, so re-applying the page's media never
/// drops a `colorScheme` the context asked for. The engines only translate
/// the merged value into their own commands, in [applyEmulatedMedia].
mixin CorePageEmulation {
  CoreBrowserContext? get browserContext;

  String? _media;
  String? _colorScheme;
  String? _reducedMotion;
  String? _forcedColors;
  String? _contrast;
  ({int width, int height})? _viewportOverride;

  /// Sends [media] to the browser. Implemented by each engine page.
  Future<void> applyEmulatedMedia(CoreEmulatedMedia media);

  /// The page's media overrides merged over the context's options.
  CoreEmulatedMedia get emulatedMedia {
    // page.ts#emulatedMedia: what the page did not override comes from the
    // context, and what neither set is pinned to upstream's defaults.
    final options = browserContext?.options;
    return (
      media: _media ?? 'no-override',
      colorScheme: _colorScheme ?? options?.colorScheme ?? 'light',
      reducedMotion:
          _reducedMotion ?? options?.reducedMotion ?? 'no-preference',
      forcedColors: _forcedColors ?? options?.forcedColors ?? 'none',
      contrast: _contrast ?? 'no-preference',
    );
  }

  /// Applies the given overrides; a null argument leaves that feature as it
  /// was, `no-override` resets it.
  ///
  /// On failure the previous state is restored, as upstream does, and the
  /// error is rethrown.
  Future<void> emulateMedia(
      {String? media,
      String? colorScheme,
      String? reducedMotion,
      String? forcedColors,
      String? contrast}) async {
    final previous =
        (_media, _colorScheme, _reducedMotion, _forcedColors, _contrast);
    if (media != null) _media = media;
    if (colorScheme != null) _colorScheme = colorScheme;
    if (reducedMotion != null) _reducedMotion = reducedMotion;
    if (forcedColors != null) _forcedColors = forcedColors;
    if (contrast != null) _contrast = contrast;
    try {
      await applyEmulatedMedia(emulatedMedia);
    } catch (_) {
      _media = previous.$1;
      _colorScheme = previous.$2;
      _reducedMotion = previous.$3;
      _forcedColors = previous.$4;
      _contrast = previous.$5;
      rethrow;
    }
  }

  /// The viewport the page was last sized to with `setViewportSize`, else
  /// the context's `viewport` option, else null — which is what upstream
  /// returns for a context created without a viewport.
  ({int width, int height})? get viewportSize =>
      _viewportOverride ?? browserContext?.options.viewport;

  void recordViewportSize(int width, int height) {
    _viewportOverride = (width: width, height: height);
  }
}

/// Whether [expression] is a function the caller means to be *called*, rather
/// than a value to evaluate. Shared by `evaluate` and by the init scripts, so
/// both agree on what counts as a function.
bool isFunctionExpression(String expression) {
  final trimmed = expression.trim();
  return trimmed.startsWith('function') ||
      trimmed.startsWith('async function') ||
      // The parameter list holds no parenthesis: `(() => 1)()` is a call of
      // an arrow, not an arrow itself.
      RegExp(r'^(?:async\s+)?(?:\([^()]*\)|[A-Za-z_$][\w$]*)\s*=>')
          .hasMatch(trimmed);
}

/// Wraps a bare arrow/function expression in a call, so that both
/// `() => 2 + 2` and `2 + 2` evaluate to `4`.
String wrapEvaluationExpression(String expression) {
  return isFunctionExpression(expression) ? '($expression)()' : expression;
}

/// Ownership links every page carries: the context that owns it and the page
/// that opened it.
mixin CorePageOwnership {
  CoreBrowserContext? browserContext;
  CorePage? opener;

  /// See [CorePage.video]. Set by the context when it adopts the page.
  CoreVideo? video;

  /// See [CorePage.guid].
  final String guid = 'page@${createGuid()}';

  /// The `reason` given to `page.close`, reported by what the closure
  /// interrupts. Null when nobody gave one.
  String? closeReason;

  /// See [CorePage.timeoutSettings].
  late final CoreTimeoutSettings timeoutSettings =
      CoreTimeoutSettings(parent: () => browserContext?.timeoutSettings);

  /// The headers `page.setExtraHTTPHeaders` asked for, kept so a change on
  /// the context can be merged with them instead of replacing them.
  Map<String, String>? pageExtraHTTPHeaders;

  /// The context's extra headers with this page's on top, which is what
  /// upstream sends (`network.mergeHeaders`). Names compare
  /// case-insensitively; the later spelling wins.
  Map<String, String> mergedExtraHTTPHeaders() =>
      mergeHeaders([browserContext?.extraHTTPHeaders, pageExtraHTTPHeaders]);
}

/// Dialog dispatch shared by the engine pages.
///
/// Upstream dismisses a dialog that nobody is watching, because a modal
/// dialog blocks the renderer and an unobserved one would hang the script.
/// "Watching" means either the imperative [onDialog] handler, a subscriber on
/// the page's `dialog` stream, or a subscriber on the context's.
mixin CorePageDialogs on EventEmitter {
  /// Supplied by [CorePageOwnership]; the context also receives `dialog`.
  CoreBrowserContext? get browserContext;

  void Function(Dialog dialog)? _dialogHandler;

  /// Registers the dialog handler (replaces any previous one).
  void onDialog(void Function(Dialog dialog) handler) {
    _dialogHandler = handler;
  }

  final List<Completer<void>> _dialogWaiters = [];

  /// Completes when the next dialog opens. Unlike listening to `'dialog'`,
  /// waiting here does not count as watching, so it does not keep the dialog
  /// from being auto-dismissed. [cancel] stops waiting.
  Future<void> nextDialogOpened({Future<void>? cancel}) {
    final waiter = Completer<void>();
    _dialogWaiters.add(waiter);
    cancel?.then((_) => _dialogWaiters.remove(waiter));
    return waiter.future;
  }

  /// Routes an opened [dialog] to whoever is watching, or auto-dismisses it.
  void dispatchDialog(Dialog dialog) {
    final waiters = List.of(_dialogWaiters);
    _dialogWaiters.clear();
    for (final waiter in waiters) {
      waiter.complete();
    }
    dialog.page = this;
    dialog.onClosed = () => emit('dialogclosed', dialog);
    final handler = _dialogHandler;
    final context = browserContext;
    final watchedByPage = listenerCount('dialog') > 0;
    final watchedByContext =
        context != null && context.listenerCount('dialog') > 0;

    if (handler == null && !watchedByPage && !watchedByContext) {
      dialog.dismiss();
      return;
    }

    if (handler != null) handler(dialog);
    // Dialog.accept/dismiss are idempotent, so reaching several watchers is
    // safe: the first decision wins and the rest are no-ops.
    if (watchedByPage) emit('dialog', dialog);
    if (watchedByContext) context.emit('dialog', dialog);
  }
}

/// Screenshot geometry shared by the engine pages.
///
/// The engines differ in what they accept, but all three take a rectangle in
/// document coordinates, so the rectangle is computed once here and each
/// driver only has to translate the options.
mixin CorePageScreenshot {
  Future<dynamic> evaluate(String expression);

  Future<List<int>> screenshotRect(CoreRect rect, CoreScreenshotOptions options,
      {bool fitsViewport = true});

  /// Every frame of this page, so the capture preparation reaches all of them.
  List<CoreFrame> get frames;

  /// Evaluates [expression] in [frame] with `window.__pwDart` installed.
  Future<dynamic> evaluateInjected(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main});

  /// Overrides the colour painted behind the document, or restores the
  /// engine's own when [color] is null. Only Chromium and WebKit have the
  /// command; Firefox throws, which is what upstream's `ffPage` does too.
  Future<void> setDefaultBackgroundColor(({int r, int g, int b, int a})? color);

  /// Whether this engine needs a stylesheet toggled to flush pending
  /// animations before a capture. Only WebKit does; port of
  /// `shouldToggleStyleSheetToSyncAnimations`.
  bool get shouldToggleStyleSheetToSyncAnimations => false;

  /// The document rectangle a screenshot with [options] should capture, plus
  /// whether it fits in the viewport (which is what tells Chromium to capture
  /// beyond it).
  Future<({CoreRect rect, bool fitsViewport})> screenshotRectFor(
      CoreScreenshotOptions options) async {
    // One string rather than an object: upstream reads these in the utility
    // world, out of the page's reach, while here they come from the main
    // one, where Juggler serializes an object result with the page's own
    // `Array` (a page that deleted it fails every Firefox evaluation that
    // returns one). A string is returned as is on every engine.
    final raw = await _evaluateAcrossNavigations('''
      () => {
        const body = document.body;
        const root = document.documentElement;
        const max = (a, b) => (a > b ? a : b);
        const documentWidth = max(max(max(body ? body.scrollWidth : 0,
            root.scrollWidth), max(body ? body.offsetWidth : 0,
            root.offsetWidth)), max(body ? body.clientWidth : 0,
            root.clientWidth));
        const documentHeight = max(max(max(body ? body.scrollHeight : 0,
            root.scrollHeight), max(body ? body.offsetHeight : 0,
            root.offsetHeight)), max(body ? body.clientHeight : 0,
            root.clientHeight));
        return window.scrollX + ' ' + window.scrollY + ' ' +
            window.innerWidth + ' ' + window.innerHeight + ' ' +
            documentWidth + ' ' + documentHeight;
      }
    ''') as String;
    final values = raw.split(' ').map(double.parse).toList();
    final metrics = <String, double>{
      'scrollX': values[0],
      'scrollY': values[1],
      'viewportWidth': values[2],
      'viewportHeight': values[3],
      'documentWidth': values[4],
      'documentHeight': values[5],
    };

    double number(String key) => metrics[key]!;
    final viewportWidth = number('viewportWidth');
    final viewportHeight = number('viewportHeight');

    if (options.fullPage) {
      final full = CoreRect(
          x: 0,
          y: 0,
          width: number('documentWidth'),
          height: number('documentHeight'));
      final rect =
          options.clip == null ? full : _intersect(options.clip!, full);
      return (
        rect: rect.enclosingIntRect,
        fitsViewport:
            full.width <= viewportWidth && full.height <= viewportHeight,
      );
    }

    // Without fullPage the capture is the viewport, expressed in document
    // coordinates by adding the current scroll offset.
    final viewport = CoreRect(
        x: number('scrollX'),
        y: number('scrollY'),
        width: viewportWidth,
        height: viewportHeight);
    final clip = options.clip;
    final rect = clip == null
        ? viewport
        : _intersect(
            CoreRect(
                x: clip.x + viewport.x,
                y: clip.y + viewport.y,
                width: clip.width,
                height: clip.height),
            viewport);
    return (rect: rect.enclosingIntRect, fitsViewport: true);
  }

  /// screenshotter.ts reads the page's sizes with
  /// `waitForFunctionValueInUtility`, which starts over in the next document
  /// when a navigation takes the current one away: a screenshot taken while
  /// the page navigates captures whatever document is there.
  Future<dynamic> _evaluateAcrossNavigations(String expression) async {
    for (var attempt = 0;; attempt++) {
      try {
        // A look the engine never answers (the document went away under it)
        // counts as a destroyed context and is retried in the next document.
        return await evaluateInjected(frames.first, expression).timeout(
            const Duration(seconds: 3),
            onTimeout: () => throw const _LookTimedOut());
      } catch (error) {
        if (!(error is _LookTimedOut || isExecutionContextGone(error)) ||
            attempt >= 100) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  }

  static CoreRect _intersect(CoreRect rect, CoreRect bounds) {
    final left = rect.x < bounds.x ? bounds.x : rect.x;
    final top = rect.y < bounds.y ? bounds.y : rect.y;
    final rightLimit = bounds.x + bounds.width;
    final bottomLimit = bounds.y + bounds.height;
    var right = rect.x + rect.width;
    var bottom = rect.y + rect.height;
    if (right > rightLimit) right = rightLimit;
    if (bottom > bottomLimit) bottom = bottomLimit;
    if (right <= left || bottom <= top) {
      throw ArgumentError(
          'Clipped area is either empty or outside the resulting image');
    }
    return CoreRect(x: left, y: top, width: right - left, height: bottom - top);
  }

  /// Captures the page with [options], writing to [path] when given.
  Future<List<int>> screenshotWith(
      CoreScreenshotOptions options, String? path) async {
    options.validate();
    options.log?.call('taking page screenshot');
    await preparePageForScreenshot(options);
    List<int> bytes;
    try {
      final target = await screenshotRectFor(options);
      bytes = await screenshotWithDecorations(
          options,
          () => screenshotRect(target.rect, options,
              fitsViewport: target.fitsViewport));
    } finally {
      await restorePageAfterScreenshot();
    }
    if (path != null) {
      // `mkdirIfNeeded` do upstream: o caminho pode ter pastas novas.
      await File(path).parent.create(recursive: true);
      await File(path).writeAsBytes(bytes);
    }
    return bytes;
  }

  /// Applies `style`, `caret` and `animations` to every frame, then waits for
  /// the fonts. Port of `screenshotter.ts#_preparePageForScreenshot`.
  Future<void> preparePageForScreenshot(CoreScreenshotOptions options) async {
    final sync = shouldToggleStyleSheetToSyncAnimations;
    if (!options.needsPagePreparation && !sync) return;
    await _evaluateInAllFrames('''
      () => window.__pwDart.prepareForScreenshots(
          ${jsonEncode(options.style)},
          ${options.hideCaret},
          ${options.disableAnimations},
          $sync)
    ''');
    // screenshotter.ts: the fonts of the frame that owns the capture,
    // bounded by the call's own timeout (the caller's), not by one of ours.
    // Upstream waits for `document.fonts.ready` with
    // `nonStallingEvaluateInExistingContext`: a document that navigates away
    // ends the wait instead of holding it. Here each look waits for `ready`
    // at most 500ms in the page, and a look the page does not answer (it is
    // navigating) or that fails counts as done. `document.fonts.status`
    // alone is not enough: WebKit reports `loaded` before a font that layout
    // still needs has started to load, while `ready` waits for it.
    options.log?.call('waiting for fonts to load...');
    while (true) {
      final look = await evaluate('''() => {
            const timers = window.__playwright_builtins__ || window;
            return Promise.race([
              document.fonts.ready.then(() => 'ready'),
              new Promise(f => timers.setTimeout(() => f('pending'), 500)),
            ]);
          }''')
          .timeout(const Duration(seconds: 2), onTimeout: () => null)
          .catchError((Object _) => null);
      if (look != 'pending') break;
    }
    options.log?.call('fonts loaded');
  }

  /// Undoes [preparePageForScreenshot]. Never throws: the page may be gone.
  Future<void> restorePageAfterScreenshot() =>
      _evaluateInAllFrames('() => window.__pwDart.cleanupScreenshot()');

  /// Paints the masks and applies `omitBackground` around [capture].
  ///
  /// Port of `screenshotter.ts#_screenshot`: both decorations are undone
  /// whether the capture succeeds or throws.
  Future<List<int>> screenshotWithDecorations(CoreScreenshotOptions options,
      Future<List<int>> Function() capture) async {
    final setBackground = options.shouldSetDefaultBackground;
    if (setBackground) {
      await setDefaultBackgroundColor((r: 0, g: 0, b: 0, a: 0));
    }
    await _applyMask(options);
    try {
      return await capture();
    } finally {
      await _clearMask(options);
      if (setBackground) {
        await setDefaultBackgroundColor(null).catchError((Object _) {});
      }
    }
  }

  Future<void> _applyMask(CoreScreenshotOptions options) async {
    if (options.mask.isEmpty) return;
    // One call per frame, with every selector aimed at that frame, because the
    // boxes are positioned in the coordinates of the frame that owns them.
    final byFrame = <CoreFrame, List<List<Map<String, dynamic>>>>{};
    for (final entry in options.mask) {
      byFrame.putIfAbsent(entry.frame as CoreFrame, () => []).add(entry.parts);
    }
    for (final entry in byFrame.entries) {
      await evaluateInjected(
              entry.key,
              '() => window.__pwDart.maskElements('
              '${jsonEncode(entry.value)}, ${jsonEncode(options.maskColor)})')
          .catchError((Object _) => null);
    }
  }

  Future<void> _clearMask(CoreScreenshotOptions options) async {
    if (options.mask.isEmpty) return;
    for (final frame in {for (final entry in options.mask) entry.frame}) {
      await evaluateInjected(
              frame as CoreFrame, '() => window.__pwDart.unmaskElements()')
          .catchError((Object _) => null);
    }
  }

  /// Runs [expression] in every frame, ignoring the frames that refuse it.
  ///
  /// Upstream evaluates without stalling, so a frame parked in `alert()` does
  /// not hold the capture. This port has no non-stalling primitive, so each
  /// frame gets a deadline instead — the same trade the trace snapshotter
  /// already makes.
  Future<void> _evaluateInAllFrames(String expression) async {
    for (final frame in frames) {
      await evaluateInjected(frame, expression)
          .timeout(const Duration(seconds: 5))
          .catchError((Object _) => null);
    }
  }
}

/// Options for `page.pdf`, which only Chromium can answer.
///
/// Sizes are in inches, matching what `Page.printToPDF` takes; `format` picks
/// one of the named paper sizes instead.
class CorePdfOptions {
  final bool landscape;
  final bool displayHeaderFooter;
  final String headerTemplate;
  final String footerTemplate;
  final bool printBackground;
  final double scale;
  final String? format;
  final double? width;
  final double? height;
  final double marginTop;
  final double marginBottom;
  final double marginLeft;
  final double marginRight;
  final String pageRanges;
  final bool preferCSSPageSize;
  final bool tagged;
  final bool outline;

  const CorePdfOptions({
    this.landscape = false,
    this.displayHeaderFooter = false,
    this.headerTemplate = '',
    this.footerTemplate = '',
    this.printBackground = false,
    this.scale = 1,
    this.format,
    this.width,
    this.height,
    this.marginTop = 0,
    this.marginBottom = 0,
    this.marginLeft = 0,
    this.marginRight = 0,
    this.pageRanges = '',
    this.preferCSSPageSize = false,
    this.tagged = false,
    this.outline = false,
  });

  /// The named paper sizes upstream ships, in inches.
  static const paperFormats = <String, ({double width, double height})>{
    'letter': (width: 8.5, height: 11),
    'legal': (width: 8.5, height: 14),
    'tabloid': (width: 11, height: 17),
    'ledger': (width: 17, height: 11),
    'a0': (width: 33.1, height: 46.8),
    'a1': (width: 23.4, height: 33.1),
    'a2': (width: 16.54, height: 23.4),
    'a3': (width: 11.7, height: 16.54),
    'a4': (width: 8.27, height: 11.7),
    'a5': (width: 5.83, height: 8.27),
    'a6': (width: 4.13, height: 5.83),
  };

  /// The paper size in inches: the named format, the explicit size, or the
  /// letter default.
  ({double width, double height}) get paperSize {
    if (format != null) {
      final known = paperFormats[format!.toLowerCase()];
      if (known == null) {
        throw ArgumentError.value(
            format,
            'format',
            'Unknown paper format. Expected one of: '
                '${paperFormats.keys.join(', ')}');
      }
      return known;
    }
    return (width: width ?? 8.5, height: height ?? 11);
  }
}

/// Makes file paths absolute and native before they reach an engine.
///
/// Firefox builds an nsIFile from each path and rejects a Windows path that
/// contains forward slashes, which is exactly what joining with `/` produces.
/// Chromium and WebKit tolerate it, so normalizing here is what makes the
/// three agree.
List<String> normalizeInputFilePaths(List<String> paths) {
  final normalized = <String>[];
  for (final path in paths) {
    final absolute = p.normalize(File(path).absolute.path);
    // Upstream reads the files on the client first, so a missing one fails
    // with the filesystem's error instead of an input that stays empty.
    if (FileSystemEntity.typeSync(absolute) == FileSystemEntityType.notFound) {
      throw PlaywrightException(
          "ENOENT: no such file or directory, stat '$path'");
    }
    normalized.add(absolute);
  }
  return normalized;
}

/// File chooser emission shared by the engine pages.
///
/// Only Chromium reports whether the input takes several files; asking the
/// element itself gives the same answer on every engine, and also catches
/// `webkitdirectory`, which upstream treats as multiple too.
mixin CorePageFileChooser on EventEmitter {
  void emitFileChooser(CoreJSHandle element) {
    element
        .evaluate('(el) => !!(el.multiple || el.webkitdirectory)')
        .then((multiple) {
      emit('filechooser',
          CoreFileChooser(element: element, isMultiple: multiple == true));
    }).catchError((Object _) {
      emit('filechooser', CoreFileChooser(element: element, isMultiple: false));
    });
  }
}

/// The route handler chain shared by the engine pages.
///
/// Handlers are kept in registration order and run newest first, which is
/// what upstream does; a handler that calls `fallback()` passes the route to
/// the next one, and when the last one declines the request continues
/// untouched.
mixin CorePageRoutes on CorePageOwnership {
  /// Handlers registered on this page, plus the ones the owning context
  /// replayed onto it. `fromContext` keeps the two apart: upstream asks the
  /// page's own dispatcher before the context's, so a context handler only
  /// ever runs after every page handler declined.
  final routeEntries = <({
    Object? pattern,
    void Function(CoreRoute) handler,
    bool fromContext
  })>[];

  /// Whether any handler is installed, which is what decides if interception
  /// has to be enabled on the engine.
  bool get hasRoutes => routeEntries.isNotEmpty;

  /// The context's `baseURL`, against which a relative glob is resolved.
  /// Null while the page has no context yet.
  String? get routeBaseURL => browserContext?.options.baseURL;

  void addRouteEntry(Object? pattern, void Function(CoreRoute) handler,
      {bool fromContext = false}) {
    // Fail at registration, not at the first request: upstream compiles the
    // glob in `page.route` so `page.route('http://*/foo{')` rejects.
    if (pattern is String) globToRegexPattern(pattern);
    routeEntries
        .add((pattern: pattern, handler: handler, fromContext: fromContext));
  }

  void removeRouteEntry(Object? pattern,
      {bool fromContext = false, void Function(CoreRoute)? handler}) {
    routeEntries.removeWhere((entry) =>
        entry.fromContext == fromContext &&
        (handler == null || identical(entry.handler, handler)) &&
        urlMatchesEqual(entry.pattern, pattern));
  }

  /// Whether [pattern] claims [url].
  ///
  /// [pattern] is a glob [String], a [RegExp] or a `bool Function(Uri)`; the
  /// glob dialect is upstream's, ported in `urlMatch.dart`.
  static bool matchesPattern(Object? pattern, String url,
          {String? baseURL, bool webSocketUrl = false}) =>
      urlMatches(baseURL, url, pattern, webSocketUrl: webSocketUrl);

  /// Whether any handler would claim [url]; the engines use it to decide
  /// between running the chain and continuing the request straight away.
  bool hasHandlerFor(String url) => routeEntries.any(
      (entry) => matchesPattern(entry.pattern, url, baseURL: routeBaseURL));

  /// Runs the matching handlers for [route]: the page's own first, newest
  /// first, then the context's, newest first.
  void dispatchRoute(CoreRoute route) {
    final routed = route.request;
    if (isFaviconRequest(routed)) {
      // frames.ts#requestStarted: aborted so that routing never lets the
      // favicon reach the network, and no handler sees it.
      route.abort('aborted').catchError((Object _) {});
      return;
    }
    if (routed is CoreRequestState && this is CorePage) {
      final state = routed as CoreRequestState;
      state.page ??= this as CorePage;
      state.resolveFrame();
    }
    final state =
        routed is CoreRequestState ? routed as CoreRequestState : null;
    // client/page.ts#_onRoute: the order is fixed when the request arrives,
    // but each handler is matched when its turn comes, against the URL the
    // handlers before it may have rewritten with `fallback`, and only if it
    // is still registered (a `times` handler that expired, an `unroute`).
    final ordered = [
      ...routeEntries.where((entry) => !entry.fromContext).toList().reversed,
      ...routeEntries.where((entry) => entry.fromContext).toList().reversed,
    ];

    var index = 0;
    void runNext() {
      while (index < ordered.length) {
        final entry = ordered[index++];
        if (!routeEntries.any((e) => identical(e.handler, entry.handler))) {
          continue;
        }
        final url = state?.overrideUrl ?? routed.url;
        if (!matchesPattern(entry.pattern, url, baseURL: routeBaseURL)) {
          continue;
        }
        route.onFallback = runNext;
        entry.handler(route);
        return;
      }
      route.onFallback = null;
      // Nobody claimed it, so it goes out - with whatever the handlers that
      // fell back rewrote. Fire-and-forget: the page may be closing and the
      // session already gone, which must not surface as an unhandled error.
      final overrideHeaders = state?.overrideHeaders;
      route
          .continue_(
            url: state?.overrideUrl,
            method: state?.overrideMethod,
            headers: overrideHeaders == null
                ? null
                : applyHeadersOverrides(routed.headers, overrideHeaders),
            postData: state?.overridePostData,
          )
          .catchError((Object _) {});
    }

    runNext();
  }
}

/// Normalizes an engine's console message type.
///
/// Upstream does almost no normalization here: CDP's `Runtime.consoleAPICalled`
/// type and CDP's `Log` level are passed through verbatim, and the single
/// rename in the whole codebase is Juggler's `warn` (`ffPage.ts:290`), because
/// Firefox uses it for browser-generated messages while every other engine and
/// the documented `ConsoleMessage.type()` vocabulary say `warning`. WebKit's
/// two derivations (`log` takes the level, `timing` becomes `timeEnd`) are
/// applied by the WebKit driver before calling this.
String normalizeConsoleType(String? raw) {
  if (raw == null || raw.isEmpty) return 'log';
  return raw == 'warn' ? 'warning' : raw;
}

/// Splits `"TypeError: x is not a function"` into name and message.
///
/// Port of `splitErrorMessage` (`utils/stackTrace.ts:134`): the first colon
/// separates them and the message skips the following `": "`. A message with
/// no colon has an empty name.
({String name, String message}) splitErrorMessage(String message) {
  final index = message.indexOf(':');
  if (index == -1) return (name: '', message: message);
  return (
    name: message.substring(0, index),
    message:
        index + 2 <= message.length ? message.substring(index + 2) : message,
  );
}

/// Builds a [CorePageError] from a CDP `Runtime.ExceptionDetails`.
///
/// Port of `exceptionToError` (`chromium/crProtocolHelper.ts:84`): the
/// exception's `description` already carries `Name: message` plus the V8 stack,
/// so the header is everything before the first `    at` line, and the error
/// name can be overridden by the `name` property of the exception preview
/// (which is how a subclass of `Error` reports its own name).
CorePageError pageErrorFromCdpExceptionDetails(Map<String, dynamic> details) {
  final exception = details['exception'] as Map<String, dynamic>?;
  String messageWithStack;
  if (exception != null) {
    messageWithStack =
        // `String(exception.value)`: `throw undefined` reads `undefined`.
        exception['description'] as String? ??
            (exception['type'] == 'undefined'
                ? 'undefined'
                : jsString(exception['value']));
  } else {
    messageWithStack = details['text'] as String? ?? '';
  }

  final lines = messageWithStack.split('\n');
  final firstStackLine = lines.indexWhere((line) => line.startsWith('    at'));
  final header = firstStackLine == -1
      ? messageWithStack
      : lines.sublist(0, firstStackLine).join('\n');
  final stack = firstStackLine == -1 ? '' : messageWithStack;

  final split = splitErrorMessage(header);
  var name = split.name;
  final preview = exception?['preview'] as Map<String, dynamic>?;
  final properties = preview?['properties'] as List?;
  if (properties != null) {
    for (final property in properties) {
      if (property is Map && property['name'] == 'name') {
        name = property['value'] as String? ?? 'Error';
        break;
      }
    }
  }
  return CorePageError(name: name, message: split.message, stack: stack);
}

/// Re-emits the engine network manager's events on the page, where the
/// public API streams (onRequest/onResponse/...) listen.
void forwardNetworkEvents(EventEmitter networkManager, EventEmitter page) {
  for (final event in const [
    'request',
    'response',
    'requestFinished',
    'requestFailed'
  ]) {
    networkManager.on(event, (dynamic payload) {
      // The request learns its page here, which is what lets it find its
      // frame (resolved now, while the frame is surely still attached) and,
      // through the page, its context.
      final request = payload is CoreResponse ? payload.request : payload;
      // frames.ts: favicon requests never reach the page's listeners.
      if (request is CoreRequest && isFaviconRequest(request)) return;
      if (request is CoreRequestState && page is CorePage) {
        request.page ??= page;
        request.resolveFrame();
      }
      page.emit(event, payload);
      // frames.ts#requestStarted emits on the context whether or not the
      // page was reported: a popup's first request reaches the context's
      // listeners before its `page` event. Once registered, the context
      // hears the page's own events (see registerPage).
      if (page is CorePage && !BrowserContextStorage.isRegisteredPage(page)) {
        page.browserContext?.emit(event, payload);
      }
    });
  }
}

/// What the input helpers of [CorePageInputHelpers] return when the element
/// was detached before the input reached it.
const String kHitTargetNotConnected = 'error:notconnected';

/// Per-frame evaluation, shared by the engine pages.
///
/// Each engine only has to map a frame to its execution context; everything
/// built on top of evaluation (content, waiters, the selector engine) is
/// implemented once here.
mixin CorePageFrameEvaluation {
  CoreFrame get mainFrame;

  Future<CoreExecutionContext> executionContextFor(CoreFrame frame,
      {Duration? timeout, CoreWorld world = CoreWorld.main});

  /// Contexts that already have `window.__pwDart` installed. Context ids are
  /// unique per page, so a navigation (which creates a new context) naturally
  /// misses the cache.
  final Set<Object> _injectedContexts = <Object>{};

  Future<dynamic> evaluateInFrame(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main}) async {
    final context = await executionContextFor(frame, world: world);
    return context.rawEvaluate(wrapEvaluationExpression(expression));
  }

  Future<CoreJSHandle> evaluateHandleInFrame(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main}) async {
    final context = await executionContextFor(frame, world: world);
    return context.rawEvaluateHandle(wrapEvaluationExpression(expression));
  }

  Future<CoreExecutionContext> _injectedContext(CoreFrame frame,
      {CoreWorld world = CoreWorld.main}) async {
    final context = await executionContextFor(frame, world: world);
    if (_injectedContexts.add(context.contextId)) {
      try {
        await context.rawEvaluate(kInjectedScriptSource);
      } catch (error) {
        _injectedContexts.remove(context.contextId);
        rethrow;
      }
    }
    return context;
  }

  Future<dynamic> evaluateInjected(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main}) async {
    final context = await _injectedContext(frame, world: world);
    return context.rawEvaluate(wrapEvaluationExpression(expression));
  }

  Future<CoreJSHandle> evaluateHandleInjected(
      CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main}) async {
    final context = await _injectedContext(frame, world: world);
    return context.rawEvaluateHandle(wrapEvaluationExpression(expression));
  }

  /// Forgets the injected-script cache for a destroyed context.
  void forgetExecutionContext(Object contextId) {
    _injectedContexts.remove(contextId);
  }

  /// Forgets every context: a WebKit cross-process navigation moves the page
  /// to a process whose context ids start over.
  void forgetAllExecutionContexts() {
    _injectedContexts.clear();
  }
}

/// The accessibility tree and the aria snapshot, shared by the engine pages.
///
/// There is nothing engine-specific left here on purpose. Upstream Playwright
/// used to have three implementations of this — `crAccessibility.ts` over CDP's
/// `Accessibility.getFullAXTree`, `ffAccessibility.ts` over Juggler and
/// `wkAccessibility.ts` over the WebKit inspector protocol — and removed all
/// three: as of 1.62 the only accessibility tree it builds is the one its
/// injected script computes from the DOM, in the page, identically everywhere.
/// This port follows that, which is why Firefox and WebKit answer at all and
/// why the three answers agree.
mixin CorePageAccessibility on CorePageFrameEvaluation {
  Future<String> title();

  /// The accessibility tree of [frame] (the main frame by default).
  ///
  /// With [interestingOnly] — the default, and upstream's `default` snapshot
  /// mode — an element whose computed ARIA role is `generic` contributes no
  /// node of its own and its children are hoisted to the nearest node that has
  /// a role, so `<div><span><button>` is one `button`, not three nodes. Pass
  /// `false` to keep those wrappers: that sets upstream's internal
  /// `includeGenericRole`, the switch its `ai` mode uses, on an otherwise
  /// unchanged tree.
  ///
  /// The snapshot does not descend into iframes; each frame has its own tree.
  Future<AccessibilitySnapshot> accessibilitySnapshot({
    bool interestingOnly = true,
    CoreFrame? frame,
  }) async {
    final options = jsonEncode({'includeGenericRole': !interestingOnly});
    final raw = await evaluateInjected(
        frame ?? mainFrame, '() => window.__pwDart.ariaTree(null, $options)');
    return AccessibilitySnapshot(
      title: await title(),
      root: AccessibilityNode.fromInjectedJson(raw, AccessibilityRefCounter()),
    );
  }

  /// The same tree rendered as upstream's aria snapshot YAML.
  ///
  /// This is the text `toMatchAriaSnapshot` compares against upstream. Pass
  /// [selectorJs] to snapshot one element instead of the whole frame: it is a
  /// JS expression evaluated in the frame that must return an element.
  Future<String> ariaSnapshot({CoreFrame? frame, String? selectorJs}) async {
    final root = selectorJs ?? 'null';
    final result = await evaluateInjected(
        frame ?? mainFrame, '() => window.__pwDart.ariaSnapshot($root, {})');
    return result as String? ?? '';
  }
}

/// Content and script-polling helpers shared by the engine pages.
///
/// Both are built purely on [evaluate], so every engine gets them for free.
mixin CorePageContentHelpers {
  Future<dynamic> evaluate(String expression);

  /// Polls [expression] until it evaluates to a truthy value and returns it.
  Future<dynamic> waitForFunction(String expression,
      {Duration? timeout, Duration? polling}) async {
    return pollForTruthy(evaluate, expression,
        timeout: timeout, polling: polling);
  }
}

/// frames.ts#content: the doctype, when there is one, and the root element.
const String kContentExpression = '''(() => {
  let retVal = '';
  if (document.doctype)
    retVal = new XMLSerializer().serializeToString(document.doctype);
  if (document.documentElement)
    retVal += document.documentElement.outerHTML;
  return retVal;
})()''';

/// Whether [error] is the engine telling us the document the evaluation ran
/// in went away (a navigation, a reload): upstream re-runs the poll in the
/// new document instead of failing.
bool isExecutionContextGone(Object error) {
  final message = '$error';
  return message.contains('Execution context was destroyed') ||
      message.contains('Cannot find context with specified id') ||
      message.contains('Failed to find execution context') ||
      message.contains('Inspected target navigated or closed') ||
      message.contains('Cannot find default execution context') ||
      message.contains('Execution context is not available') ||
      message.contains('context was destroyed') ||
      // Juggler, for an evaluation still awaiting when the document went
      // away (upstream maps every protocol error of an evaluation to a
      // destroyed context, ffExecutionContext.ts#rewriteError).
      message.contains('evaluation terminated') ||
      // WebKit, for an object that belonged to the document that went away.
      message.contains('Missing injected script for given objectId');
}

/// Polls [expression] through [evaluate] until it yields a truthy value.
///
/// As upstream's `waitForFunction`: a [timeout] of zero waits forever, a
/// non-positive [polling] interval is refused, an exception thrown by the
/// predicate fails the wait at once, and a navigation that destroys the
/// document only restarts the poll in the new one.
Future<dynamic> pollForTruthy(
    Future<dynamic> Function(String) evaluate, String expression,
    {Duration? timeout, Duration? polling}) async {
  final effectiveTimeout = timeout ?? const Duration(seconds: 30);
  final interval = polling ?? const Duration(milliseconds: 100);
  if (polling != null && interval <= Duration.zero) {
    throw ArgumentError('Cannot poll with non-positive interval: '
        '${interval.inMilliseconds}');
  }
  final deadline = effectiveTimeout == Duration.zero
      ? null
      : DateTime.now().add(effectiveTimeout);
  while (true) {
    dynamic value;
    try {
      value = await evaluate(expression);
    } catch (error) {
      if (!isExecutionContextGone(error)) rethrow;
      value = null;
    }
    final isTruthy =
        value != null && value != false && value != 0 && value != '';
    if (isTruthy) return value;
    if (deadline != null && DateTime.now().isAfter(deadline)) {
      throw PlaywrightTimeoutException(
          'Timeout ${effectiveTimeout.inMilliseconds}ms exceeded while '
          'waiting for function',
          timeout: effectiveTimeout);
    }
    await Future.delayed(interval);
  }
}

/// Shared helpers for protocol-based input.
///
/// Geometry and focus are resolved with injected JS (as upstream Playwright
/// does); the actual mouse/keyboard events are dispatched by each engine
/// through its native protocol so pages receive trusted events.
mixin CorePageInputHelpers {
  Future<dynamic> evaluate(String expression);

  /// Target resolution goes through the injected evaluate: a locator's
  /// resolver expression calls into `window.__pwDart`, which must be present
  /// in the frame's context.
  Future<dynamic> evaluateInjected(CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main});

  /// Like [evaluateInjected], returning a handle.
  Future<CoreJSHandle> evaluateHandleInjected(
      CoreFrame frame, String expression,
      {CoreWorld world = CoreWorld.main});

  /// The frame an `iframe` handle owns.
  Future<CoreFrame?> contentFrame(CoreJSHandle handle);

  /// See [CorePage.getContentQuads].
  Future<List<CoreQuad>?> getContentQuads(CoreJSHandle handle);

  /// See [CorePage.scrollIntoViewIfNeeded].
  Future<void> scrollIntoViewIfNeeded(CoreJSHandle handle);

  /// See [CorePage.scrollRectIntoViewIfNeeded].
  Future<String> scrollRectIntoViewIfNeeded(CoreJSHandle handle);

  /// See [CorePage.getBoundingBox]. Firefox and WebKit answer it from the
  /// content quads, as upstream; Chromium overrides it with the box model.
  Future<CoreRect?> getBoundingBox(CoreJSHandle handle) async {
    final quads = await getContentQuads(handle);
    return quads == null ? null : quadsBoundingRect(quads);
  }

  CoreFrame get mainFrame;

  /// The page keyboard; classes using this mixin must provide it.
  Keyboard get keyboard;

  /// The page mouse; classes using this mixin must provide it.
  Mouse get mouse;

  /// The page touchscreen; classes using this mixin must provide it.
  Touchscreen get touchscreen;

  /// Completes when the next dialog of this page opens; see
  /// [CorePageDialogs.nextDialogOpened].
  Future<void> nextDialogOpened({Future<void>? cancel});

  static int _hitTargetSeq = 0;

  /// Runs [input] with upstream's hit target interceptor installed on the
  /// element [resolverJs] resolves to (`dom.ts#_performPointerAction`).
  ///
  /// [hitTarget] is the kind of input (`mouse`, `hover`, `tap`), or null to
  /// skip the check (a forced action). Returns null when the input reached
  /// the element, [kHitTargetNotConnected] when the element was gone before
  /// the input, or the description of the element that got it instead, in
  /// which case the page saw none of it and the caller retries.
  Future<String?> _withHitTargetInterceptor(CoreFrame frame, String resolverJs,
      String? hitTarget, Future<void> Function() input) async {
    if (hitTarget == null) {
      await input();
      return null;
    }
    final token = jsonEncode('hit${++_hitTargetSeq}');
    final setup = await evaluateInjected(
        frame,
        '() => { let node; try { node = $resolverJs; } catch (e) {} '
        'return window.__pwDart.setupHitTargetInterceptor($token, node, '
        '${jsonEncode(hitTarget)}); }');
    if (setup == kHitTargetNotConnected) return kHitTargetNotConnected;
    try {
      await input();
    } catch (_) {
      // Do not wait: the page may be stuck, and the error is what matters.
      evaluateInjected(
              frame, '() => window.__pwDart.stopHitTargetInterceptor($token)')
          .ignore();
      rethrow;
    }
    // frames.ts#raceAgainstEvaluationStallingEvents: the input may have
    // opened a dialog, which blocks every evaluation until it is closed, or
    // started a navigation, whose new document is where an evaluation sent
    // now would answer. Neither is a miss: the page got the input.
    final stop = evaluateInjected(
        frame, '() => window.__pwDart.stopHitTargetInterceptor($token)');
    final settled = Completer<void>();
    // A page busy past this is not worth holding the action for.
    final giveUp = Completer<Object?>();
    final timer = Timer(const Duration(seconds: 5), () => giveUp.complete());
    try {
      final result = await Future.any<Object?>([
        stop,
        frame.navigationPending(cancel: settled.future).then((_) => 'done'),
        nextDialogOpened(cancel: settled.future).then((_) => 'done'),
        giveUp.future,
      ]).catchError((Object _) => 'done');
      return result is String && result != 'done' ? result : null;
    } finally {
      timer.cancel();
      settled.complete();
      stop.ignore();
    }
  }

  /// Taps the element [resolverJs] resolves to inside [frame]. See
  /// [clickTarget] for [hitTarget] and the result.
  Future<String?> tapTarget(CoreFrame frame, String resolverJs,
      {({double x, double y})? position, bool hitTarget = false}) {
    return mouse.exclusive(() async {
      final point =
          await clickPointForTarget(frame, resolverJs, position: position);
      return _withHitTargetInterceptor(frame, resolverJs,
          hitTarget ? 'tap' : null, () => touchscreen.tap(point.x, point.y));
    });
  }

  /// Clicks the element [resolverJs] resolves to inside [frame].
  ///
  /// With [hitTarget], the click is checked as it happens: the result is
  /// null when it reached the element, [kHitTargetNotConnected] when the
  /// element was gone, or the description of what intercepted it (and the
  /// page did not get the click).
  Future<String?> clickTarget(CoreFrame frame, String resolverJs,
      {String button = 'left',
      int clickCount = 1,
      Duration? delay,
      ({double x, double y})? position,
      int? steps,
      bool hitTarget = false}) {
    return mouse.exclusive(() async {
      final point =
          await clickPointForTarget(frame, resolverJs, position: position);
      return _withHitTargetInterceptor(
          frame,
          resolverJs,
          hitTarget ? 'mouse' : null,
          () => mouse.click(point.x, point.y,
              button: button,
              clickCount: clickCount,
              delay: delay,
              steps: steps));
    });
  }

  /// Double-clicks the element [resolverJs] resolves to inside [frame]. See
  /// [clickTarget] for [hitTarget] and the result.
  Future<String?> dblclickTarget(CoreFrame frame, String resolverJs,
          {String button = 'left',
          Duration? delay,
          ({double x, double y})? position,
          int? steps,
          bool hitTarget = false}) =>
      clickTarget(frame, resolverJs,
          button: button,
          clickCount: 2,
          delay: delay,
          position: position,
          steps: steps,
          hitTarget: hitTarget);

  /// Hovers the element [resolverJs] resolves to inside [frame]. See
  /// [clickTarget] for [hitTarget] and the result.
  Future<String?> hoverTarget(CoreFrame frame, String resolverJs,
      {({double x, double y})? position, bool hitTarget = false}) {
    return mouse.exclusive(() async {
      final point =
          await clickPointForTarget(frame, resolverJs, position: position);
      return _withHitTargetInterceptor(frame, resolverJs,
          hitTarget ? 'hover' : null, () => mouse.move(point.x, point.y));
    });
  }

  /// Clicks [selector] in the main frame.
  Future<void> click(String selector,
          {String button = 'left',
          int clickCount = 1,
          Duration? delay,
          ({double x, double y})? position}) =>
      clickTarget(mainFrame, resolverForSelector(selector),
          button: button,
          clickCount: clickCount,
          delay: delay,
          position: position);

  /// Double-clicks [selector] in the main frame.
  Future<void> dblclick(String selector,
          {String button = 'left',
          Duration? delay,
          ({double x, double y})? position}) =>
      click(selector,
          button: button, clickCount: 2, delay: delay, position: position);

  /// Hovers [selector] in the main frame.
  Future<void> hover(String selector, {({double x, double y})? position}) =>
      hoverTarget(mainFrame, resolverForSelector(selector), position: position);

  /// A JS expression resolving [selector] in the main document, for the
  /// page-level `click`/`fill`/`press` API.
  static String resolverForSelector(String selector) {
    final sel = jsonEncode(selector);
    return 'document.querySelector($sel)';
  }

  /// Focuses [selector] then presses [key] (or a chord like 'Control+A').
  Future<void> press(String selector, String key) =>
      pressTarget(mainFrame, resolverForSelector(selector), key);

  /// Focuses [selector] then types [text] character by character.
  Future<void> type(String selector, String text) =>
      typeTarget(mainFrame, resolverForSelector(selector), text);

  Future<void> pressTarget(
      CoreFrame frame, String resolverJs, String key) async {
    await _focusResettingSelection(frame, resolverJs);
    await keyboard.press(key);
  }

  /// injectedScript.ts#focusNode with `resetSelectionIfNotFocused`: an
  /// input that did not have the focus gets the caret at the start, so the
  /// keys go in front of the value instead of replacing an old selection.
  Future<void> _focusResettingSelection(CoreFrame frame, String resolverJs) =>
      _focusWithRetry(frame, resolverJs, '''
        if (!__pwWasFocused && el.nodeName.toLowerCase() === 'input') {
          try { el.setSelectionRange(0, 0); } catch (e) {}
        }
      ''', beforeFocusJs: '''
        const __pwWasFocused = el.ownerDocument.activeElement === el &&
            el.ownerDocument.hasFocus();
      ''');

  Future<void> typeTarget(
      CoreFrame frame, String resolverJs, String text) async {
    await _focusResettingSelection(frame, resolverJs);
    await keyboard.type(text);
  }

  /// Scrolls [selector] into view and returns the viewport coordinates to
  /// click: the element center, or [position] relative to its top-left.
  Future<({double x, double y})> clickPointFor(String selector,
          {({double x, double y})? position}) =>
      clickPointForTarget(mainFrame, resolverForSelector(selector),
          position: position);

  /// Like [clickPointFor], for an element inside [frame].
  ///
  /// The returned point is in the top-level viewport's coordinates. In the
  /// main frame it is the in-page point. Inside an iframe it comes from the
  /// engine's content quads, as upstream's `_clickablePoint`/`_offsetPoint`
  /// do for every element: the engine has already applied each owning
  /// iframe's position and CSS transform, and reaches owners in another
  /// origin that the child document cannot see.
  Future<({double x, double y})> clickPointForTarget(
      CoreFrame frame, String resolverJs,
      {({double x, double y})? position}) async {
    final offset =
        position == null ? 'null' : '{ x: ${position.x}, y: ${position.y} }';
    // Scrolls the element into view and runs the in-frame checks (visible,
    // inside the frame's viewport), failing with their messages.
    final check = '''
        const el = $resolverJs;
        if (!el || !el.isConnected) throw new Error('Element is not attached to the DOM');
        const point = window.__pwDart.clickablePoint(el, $offset);
        if (point.error) throw new Error(point.error);
    ''';
    if (frame.parentFrame == null) {
      final result =
          await evaluateInjected(frame, '() => { $check return point; }');
      final map = result as Map;
      return (x: (map['x'] as num).toDouble(), y: (map['y'] as num).toDouble());
    }
    final handle =
        await evaluateHandleInjected(frame, '() => { $check return el; }');
    try {
      // An owner iframe in another origin is not scrolled by the in-page
      // scrollIntoView; the protocol scroll reaches it.
      await scrollIntoViewIfNeeded(handle);
      final quads = await getContentQuads(handle);
      if (position != null) {
        // Relative to the padding box, to line up with offsetX/offsetY.
        final box = quads == null ? null : quadsBoundingRect(quads);
        if (box == null) {
          throw PlaywrightException('Element is not visible');
        }
        final border = await handle.evaluate('''(el) => {
          if (el.nodeType !== 1) return { left: 0, top: 0 };
          const style = el.ownerDocument.defaultView.getComputedStyle(el);
          return {
            left: parseFloat(style.borderLeftWidth) || 0,
            top: parseFloat(style.borderTopWidth) || 0,
          };
        }''') as Map;
        return (
          x: box.x + (border['left'] as num).toDouble() + position.x,
          y: box.y + (border['top'] as num).toDouble() + position.y,
        );
      }
      final metrics = await evaluateInjected(
              mainFrame, '() => ({ width: innerWidth, height: innerHeight })')
          as Map;
      try {
        return clickablePointFromQuads(quads ?? const [],
            viewportWidth: (metrics['width'] as num).toDouble(),
            viewportHeight: (metrics['height'] as num).toDouble(),
            integerPoint: integerMouseCoordinates);
      } on StateError catch (error) {
        throw PlaywrightException(error.message);
      }
    } finally {
      await handle.dispose().catchError((_) {});
    }
  }

  /// Whether the engine floors mouse coordinates (Firefox does), so a click
  /// point should be an integer one inside the element.
  bool get integerMouseCoordinates => false;

  /// The rectangle of the element [resolverJs] resolves to inside [frame],
  /// in the *top document's* coordinates.
  ///
  /// Same walk as [clickPointForTarget]: the element's own box is shifted by
  /// each owning iframe's border box up the chain, and then by the top
  /// document's scroll offset, because that is the coordinate system every
  /// engine's screenshot command speaks.
  Future<CoreRect> documentRectForTarget(
      CoreFrame frame, String resolverJs) async {
    final result = await evaluateInjected(frame, '''
      () => {
        const el = $resolverJs;
        if (!el) throw new Error('Element not found');
        el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
        const rect = el.getBoundingClientRect();
        let x = rect.x, y = rect.y;
        let win = el.ownerDocument.defaultView;
        while (win && win !== win.parent) {
          let owner = null;
          try { owner = win.frameElement; } catch (e) { break; }
          if (!owner) break;
          const ownerRect = owner.getBoundingClientRect();
          const style = owner.ownerDocument.defaultView.getComputedStyle(owner);
          x += ownerRect.x + (parseFloat(style.borderLeftWidth) || 0) + (parseFloat(style.paddingLeft) || 0);
          y += ownerRect.y + (parseFloat(style.borderTopWidth) || 0) + (parseFloat(style.paddingTop) || 0);
          win = win.parent;
        }
        const top = win || window;
        return {
          x: x + top.scrollX,
          y: y + top.scrollY,
          width: rect.width,
          height: rect.height,
        };
      }
    ''');
    final map = result as Map;
    final rect = CoreRect(
      x: (map['x'] as num).toDouble(),
      y: (map['y'] as num).toDouble(),
      width: (map['width'] as num).toDouble(),
      height: (map['height'] as num).toDouble(),
    );
    if (rect.width <= 0 || rect.height <= 0) {
      throw PlaywrightException(
          'Element is not visible: it has zero width or height');
    }
    return rect.enclosingIntRect;
  }

  /// Focuses [selector] and selects its current contents, so that inserted
  /// text replaces the existing value (fill semantics).
  Future<void> focusAndSelect(String selector) =>
      focusAndSelectTarget(mainFrame, resolverForSelector(selector));

  Future<void> focusAndSelectTarget(CoreFrame frame, String resolverJs) {
    return _focusWithRetry(frame, resolverJs, '''
        if (typeof el.select === 'function') {
          el.select();
        } else if (el.isContentEditable) {
          const range = document.createRange();
          range.selectNodeContents(el);
          const selection = window.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
        }
    ''');
  }

  /// Focuses [selector] without altering its selection.
  Future<void> focus(String selector) =>
      focusTarget(mainFrame, resolverForSelector(selector));

  Future<void> focusTarget(CoreFrame frame, String resolverJs) =>
      _focusWithRetry(frame, resolverJs, '');

  /// el.focus() can silently fail while a headless window is still being
  /// activated (seen on WebKit macOS, where a later keystroke then lands on
  /// the page and e.g. Backspace navigates back). Verify activeElement and
  /// retry briefly before giving up.
  Future<void> _focusWithRetry(
      CoreFrame frame, String resolverJs, String afterFocusJs,
      {String beforeFocusJs = ''}) async {
    for (var attempt = 0; attempt < 10; attempt++) {
      final focused = await evaluateInjected(frame, '''
        () => {
          const el = $resolverJs;
          if (!el) throw new Error('Element not found');
          $beforeFocusJs
          el.focus();
          $afterFocusJs
          if (el.ownerDocument.activeElement === el) return true;
          // An element that cannot take focus never will: as upstream's
          // focusNode, the focus stays where it was and there is no retry.
          const focusable = el.tabIndex >= 0 || el.hasAttribute('tabindex') ||
              el.isContentEditable;
          return !focusable;
        }
      ''');
      if (focused == true) return;
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }
}

/// The outcome upstream's `scrollRectIntoViewIfNeeded` gives a protocol
/// error: the two messages every engine uses for a node it cannot scroll to.
String scrollOutcomeOf(Object error) {
  final message = '$error';
  if (message.contains('Node does not have a layout object')) {
    return 'error:notvisible';
  }
  if (message.contains('Node is detached from document')) {
    return 'error:notconnected';
  }
  throw error;
}

/// An evaluation of [CorePageScreenshot] that got no answer in time.
class _LookTimedOut implements Exception {
  const _LookTimedOut();
}
