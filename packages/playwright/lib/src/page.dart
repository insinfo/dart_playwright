import 'dart:async';

import 'package:playwright_core/src/server/core_events.dart' as core_events;
import 'package:playwright_core/src/server/core_page.dart' hide Dialog;
import 'package:playwright_core/src/server/dialog.dart' as core;
import 'package:playwright_core/src/server/core_route.dart' show CoreRoute;
// WaitForSelectorState is also declared by locator.dart, which is the one the
// public API uses.
import 'package:playwright_protocol/playwright_protocol.dart'
    hide WaitForSelectorState;
import 'binding_source.dart';
import 'call_log.dart';
import 'clock.dart';
import 'coverage.dart';
import 'browser_context.dart';
import 'console_message.dart';
import 'download.dart';
import 'file_chooser.dart';
import 'page_error.dart';
import 'waiter.dart';
import 'locator.dart';
import 'frame.dart';
import 'frame_locator.dart';
import 'js_handle.dart';
import 'element_handle.dart';
import 'route.dart';
import 'dialog.dart';
import 'video.dart';
import 'network.dart';
import 'web_socket.dart';
import 'web_socket_route.dart';
import 'worker.dart';
import 'package:playwright_isomorphic/playwright_isomorphic.dart'
    show
        constructURLBasedOnBaseURL,
        renderAriaSnapshotAsYaml,
        urlMatches,
        urlMatchesEqual;
import 'input.dart';
import 'instrumented.dart';
import 'mime_types.dart';
import 'navigation.dart';
import 'timeout_settings.dart';
import 'web_storage.dart';
import 'api_request.dart';
import 'har.dart';
import 'har_router.dart';
import 'screenshot_queue.dart';
import 'package:playwright_core/src/accessibility.dart';
import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show evaluateSerialized;

export 'package:playwright_core/src/server/core_page.dart' show WaitUntilState;

/// A single tab or page in a browser.
abstract class Page {
  /// Navigate to a URL.
  ///
  /// Returns the main resource's response; with redirects, the last one.
  /// Returns null when the navigation loads nothing from the network:
  /// `about:blank`, a `data:` URL, or a change of the URL fragment.
  ///
  /// Fails when the navigation fails: the server cannot be reached, the
  /// response is a 204, another navigation replaces it, the page crashes or
  /// closes, or [timeout] runs out. An HTTP error status (404, 500) is not
  /// a failure; check [Response.status].
  ///
  /// [referer] becomes the `Referer` header of the navigation request; it
  /// may not contradict a `referer` set with [setExtraHTTPHeaders]. A
  /// relative [url] is resolved against the context's `baseURL`.
  Future<Response?> goto(String url,
      {WaitUntilState? waitUntil, Duration? timeout, String? referer});

  /// Wait for the page to reach a specific load state.
  Future<void> waitForLoadState(
      {WaitUntilState state = WaitUntilState.load, Duration? timeout});

  /// Wait for the page to navigate, and for the navigation to reach
  /// [waitUntil].
  ///
  /// Returns the main resource's response, or null for a navigation that
  /// loads nothing from the network, such as `history.pushState`. Fails when
  /// the navigation fails, or the page crashes or closes first.
  ///
  /// With [url] (a glob [String], a [RegExp] or a `bool Function(Uri)`),
  /// only a navigation to a matching URL ends the wait.
  Future<Response?> waitForNavigation(
      {Object? url, WaitUntilState? waitUntil, Duration? timeout});

  /// Wait until the main frame URL matches [url], and the page reaches
  /// [waitUntil] (`load` by default).
  ///
  /// [url] is a glob [String], a [RegExp] or a `bool Function(Uri)`. See
  /// [route] for the glob dialect.
  Future<void> waitForURL(Object url,
      {WaitUntilState? waitUntil, Duration? timeout});

  /// Reload the page and wait for the navigation to reach [waitUntil].
  ///
  /// Returns the main resource's response, as [goto] does.
  Future<Response?> reload({WaitUntilState? waitUntil, Duration? timeout});

  /// Navigate back in history.
  ///
  /// Returns the main resource's response. Returns null when there is no
  /// previous entry, or when going back stays in the same document.
  Future<Response?> goBack({WaitUntilState? waitUntil, Duration? timeout});

  /// Navigate forward in history; see [goBack].
  Future<Response?> goForward({WaitUntilState? waitUntil, Duration? timeout});

  /// Replace the document content and wait for it to reach [waitUntil].
  Future<void> setContent(String html,
      {WaitUntilState? waitUntil, Duration? timeout});

  /// Wait until [expression] is truthy in the main frame and return a handle
  /// to that value. See [Frame.waitForFunction].
  Future<JSHandle> waitForFunction(String expression,
      {Object? arg, Duration? timeout, Duration? polling});

  /// Wait for [timeout] to elapse.
  ///
  /// Never wait on a fixed delay in a test: it is flaky when the machine is
  /// slow and wasteful when it is fast. Use [waitForSelector],
  /// [waitForFunction] or [waitForLoadState] instead. This exists because
  /// upstream has it, and it is honest for debugging and for scripting a page
  /// whose readiness has no observable signal.
  Future<void> waitForTimeout(Duration timeout);

  /// Get the page title.
  Future<String> title();

  /// Take a screenshot of the page.
  ///
  /// [type] is `png`, `jpeg` or `webp`; [quality] (0-100) only applies to the
  /// lossy ones. [fullPage] captures the whole scrollable document. [clip] is
  /// a rectangle in CSS pixels, relative to the viewport (or to the document
  /// when [fullPage] is set). [scale] is `device` (the default, honouring the
  /// device pixel ratio) or `css`.
  ///
  /// [mask] paints a [maskColor] box over everything its locators resolve to,
  /// which is how a clock or an avatar is kept out of a reference image.
  ///
  /// [animations] is `allow` or `disabled`; `disabled` finishes every finite
  /// CSS animation and transition and cancels the infinite ones. [caret] is
  /// `hide` (the default) or `initial`. [style] is CSS injected into every
  /// frame for the duration of the capture.
  ///
  /// [omitBackground] paints over a transparent background instead of white.
  /// It needs an alpha channel, so it is ignored for `jpeg`, and **Firefox
  /// throws**: the Juggler protocol has no background override, and upstream
  /// Playwright has the same limit.
  ///
  /// [timeout] bounds the whole capture, the wait for the page's fonts
  /// included; null is the page's default timeout and zero is none.
  Future<List<int>> screenshot({
    String? path,
    String? type,
    int? quality,
    bool fullPage = false,
    ({double x, double y, double width, double height})? clip,
    String scale = 'device',
    List<Locator> mask,
    String maskColor,
    String animations,
    String caret,
    String? style,
    bool omitBackground,
    Duration? timeout,
  });

  /// Render the page to PDF.
  ///
  /// **Chromium only.** Neither the Juggler nor the WebKit protocol has a
  /// print-to-PDF command, and upstream Playwright has the same limit; the
  /// other two engines throw [UnsupportedError].
  ///
  /// Sizes are in inches. [format] names a paper size (`letter`, `legal`,
  /// `tabloid`, `ledger`, `a0`..`a6`) and wins over [width]/[height].
  Future<List<int>> pdf({
    String? path,
    bool landscape = false,
    bool displayHeaderFooter = false,
    String headerTemplate = '',
    String footerTemplate = '',
    bool printBackground = false,
    double scale = 1,
    String? format,
    double? width,
    double? height,
    double marginTop = 0,
    double marginBottom = 0,
    double marginLeft = 0,
    double marginRight = 0,
    String pageRanges = '',
    bool preferCSSPageSize = false,
    bool tagged = false,
    bool outline = false,
  });

  /// The accessibility tree of the page's main frame.
  ///
  /// The tree is computed in the page, from the DOM, by the injected script —
  /// the same code on all three engines, which is how Chromium, Firefox and
  /// WebKit come back with the same answer. Upstream Playwright works the same
  /// way: it removed the old `page.accessibility.snapshot()`, which read each
  /// browser's own accessibility tree through its own protocol, precisely
  /// because the three browsers disagreed about the same page.
  ///
  /// So the roles are ARIA roles per the WAI-ARIA and HTML-AAM specs, not the
  /// platform roles a screen reader consumes, and what a browser's internal
  /// accessibility tree holds is **not** available here — on any engine. See
  /// [AccessibilityNode] for what each field does and does not mean.
  ///
  /// With [interestingOnly] (the default) an element whose computed role is
  /// `generic` produces no node and its children are hoisted to the nearest
  /// node that has a role. Pass `false` to keep those wrappers.
  ///
  /// The snapshot stops at iframe boundaries: an `<iframe>` is one `iframe`
  /// node with no children.
  Future<AccessibilitySnapshot> accessibilitySnapshot(
      {bool interestingOnly = true});

  /// The page's accessibility tree rendered as upstream's aria snapshot YAML.
  ///
  /// This is the format upstream's `toMatchAriaSnapshot` assertion compares
  /// against, built from the tree of [accessibilitySnapshot]:
  ///
  /// ```yaml
  /// - heading "Relatorio" [level=1]
  /// - navigation "Menu":
  ///   - link "Um":
  ///     - /url: /um
  /// - checkbox "Aceito" [checked]
  /// ```
  ///
  /// [mode] picks upstream's `ai` snapshot instead, the one an agent reads:
  /// `[ref=e1]` handles that `aria-ref=e1` locates, the `[active]` and
  /// `[cursor=pointer]` markers, and the iframes' content stitched in. See
  /// [AriaSnapshotMode].
  ///
  /// Like upstream, the snapshot starts at the frame's `body` (or `frameset`)
  /// and waits for one up to [timeout]. [depth] and [boxes] are those of
  /// [Locator.ariaSnapshot].
  Future<String> ariaSnapshot(
      {Duration? timeout,
      int? depth,
      bool boxes = false,
      AriaSnapshotMode mode = AriaSnapshotMode.defaultMode});

  /// The same snapshot as [ariaSnapshot], as upstream's `AriaSnapshotJSON`;
  /// see [Locator.ariaSnapshotJSON].
  Future<List<Object>> ariaSnapshotJSON(
      {Duration? timeout,
      int? depth,
      bool boxes = false,
      AriaSnapshotMode mode = AriaSnapshotMode.defaultMode});

  /// Resize the page viewport.
  ///
  /// Overrides the viewport the context was created with, for this page only.
  Future<void> setViewportSize(int width, int height);

  /// Set the files of the `<input type=file>` matched by [selector]; see
  /// [Locator.setInputFiles] for what [files] may be.
  Future<void> setInputFiles(String selector, Object files,
      {Duration? timeout, bool strict = false});

  /// Turn file chooser interception on or off.
  ///
  /// Reading [onFileChooser] or calling [waitForFileChooser] turns it on for
  /// you; this is here for turning it back off.
  Future<void> setInterceptFileChooser(bool enabled);

  /// Set headers sent with every request this page makes.
  ///
  /// Replaces the previous set; pass an empty map to clear it. Names keep the
  /// casing given here. Headers set this way are not merged with the ones a
  /// request already carries: a name that collides wins.
  Future<void> setExtraHTTPHeaders(Map<String, String> headers);

  /// Intercept the network requests whose URL matches [urlPattern].
  ///
  /// [urlPattern] is a glob [String], a [RegExp] or a `bool Function(Uri)`.
  /// The glob is upstream's, not the shell's: `*` stops at `/`, `**` crosses
  /// it, `?` is one character, `{a,b}` is an alternation, `[]` is literal and
  /// a backslash escapes. A glob that does not start with `*` is resolved
  /// against the context's `baseURL` first, so `http://example.com:80/x`
  /// matches a request reported as `http://example.com/x`.
  ///
  /// Handlers run newest first; one that calls [Route.fallback] hands the
  /// route to the next. A page handler is consulted before the context's.
  ///
  /// [times] removes the handler after that many requests.
  Future<void> route(Object urlPattern, void Function(Route) handler,
      {int? times});

  /// Remove the route handlers registered for [urlPattern], or only
  /// [handler] among them when given.
  Future<void> unroute(Object urlPattern, [void Function(Route)? handler]);

  /// Remove all route handlers.
  Future<void> unrouteAll();

  /// Intercept the WebSockets this page opens whose URL matches
  /// [urlPattern].
  ///
  /// The page's `WebSocket` is replaced by a mock, so this has to be called
  /// **before** the document that opens the socket loads — like
  /// [addInitScript], it does not touch the document that is open now.
  ///
  /// The handler receives the page side of the socket: what it does not
  /// forward does not reach the server, and a handler that never calls
  /// [WebSocketRoute.connectToServer] makes the socket fully mocked — no
  /// connection is opened at all.
  Future<void> routeWebSocket(Object urlPattern, WebSocketRouteHandler handler);

  /// Evaluate JavaScript expression in the page.
  ///
  /// When [expression] is a function, [arg] is passed to it, serialized as
  /// upstream serializes it: `null` is JavaScript's `null` and [undefined]
  /// its `undefined`; NaN, the infinities and -0 survive; [DateTime], [Uri],
  /// [RegExp], [BigInt] and the `dart:typed_data` lists arrive as `Date`,
  /// `URL`, `RegExp`, `bigint` and typed arrays; lists and maps keep shared
  /// and cyclic references; a [JSHandle] anywhere inside arrives as the
  /// object it points at. Leaving [arg] out (or passing null) calls the
  /// function with `undefined`.
  ///
  /// The result comes back the same way: `undefined` and `null` as `null`, a
  /// returned `Error` as [EvaluatedJsError], a value that cannot be
  /// serialized (a function) as `null`.
  ///
  /// [world] runs it in the main frame's utility world, see
  /// [EvaluationWorld].
  Future<dynamic> evaluate(String expression,
      {Object? arg, EvaluationWorld? world});

  /// Evaluate JavaScript expression and return a handle.
  ///
  /// A primitive result comes back as a handle carrying its value.
  Future<JSHandle> evaluateHandle(String expression, {Object? arg});

  /// Run [script] at the start of every document this page loads, before any
  /// of the page's own scripts.
  ///
  /// This is how a page is seeded before it can react: overriding
  /// `Math.random`, freezing `navigator.language`, planting a flag a bundle
  /// reads while it boots. It runs on the main frame and on every child
  /// frame, after each navigation, and it does **not** touch the document
  /// that is open right now — add it before [goto], not after.
  ///
  /// A function expression is called; anything else runs as a statement
  /// list, so both of these work:
  ///
  /// ```dart
  /// await page.addInitScript('window.__seeded = 1;');
  /// await page.addInitScript('(value) => { window.__seeded = value; }',
  ///     arg: 42);
  /// ```
  ///
  /// [arg] is encoded as JSON, so it carries what `jsonEncode` carries and
  /// needs a function to receive it. To run a file, read it first:
  /// `addInitScript(File(path).readAsStringSync())`.
  ///
  /// Scripts of the page's context run before the page's own; within each
  /// group they run in the order they were added.
  Future<void> addInitScript(String script, {Object? arg});

  /// Expose [callback] to the page as `window.<name>`.
  ///
  /// The page calls it like any async function — `await window.<name>(1, 2)`
  /// — and the arguments and the result travel as JSON, which is the same
  /// reach [evaluate] has: `undefined` inside an object, functions, `Date`,
  /// `Map`, `Set`, cyclic references and `NaN` do not survive the trip. A
  /// value that cannot be encoded rejects the page's promise instead of
  /// arriving mangled, and a callback that throws rejects it too, carrying
  /// the Dart error's message.
  ///
  /// The function survives navigation: it is installed through
  /// [addInitScript], and also declared in the document that is already open,
  /// so it works whether it is exposed before or after [goto].
  ///
  /// Registering a name twice on the same page, or one the context already
  /// exposes, throws.
  Future<void> exposeFunction(String name, ExposedFunction callback);

  /// Like [exposeFunction], but the callback is also told where the call came
  /// from: the page, the frame and the context.
  ///
  /// Upstream's `handle: true` mode — which hands the callback a `JSHandle`
  /// to the first argument instead of a value — is not available here;
  /// arguments always arrive by value.
  Future<void> exposeBinding(String name, BindingCallback callback);

  /// Deterministic time for this page.
  ///
  /// This is the clock of the page's **context**, which is what upstream
  /// exposes here too: faking time affects every page of the context, not
  /// this one alone. See [Clock].
  Clock get clock;

  /// JavaScript and CSS coverage.
  ///
  /// **Chromium only.** On Firefox and WebKit reading this property throws
  /// [UnsupportedError]: the counts come from V8 and from Blink's CSS engine,
  /// and neither of the other two protocols has an equivalent. Upstream
  /// Playwright exposes `page.coverage` on the Chromium page alone. See
  /// [Coverage].
  Coverage get coverage;

  /// Create a locator for an element in the page's main frame.
  ///
  /// [hasText], [hasNotText], [has] and [hasNot] narrow the match the same way
  /// upstream's `locator(selector, { ... })` options do.
  Locator locator(String selector,
      {Pattern? hasText, Pattern? hasNotText, Locator? has, Locator? hasNot});

  /// The page's main frame.
  Frame mainFrame();

  /// All frames attached to the page, main frame included.
  List<Frame> frames();

  /// The frame with the given [name], or, without a name, whose URL matches
  /// [url]: a glob (resolved against the context's `baseURL`, like `route`)
  /// or a [RegExp].
  ///
  /// Returns null when no frame matches.
  Frame? frame({String? name, Pattern? url});

  /// A view into the iframe matched by [selector], resolved lazily.
  FrameLocator frameLocator(String selector);

  /// Locate an element by its ARIA role, in the main frame.
  Locator getByRole(String role,
      {Object? checked,
      bool? disabled,
      bool? expanded,
      bool? includeHidden,
      int? level,
      Pattern? name,
      Object? pressed,
      bool? selected,
      Pattern? description,
      bool exact = false});

  /// Locate an element containing [text], in the main frame.
  Locator getByText(Pattern text, {bool exact = false});

  /// Locate a form control by its label, in the main frame.
  Locator getByLabel(Pattern text, {bool exact = false});

  /// Locate an input by its placeholder, in the main frame.
  Locator getByPlaceholder(Pattern text, {bool exact = false});

  /// Locate an element by its `alt` attribute, in the main frame.
  Locator getByAltText(Pattern text, {bool exact = false});

  /// Locate an element by its `title` attribute, in the main frame.
  Locator getByTitle(Pattern text, {bool exact = false});

  /// Locate an element by its test id attribute, in the main frame.
  Locator getByTestId(Pattern testId, {String? attributeName});

  /// Click an element using trusted protocol-level input events.
  ///
  /// [button] is 'left', 'middle' or 'right'. [position] is an offset from
  /// the element's top-left corner (defaults to its center). [delay] is
  /// held between press and release.
  ///
  /// Like every selector-based method of the page, this is the main frame's
  /// [Frame.click]: it waits for the element and for the actionability
  /// checks, as [Locator.click] does, except that [strict] defaults to false
  /// (the first match is used), as upstream's does. [modifiers] and [trial]
  /// work as in [Locator.click].
  Future<void> click(String selector,
      {String button = 'left',
      int clickCount = 1,
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false,
      bool noWaitAfter = false});

  /// Double-click an element using trusted protocol-level input events.
  Future<void> dblclick(String selector,
      {String button = 'left',
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Hover over an element using a trusted protocol-level mouse move.
  Future<void> hover(String selector,
      {({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Fill an element with text using trusted protocol-level input events.
  Future<void> fill(String selector, String text,
      {Duration? timeout, bool strict = false, bool force = false});

  /// The page keyboard, dispatching trusted key events via the protocol.
  Keyboard get keyboard;

  /// The page mouse, dispatching trusted mouse events via the protocol.
  Mouse get mouse;

  /// The page touchscreen.
  ///
  /// A tap only reaches the page when the context was created with
  /// `hasTouch: true`; without it the engines discard the event.
  Touchscreen get touchscreen;

  /// Tap an element, as a finger would.
  ///
  /// Needs `hasTouch: true` on the context.
  Future<void> tap(String selector,
      {({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Focus [selector] then press [key] (or a chord like 'Control+A').
  Future<void> press(String selector, String key,
      {Duration? timeout, bool strict = false, bool noWaitAfter = false});

  /// Focus [selector] then type [text] character by character.
  Future<void> type(String selector, String text,
      {Duration? timeout, bool strict = false});

  /// Event emitted when a JavaScript dialog (alert/confirm/prompt/
  /// beforeunload) opens.
  ///
  /// A dialog blocks the page until it is accepted or dismissed. As upstream
  /// does, a dialog that nobody is listening for is dismissed automatically,
  /// so an unexpected `alert()` cannot hang the script. Subscribing here (or
  /// on the context) takes that responsibility over: the dialog then stays
  /// open until you call [Dialog.accept] or [Dialog.dismiss].
  Stream<Dialog> get onDialog;

  /// Get the full HTML content of the page.
  Future<String> content();

  /// The URL of the page's main frame, as last navigated.
  ///
  /// Synchronous, as upstream's `page.url()`: it reads the URL the main frame
  /// already tracks instead of asking the page, so it never races a page
  /// that is closing.
  String url();

  /// Wait until [selector] reaches [state] in the main frame, or throw on
  /// timeout. Returns a handle for the attached/visible states, null
  /// otherwise.
  Future<ElementHandle?> waitForSelector(String selector,
      {WaitForSelectorState state = WaitForSelectorState.visible,
      Duration? timeout,
      bool strict = false});

  // ------------------------------------------- selector-based conveniences
  //
  // Upstream keeps these on the page for compatibility and recommends
  // locators instead. Each is the main frame's method of the same name; see
  // [Frame].

  /// The first element matching [selector], or null. Upstream's `page.$()`.
  Future<ElementHandle?> querySelector(String selector);

  /// Every element matching [selector]. Upstream's `page.$$()`.
  Future<List<ElementHandle>> querySelectorAll(String selector);

  /// Evaluate [expression] with the first element matching [selector].
  /// Upstream's `page.$eval()`.
  Future<dynamic> evalOnSelector(String selector, String expression,
      {Object? arg, EvaluationWorld? world});

  /// Evaluate [expression] with every element matching [selector].
  /// Upstream's `page.$$eval()`.
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
      {Object? arg, EvaluationWorld? world});

  /// Check the checkbox or radio matched by [selector]. [position] and
  /// [trial] work as in [Locator.check].
  Future<void> check(String selector,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Uncheck the checkbox matched by [selector].
  Future<void> uncheck(String selector,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Check or uncheck the checkbox or radio matched by [selector].
  Future<void> setChecked(String selector, bool checked,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Focus the element matched by [selector].
  Future<void> focus(String selector, {Duration? timeout, bool strict = false});

  /// Select options of the `<select>` matched by [selector].
  Future<List<String>> selectOption(String selector, dynamic value,
      {Duration? timeout, bool strict = false, bool force = false});

  /// Dispatch a DOM event of [type] on the element matched by [selector].
  Future<void> dispatchEvent(String selector, String type,
      {Map<String, dynamic>? eventInit,
      Duration? timeout,
      bool strict = false});

  /// Drag the element matched by [source] onto the one matched by [target].
  /// [steps] and [trial] work as in [Locator.dragTo].
  Future<void> dragAndDrop(String source, String target,
      {({double x, double y})? sourcePosition,
      ({double x, double y})? targetPosition,
      int? steps,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// The `textContent` of the element matched by [selector].
  Future<String> textContent(String selector,
      {Duration? timeout, bool strict = false});

  /// The `innerText` of the element matched by [selector].
  Future<String> innerText(String selector,
      {Duration? timeout, bool strict = false});

  /// The `innerHTML` of the element matched by [selector].
  Future<String> innerHTML(String selector,
      {Duration? timeout, bool strict = false});

  /// The value of the input matched by [selector].
  Future<String> inputValue(String selector,
      {Duration? timeout, bool strict = false});

  /// The attribute [name] of the element matched by [selector].
  Future<String?> getAttribute(String selector, String name,
      {Duration? timeout, bool strict = false});

  /// Whether [selector] matches a visible element, right now.
  Future<bool> isVisible(String selector);

  /// Whether [selector] matches no visible element, right now.
  Future<bool> isHidden(String selector);

  Future<bool> isEnabled(String selector, {Duration? timeout});
  Future<bool> isDisabled(String selector, {Duration? timeout});
  Future<bool> isEditable(String selector, {Duration? timeout});
  Future<bool> isChecked(String selector, {Duration? timeout});

  /// Add a `<script>` to the main frame; see [Frame.addScriptTag].
  Future<ElementHandle> addScriptTag(
      {String? url, String? path, String? content, String? type});

  /// Add a stylesheet to the main frame; see [Frame.addStyleTag].
  Future<ElementHandle> addStyleTag(
      {String? url, String? path, String? content});

  // ------------------------------------------------------------ emulation

  /// Override CSS media features for this page.
  ///
  /// [media] is `screen` or `print`; [colorScheme] `light`, `dark` or
  /// `no-preference`; [reducedMotion] `reduce` or `no-preference`;
  /// [forcedColors] `active` or `none`; [contrast] `more` or
  /// `no-preference`. Leaving an argument out keeps what was emulated
  /// before; `no-override` hands the feature back to the browser (upstream
  /// spells that `null`). The page's choices win over the context's options.
  Future<void> emulateMedia(
      {String? media,
      String? colorScheme,
      String? reducedMotion,
      String? forcedColors,
      String? contrast});

  /// The viewport the page was sized to with [setViewportSize], or the
  /// context's `viewport` option, or null when the context was created
  /// without one.
  ViewportSize? viewportSize();

  /// Bring the page to the front, as clicking its tab would.
  Future<void> bringToFront();

  /// Ask the JavaScript engine for a full garbage collection, for tests of
  /// `WeakRef`/`FinalizationRegistry` behaviour.
  Future<void> requestGC();

  // -------------------------------------------------------------- timeouts

  /// The default timeout of this page's actions, waits and locators, in
  /// place of 30 seconds. [Duration.zero] means no timeout. It wins over
  /// the context's default.
  void setDefaultTimeout(Duration timeout);

  /// The default timeout of this page's navigations ([goto],
  /// [waitForLoadState], [waitForURL]...). It wins over [setDefaultTimeout]
  /// for those.
  void setDefaultNavigationTimeout(Duration timeout);

  // ---------------------------------------------------- recorded activity

  /// The console messages the page logged, oldest first.
  ///
  /// Up to the last 200 are kept from the moment the page was created, so
  /// this answers about messages nobody was listening for. [filter] is
  /// `since-navigation` (the default: only messages of the current document)
  /// or `all`.
  Future<List<ConsoleMessage>> consoleMessages(
      {String filter = 'since-navigation'});

  /// Forget the messages [consoleMessages] would return.
  Future<void> clearConsoleMessages();

  /// The uncaught errors of the page, oldest first; like [consoleMessages]
  /// (up to 200, same [filter]).
  Future<List<PageError>> pageErrors({String filter = 'since-navigation'});

  /// Forget the errors [pageErrors] would return.
  Future<void> clearPageErrors();

  /// Up to the last 100 requests the page issued, oldest first.
  Future<List<Request>> requests();

  // ------------------------------------------------------ locator handlers

  /// Run [handler] whenever [locator] becomes visible while an action is
  /// waiting — the way to deal with a cookie banner or a "sign up" dialog
  /// that may or may not appear.
  ///
  /// Before every attempt of an actionability-checked action (click, fill,
  /// check...) the page checks each handler's locator; when it is visible
  /// the handler runs, and then, unless [noWaitAfter], the action waits for
  /// the locator to be hidden before going on. [times] limits how many
  /// times the handler runs. Handlers do not run inside other handlers.
  ///
  /// [locator] must belong to this page's main frame.
  Future<void> addLocatorHandler(
      Locator locator, FutureOr<void> Function(Locator locator) handler,
      {int? times, bool noWaitAfter = false});

  /// Remove every handler added for [locator].
  Future<void> removeLocatorHandler(Locator locator);

  // ------------------------------------------------------------ the rest

  /// Pause the script, for debugging.
  ///
  /// Upstream pauses only when its inspector is enabled — a headed browser,
  /// or `PWDEBUG` — and the inspector's Resume button ends the pause; in
  /// every other case `page.pause()` returns at once. This port has no
  /// inspector, so it always takes the second branch: the call returns
  /// immediately, having suspended the page's default timeouts for its
  /// duration as upstream does. Use a breakpoint in the Dart debugger to
  /// actually stop.
  Future<void> pause();

  /// The page's `localStorage`, for the main frame's origin.
  WebStorage get localStorage;

  /// The page's `sessionStorage`, for the main frame's origin.
  WebStorage get sessionStorage;

  /// The API request context of the page's browser context; requests made
  /// through it share the context's cookies.
  APIRequestContext get request;

  /// Event emitted when a dialog is accepted or dismissed.
  Stream<Dialog> get onDialogClosed;

  /// Close the page.
  ///
  /// With [runBeforeUnload] the page's `beforeunload` handlers run first and
  /// may keep it open — a `beforeunload` dialog reaches [onDialog] — and
  /// the call does not wait for the closure; without it the page closes
  /// unconditionally. [reason] is recorded as the reason of the closure.
  Future<void> close({bool runBeforeUnload = false, String? reason});

  /// Answers this page's requests from the HAR at [har]; see
  /// [BrowserContext.routeFromHAR], which this is the page-wide form of.
  Future<void> routeFromHAR(String har,
      {Object? url,
      String notFound = 'abort',
      bool update = false,
      HarContent? updateContent,
      HarMode? updateMode});

  /// The video of this page, or null when the context was not created with
  /// `recordVideo`.
  ///
  /// The object exists from the moment the page does; the file it names is
  /// only finished when the page closes. See [Video].
  Video? video();

  /// Event emitted when the page closes.
  Stream<void> get onClose;

  /// Event emitted when the main frame fires the load event.
  Stream<void> get onLoad;

  /// Event emitted when the main frame fires DOMContentLoaded.
  Stream<void> get onDomContentLoaded;

  /// Event emitted when a frame is attached.
  Stream<Frame> get onFrameAttached;

  /// Event emitted when a frame navigates.
  Stream<Frame> get onFrameNavigated;

  /// Event emitted when a frame is detached.
  Stream<Frame> get onFrameDetached;

  /// Event emitted when a request is issued by the page.
  Stream<Request> get onRequest;

  /// Event emitted when a response is received.
  Stream<Response> get onResponse;

  /// Event emitted when a request finishes successfully.
  Stream<Request> get onRequestFinished;

  /// Event emitted when a request fails.
  Stream<Request> get onRequestFailed;

  /// Wait for a request matching [url] — a glob [String], resolved against
  /// the context's `baseURL`, or a [RegExp] — and the [predicate].
  ///
  /// [predicate] may be async. [timeout] defaults to the page's default
  /// timeout; [Duration.zero] waits without limit.
  Future<Request> waitForRequest(
      {Object? url,
      FutureOr<bool> Function(Request)? predicate,
      Duration? timeout});

  /// Wait for a response matching [url] (see [waitForRequest]) and the
  /// [predicate].
  Future<Response> waitForResponse(
      {Object? url,
      FutureOr<bool> Function(Response)? predicate,
      Duration? timeout});

  /// Event emitted when the page logs to the console.
  Stream<ConsoleMessage> get onConsole;

  /// Event emitted when an exception reaches the top level of the page.
  Stream<PageError> get onPageError;

  /// Event emitted when the page opens a new one (`window.open`, or a link
  /// with `target=_blank`).
  ///
  /// The popup is already attached when it arrives, but it may not have
  /// navigated yet: await [waitForLoadState] on it before reading its
  /// content.
  Stream<Page> get onPopup;

  /// Event emitted when the page opens a file chooser.
  ///
  /// Reading this getter turns interception on, because a chooser that was
  /// not intercepted has already become a native dialog by the time anyone
  /// could listen. Use [setInterceptFileChooser] to turn it back off.
  Stream<FileChooser> get onFileChooser;

  /// Wait for the page to open a file chooser.
  Future<FileChooser> waitForFileChooser({Duration? timeout});

  /// Event emitted when the page starts a download.
  ///
  /// Whether downloads happen at all is a context option; see
  /// `Browser.newContext(acceptDownloads:)`.
  Stream<Download> get onDownload;

  /// Wait for the page to start a download.
  Future<Download> waitForDownload({Duration? timeout});

  /// Event emitted when the page's renderer crashes.
  ///
  /// The page becomes unusable; every pending operation on it fails.
  Stream<void> get onCrash;

  /// Event emitted when the page opens a WebSocket.
  ///
  /// The socket is announced once, at the handshake, and never again — a
  /// socket that fails its handshake is announced when it closes instead, so
  /// nothing is silently dropped.
  Stream<WebSocket> get onWebSocket;

  /// Wait for the page to open a WebSocket.
  ///
  /// Start the wait before the action that opens it, then await both.
  Future<WebSocket> waitForWebSocket(
      {bool Function(WebSocket)? predicate, Duration? timeout});

  /// Workers currently attached to this page.
  List<Worker> workers();

  /// Event emitted when the page spawns a Web Worker.
  Stream<Worker> get onWorker;

  /// Wait for the page to spawn a Web Worker.
  Future<Worker> waitForWorker(
      {bool Function(Worker)? predicate, Duration? timeout});

  /// Wait for the page to open a popup.
  ///
  /// Start the wait before the action that triggers it, then await both, or
  /// the popup may open before anybody is listening.
  Future<Page> waitForPopup({Duration? timeout});

  /// Wait for a console message matching [predicate].
  Future<ConsoleMessage> waitForConsoleMessage(
      {bool Function(ConsoleMessage)? predicate, Duration? timeout});

  /// Wait for a dialog matching [predicate].
  Future<Dialog> waitForDialog(
      {bool Function(Dialog)? predicate, Duration? timeout});

  /// The page that opened this one, or null.
  ///
  /// Null once the opener has closed, matching upstream.
  Page? opener();

  /// The context this page belongs to.
  BrowserContext context();

  /// Whether the page has been closed.
  bool isClosed();

  /// Wait for the next occurrence of a page event.
  Future<T> waitForEvent<T>(String event, {Duration? timeout});
}

/// Public wrappers, keyed by the core page they wrap.
///
/// `context.pages()`, `page.opener()` and the `page`/`popup` events all have
/// to hand back the *same* [Page] object for the same underlying page, or
/// identity comparisons in user code silently fail.
final Expando<PageImpl> _pageWrappers = Expando<PageImpl>('playwright.page');

/// `page.video()` has to keep handing back the same object, the way
/// `context.pages()` does: user code compares them.
final Expando<VideoImpl> _videos = Expando<VideoImpl>('playwright.video');

class PageImpl implements Page {
  final CorePage _corePage;

  PageImpl(this._corePage);

  /// The single wrapper for [corePage], created on first use.
  factory PageImpl.forCore(CorePage corePage) =>
      _pageWrappers[corePage] ??= PageImpl(corePage);

  /// Reports the call to the context's instrumentation, which is where a trace
  /// gets its rows. Free when nothing is tracing.
  Future<T> _call<T>(String type, String method, Map<String, dynamic> params,
          Future<T> Function() body,
          {String? title}) =>
      instrumented(
        page: _corePage,
        type: type,
        method: method,
        params: params,
        title: title,
        body: body,
      );

  /// This page's default timeouts; see [setDefaultTimeout].
  TimeoutSettings get _timeouts => timeoutSettingsForPage(_corePage);

  @override
  Future<Response?> goto(String url,
          {WaitUntilState? waitUntil, Duration? timeout, String? referer}) =>
      _call('Frame', 'goto', {'url': url}, () {
        // helper.ts#completeUserURL: a bare `localhost:port/path` is http.
        var target = url;
        if (target.startsWith('localhost') || target.startsWith('127.0.0.1')) {
          target = 'http://$target';
        }
        return clientNavigation(
            () => _corePage.goto(
                constructURLBasedOnBaseURL(
                    _corePage.browserContext?.options.baseURL, target),
                waitUntil: waitUntil,
                timeout: _timeouts.navigationTimeout(timeout),
                referer: referer),
            url: url,
            what: 'navigating to "$url", waiting until '
                '"${(waitUntil ?? WaitUntilState.load).name}"');
      });

  @override
  Future<void> waitForLoadState(
          {WaitUntilState state = WaitUntilState.load, Duration? timeout}) =>
      _call(
          'Frame',
          'waitForLoadState',
          {'state': state.name},
          () => withNavigationErrors(() => _corePage.waitForLoadState(
              state: state, timeout: _timeouts.navigationTimeout(timeout))),
          title: 'Wait for load state');

  @override
  Future<Response?> waitForNavigation(
          {Object? url, WaitUntilState? waitUntil, Duration? timeout}) =>
      _call(
          'Frame',
          'waitForNavigation',
          const {},
          () => mainFrame().waitForNavigation(
              url: url, waitUntil: waitUntil, timeout: timeout),
          title: 'Wait for navigation');

  @override
  Future<void> waitForURL(Object url,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _call(
          'Frame',
          'waitForURL',
          {'url': '$url'},
          () => mainFrame()
              .waitForURL(url, waitUntil: waitUntil, timeout: timeout),
          title: 'Wait for URL');

  @override
  Future<Response?> reload(
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _call(
          'Page',
          'reload',
          const {},
          () => clientNavigation(() => _corePage.reload(
              waitUntil: waitUntil,
              timeout: _timeouts.navigationTimeout(timeout))));

  @override
  Future<Response?> goBack(
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _call(
          'Page',
          'goBack',
          const {},
          () => clientNavigation(() => _corePage.goBack(
              waitUntil: waitUntil,
              timeout: _timeouts.navigationTimeout(timeout))));

  @override
  Future<Response?> goForward({WaitUntilState? waitUntil, Duration? timeout}) =>
      _call(
          'Page',
          'goForward',
          const {},
          () => clientNavigation(() => _corePage.goForward(
              waitUntil: waitUntil,
              timeout: _timeouts.navigationTimeout(timeout))));

  @override
  Future<void> setContent(String html,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _call(
          'Frame',
          'setContent',
          const {},
          () => withNavigationErrors(() => _corePage.setContent(html,
              waitUntil: waitUntil,
              timeout: _timeouts.navigationTimeout(timeout))));

  @override
  Future<JSHandle> waitForFunction(String expression,
          {Object? arg, Duration? timeout, Duration? polling}) =>
      _call(
          'Frame',
          'waitForFunction',
          {'expression': expression},
          () => _mainFrame.waitForFunction(expression,
              arg: arg, timeout: timeout, polling: polling));

  @override
  Future<void> waitForTimeout(Duration timeout) => _call(
      'Frame',
      'waitForTimeout',
      {'timeout': timeout.inMilliseconds},
      () => Future<void>.delayed(timeout));

  @override
  Future<String> title() =>
      _call('Frame', 'title', const {}, () => _corePage.title());

  @override
  Future<List<int>> screenshot({
    String? path,
    String? type,
    int? quality,
    bool fullPage = false,
    ({double x, double y, double width, double height})? clip,
    String scale = 'device',
    List<Locator> mask = const [],
    String maskColor = '#F0F',
    String animations = 'allow',
    String caret = 'hide',
    String? style,
    bool omitBackground = false,
    Duration? timeout,
  }) =>
      _call(
          'Page',
          'screenshot',
          {'type': type, 'fullPage': fullPage},
          () => runWithCallLog(() async {
                final effective = _timeouts.timeout(timeout);
                final options = CoreScreenshotOptions(
                  log: Zone.current.bindUnaryCallback<void, String>(logToCall),
                  type: determineScreenshotType(type: type, path: path),
                  quality: quality,
                  fullPage: fullPage,
                  clip: clip == null
                      ? null
                      : CoreRect(
                          x: clip.x,
                          y: clip.y,
                          width: clip.width,
                          height: clip.height),
                  scale: scale,
                  mask: await coreMaskFor(mask),
                  maskColor: maskColor,
                  animations: animations,
                  caret: caret,
                  style: style,
                  omitBackground: omitBackground,
                );
                // screenshotter.ts: one screenshot at a time per page.
                final capture = runScreenshotTask(_corePage,
                    () => _corePage.screenshot(path: path, options: options));
                if (effective == Duration.zero) return capture;
                return capture.timeout(effective, onTimeout: () {
                  capture.ignore();
                  throw PlaywrightTimeoutException(
                      'Timeout ${effective.inMilliseconds}ms exceeded.'
                      '${formatCurrentCallLog()}',
                      timeout: effective);
                });
              }));

  @override
  Future<List<int>> pdf({
    String? path,
    bool landscape = false,
    bool displayHeaderFooter = false,
    String headerTemplate = '',
    String footerTemplate = '',
    bool printBackground = false,
    double scale = 1,
    String? format,
    double? width,
    double? height,
    double marginTop = 0,
    double marginBottom = 0,
    double marginLeft = 0,
    double marginRight = 0,
    String pageRanges = '',
    bool preferCSSPageSize = false,
    bool tagged = false,
    bool outline = false,
  }) =>
      _call(
          'Page',
          'pdf',
          const {},
          () => _corePage.pdf(
                path: path,
                options: CorePdfOptions(
                  landscape: landscape,
                  displayHeaderFooter: displayHeaderFooter,
                  headerTemplate: headerTemplate,
                  footerTemplate: footerTemplate,
                  printBackground: printBackground,
                  scale: scale,
                  format: format,
                  width: width,
                  height: height,
                  marginTop: marginTop,
                  marginBottom: marginBottom,
                  marginLeft: marginLeft,
                  marginRight: marginRight,
                  pageRanges: pageRanges,
                  preferCSSPageSize: preferCSSPageSize,
                  tagged: tagged,
                  outline: outline,
                ),
              ));

  @override
  Future<AccessibilitySnapshot> accessibilitySnapshot(
          {bool interestingOnly = true}) =>
      _corePage.accessibilitySnapshot(interestingOnly: interestingOnly);

  @override
  Future<String> ariaSnapshot(
          {Duration? timeout,
          int? depth,
          bool boxes = false,
          AriaSnapshotMode mode = AriaSnapshotMode.defaultMode}) =>
      // page.ts#ariaSnapshotJSONForFrame: no selector means `body,frameset`,
      // not strict (nested framesets have several), retried until it exists.
      _call('Frame', 'ariaSnapshot', const {}, () async {
        if (mode == AriaSnapshotMode.ai) {
          return renderAriaSnapshotAsYaml(
              await _frameAriaSnapshotJson(timeout, depth, boxes, mode));
        }
        return locator('body,frameset').ariaSnapshot(
            timeout: timeout, strict: false, depth: depth, boxes: boxes);
      });

  @override
  Future<List<Object>> ariaSnapshotJSON(
          {Duration? timeout,
          int? depth,
          bool boxes = false,
          AriaSnapshotMode mode = AriaSnapshotMode.defaultMode}) =>
      _call('Frame', 'ariaSnapshotJSON', const {}, () async {
        if (mode == AriaSnapshotMode.ai) {
          return List<Object>.from(
              await _frameAriaSnapshotJson(timeout, depth, boxes, mode));
        }
        return locator('body,frameset').ariaSnapshotJSON(
            timeout: timeout, strict: false, depth: depth, boxes: boxes);
      });

  /// The `ai` snapshot of the main frame, child frames stitched in.
  Future<List<Object?>> _frameAriaSnapshotJson(
          Duration? timeout, int? depth, bool boxes, AriaSnapshotMode mode) =>
      (locator('body,frameset') as LocatorImpl).ariaSnapshotJsonWithFrames(
          mode: mode,
          depth: depth,
          boxes: boxes,
          timeout: timeout,
          strict: false,
          frameRoot: true);

  @override
  Future<void> setViewportSize(int width, int height) =>
      _call('Page', 'setViewportSize', {
        'viewportSize': {'width': width, 'height': height}
      }, () async {
        await _corePage.setViewportSize(width, height);
        _corePage.recordViewportSize(width, height);
      });

  @override
  Future<void> setExtraHTTPHeaders(Map<String, String> headers) => _call(
      'Page',
      'setExtraHTTPHeaders',
      const {},
      () => _corePage.setExtraHTTPHeaders(headers));

  @override
  Future<void> setInputFiles(String selector, Object files,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.setInputFiles(selector, files,
          timeout: timeout, strict: strict);

  @override
  Future<void> setInterceptFileChooser(bool enabled) =>
      _corePage.setInterceptFileChooser(enabled);

  final _routePatterns = <Object>[];

  @override
  Future<void> route(Object urlPattern, void Function(Route) handler,
      {int? times}) async {
    _routePatterns.add(urlPattern);
    var handled = 0;
    late final void Function(CoreRoute) wrapper;
    wrapper = (coreRoute) {
      // client/network.ts#RouteHandler.willExpire: the last use unregisters
      // the handler before it runs, but interception is only updated once it
      // is done (client/page.ts#_onRoute), so its route still answers.
      final expiring = times != null && ++handled >= times;
      if (expiring) {
        _routeWrappers.removeWhere((entry) => identical(entry.core, wrapper));
        _corePage.removeRouteEntry(urlPattern, handler: wrapper);
      }
      final Object? result = (handler as dynamic)(RouteImpl(coreRoute));
      if (!expiring) return;
      void update() => _corePage.unroute(urlPattern, handler: wrapper).ignore();
      if (result is Future) {
        result.then((_) => update(), onError: (Object error, StackTrace stack) {
          update();
          Zone.current.handleUncaughtError(error, stack);
        });
      } else {
        update();
      }
    };
    _routeWrappers.add((pattern: urlPattern, handler: handler, core: wrapper));
    await _corePage.route(urlPattern, wrapper);
  }

  /// The core handler each `route` installed, so `unroute` can remove one
  /// handler of a pattern.
  final _routeWrappers = <({
    Object pattern,
    void Function(Route) handler,
    void Function(CoreRoute) core
  })>[];

  @override
  Future<void> unroute(Object urlPattern,
      [void Function(Route)? handler]) async {
    if (handler == null) {
      _routePatterns
          .removeWhere((pattern) => urlMatchesEqual(pattern, urlPattern));
      _routeWrappers
          .removeWhere((entry) => urlMatchesEqual(entry.pattern, urlPattern));
      await _corePage.unroute(urlPattern);
      return;
    }
    final removed = _routeWrappers
        .where((entry) =>
            identical(entry.handler, handler) &&
            urlMatchesEqual(entry.pattern, urlPattern))
        .toList();
    for (final entry in removed) {
      _routeWrappers.remove(entry);
      await _corePage.unroute(urlPattern, handler: entry.core);
    }
  }

  @override
  Future<void> unrouteAll() async {
    for (final pattern in _routePatterns.toList()) {
      await unroute(pattern);
    }
  }

  @override
  Future<void> routeWebSocket(
      Object urlPattern, WebSocketRouteHandler handler) async {
    final context = _corePage.browserContext;
    if (context == null) {
      throw PlaywrightException(
          'routeWebSocket needs the page to belong to a browser context');
    }
    await context.webSocketRoutes.route(
      urlPattern,
      (route) => handler(WebSocketRouteImpl(route)),
      page: _corePage,
    );
  }

  @override
  late final Keyboard keyboard = KeyboardImpl(_corePage, _corePage.keyboard);

  @override
  late final Mouse mouse = MouseImpl(_corePage, _corePage.mouse);

  @override
  late final Touchscreen touchscreen =
      TouchscreenImpl(_corePage, _corePage.touchscreen);

  @override
  Future<void> tap(String selector,
          {({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      _mainFrame.tap(selector,
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> press(String selector, String key,
          {Duration? timeout, bool strict = false, bool noWaitAfter = false}) =>
      _mainFrame.press(selector, key,
          timeout: timeout, strict: strict, noWaitAfter: noWaitAfter);

  @override
  Future<void> type(String selector, String text,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.type(selector, text, timeout: timeout, strict: strict);

  @override
  Stream<Dialog> get onDialog => _corePage
      .stream<core.Dialog>('dialog')
      .map((coreDialog) => DialogImpl(coreDialog));

  @override
  Stream<Dialog> get onDialogClosed => _corePage
      .stream<core.Dialog>('dialogclosed')
      .map((coreDialog) => DialogImpl(coreDialog));

  @override
  Future<dynamic> evaluate(String expression,
          {Object? arg, EvaluationWorld? world}) =>
      _call(
          'Frame',
          'evaluateExpression',
          {'expression': expression},
          () => arg == null && world == null
              ? evaluateSerialized(_corePage.evaluate, expression)
              : _mainFrame.evaluate(expression, arg: arg, world: world));

  @override
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) =>
      _mainFrame.evaluateHandle(expression, arg: arg);

  @override
  Future<void> addInitScript(String script, {Object? arg}) async {
    await _corePage.addInitScript(initScriptSource(script, arg: arg));
  }

  @override
  Future<void> exposeFunction(String name, ExposedFunction callback) =>
      withApiName(() => _corePage.exposeBinding(
          name, (source, args) => callback(args),
          noGlobal: false));

  @override
  Future<void> exposeBinding(String name, BindingCallback callback) =>
      withApiName(() => _corePage.exposeBinding(
          name, adaptBindingCallback(callback),
          noGlobal: false));

  @override
  Coverage get coverage => CoverageImpl(_corePage.coverage);

  @override
  Clock get clock {
    final context = _corePage.browserContext;
    if (context == null) {
      throw PlaywrightException(
          'This page has no browser context, and the clock belongs to the '
          'context.');
    }
    return ClockImpl(context.clock);
  }

  /// The main frame, typed so locators can be built from it.
  FrameImpl get _mainFrame => FrameImpl(_corePage.mainFrame, this);

  @override
  Locator locator(String selector,
          {Pattern? hasText,
          Pattern? hasNotText,
          Locator? has,
          Locator? hasNot}) =>
      _mainFrame.locator(selector,
          hasText: hasText, hasNotText: hasNotText, has: has, hasNot: hasNot);

  @override
  Frame mainFrame() => _mainFrame;

  @override
  List<Frame> frames() =>
      _corePage.frames.map((frame) => FrameImpl(frame, this)).toList();

  /// client/page.ts#frame: by [name] when given, otherwise by [url], a glob
  /// or a [RegExp] matched the way `route` matches.
  @override
  Frame? frame({String? name, Pattern? url}) {
    for (final frame in _corePage.frames) {
      final found = name != null
          ? frame.name == name
          : url != null && _urlMatches(url, frame.url);
      if (found) return FrameImpl(frame, this);
    }
    return null;
  }

  @override
  FrameLocator frameLocator(String selector) =>
      _mainFrame.frameLocator(selector);

  @override
  Locator getByRole(String role,
          {Object? checked,
          bool? disabled,
          bool? expanded,
          bool? includeHidden,
          int? level,
          Pattern? name,
          Object? pressed,
          bool? selected,
          Pattern? description,
          bool exact = false}) =>
      _mainFrame.getByRole(role,
          checked: checked,
          disabled: disabled,
          expanded: expanded,
          includeHidden: includeHidden,
          level: level,
          name: name,
          pressed: pressed,
          selected: selected,
          description: description,
          exact: exact);

  @override
  Locator getByText(Pattern text, {bool exact = false}) =>
      _mainFrame.getByText(text, exact: exact);

  @override
  Locator getByLabel(Pattern text, {bool exact = false}) =>
      _mainFrame.getByLabel(text, exact: exact);

  @override
  Locator getByPlaceholder(Pattern text, {bool exact = false}) =>
      _mainFrame.getByPlaceholder(text, exact: exact);

  @override
  Locator getByAltText(Pattern text, {bool exact = false}) =>
      _mainFrame.getByAltText(text, exact: exact);

  @override
  Locator getByTitle(Pattern text, {bool exact = false}) =>
      _mainFrame.getByTitle(text, exact: exact);

  @override
  Locator getByTestId(Pattern testId, {String? attributeName}) =>
      _mainFrame.getByTestId(testId, attributeName: attributeName);

  // The selector-based methods are the main frame's, which are the
  // locator's: the trace row comes from there, so none is added here.

  @override
  Future<void> click(String selector,
          {String button = 'left',
          int clickCount = 1,
          Duration? delay,
          ({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false,
          bool noWaitAfter = false}) =>
      _mainFrame.click(selector,
          button: button,
          clickCount: clickCount,
          delay: delay,
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force,
          noWaitAfter: noWaitAfter);

  @override
  Future<void> dblclick(String selector,
          {String button = 'left',
          Duration? delay,
          ({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      _mainFrame.dblclick(selector,
          button: button,
          delay: delay,
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> hover(String selector,
          {({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      _mainFrame.hover(selector,
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> fill(String selector, String text,
          {Duration? timeout, bool strict = false, bool force = false}) =>
      _mainFrame.fill(selector, text,
          timeout: timeout, strict: strict, force: force);

  @override
  Future<ElementHandle?> querySelector(String selector) =>
      _mainFrame.querySelector(selector);

  @override
  Future<List<ElementHandle>> querySelectorAll(String selector) =>
      _mainFrame.querySelectorAll(selector);

  @override
  Future<dynamic> evalOnSelector(String selector, String expression,
          {Object? arg, EvaluationWorld? world}) =>
      _mainFrame.evalOnSelector(selector, expression, arg: arg, world: world);

  @override
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
          {Object? arg, EvaluationWorld? world}) =>
      _mainFrame.evalOnSelectorAll(selector, expression,
          arg: arg, world: world);

  @override
  Future<void> check(String selector,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      _mainFrame.check(selector,
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> uncheck(String selector,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      _mainFrame.uncheck(selector,
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> setChecked(String selector, bool checked,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      _mainFrame.setChecked(selector, checked,
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> focus(String selector,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.focus(selector, timeout: timeout, strict: strict);

  @override
  Future<List<String>> selectOption(String selector, dynamic value,
          {Duration? timeout, bool strict = false, bool force = false}) =>
      _mainFrame.selectOption(selector, value,
          timeout: timeout, strict: strict, force: force);

  @override
  Future<void> dispatchEvent(String selector, String type,
          {Map<String, dynamic>? eventInit,
          Duration? timeout,
          bool strict = false}) =>
      _mainFrame.dispatchEvent(selector, type,
          eventInit: eventInit, timeout: timeout, strict: strict);

  @override
  Future<void> dragAndDrop(String source, String target,
          {({double x, double y})? sourcePosition,
          ({double x, double y})? targetPosition,
          int? steps,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      _mainFrame.dragAndDrop(source, target,
          sourcePosition: sourcePosition,
          targetPosition: targetPosition,
          steps: steps,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<String> textContent(String selector,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.textContent(selector, timeout: timeout, strict: strict);

  @override
  Future<String> innerText(String selector,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.innerText(selector, timeout: timeout, strict: strict);

  @override
  Future<String> innerHTML(String selector,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.innerHTML(selector, timeout: timeout, strict: strict);

  @override
  Future<String> inputValue(String selector,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.inputValue(selector, timeout: timeout, strict: strict);

  @override
  Future<String?> getAttribute(String selector, String name,
          {Duration? timeout, bool strict = false}) =>
      _mainFrame.getAttribute(selector, name, timeout: timeout, strict: strict);

  @override
  Future<bool> isVisible(String selector) => _mainFrame.isVisible(selector);

  @override
  Future<bool> isHidden(String selector) => _mainFrame.isHidden(selector);

  @override
  Future<bool> isEnabled(String selector, {Duration? timeout}) =>
      _mainFrame.isEnabled(selector, timeout: timeout);

  @override
  Future<bool> isDisabled(String selector, {Duration? timeout}) =>
      _mainFrame.isDisabled(selector, timeout: timeout);

  @override
  Future<bool> isEditable(String selector, {Duration? timeout}) =>
      _mainFrame.isEditable(selector, timeout: timeout);

  @override
  Future<bool> isChecked(String selector, {Duration? timeout}) =>
      _mainFrame.isChecked(selector, timeout: timeout);

  @override
  Future<ElementHandle> addScriptTag(
          {String? url, String? path, String? content, String? type}) =>
      _call(
          'Frame',
          'addScriptTag',
          {if (url != null) 'url': url},
          () => _mainFrame.addScriptTag(
              url: url, path: path, content: content, type: type));

  @override
  Future<ElementHandle> addStyleTag(
          {String? url, String? path, String? content}) =>
      _call('Frame', 'addStyleTag', {if (url != null) 'url': url},
          () => _mainFrame.addStyleTag(url: url, path: path, content: content));

  @override
  Future<void> emulateMedia(
          {String? media,
          String? colorScheme,
          String? reducedMotion,
          String? forcedColors,
          String? contrast}) =>
      _call('Page', 'emulateMedia', {
        if (media != null) 'media': media,
        if (colorScheme != null) 'colorScheme': colorScheme,
        if (reducedMotion != null) 'reducedMotion': reducedMotion,
        if (forcedColors != null) 'forcedColors': forcedColors,
        if (contrast != null) 'contrast': contrast,
      }, () async {
        // The protocol validator's enums (protocol.yml, Page.emulateMedia).
        void check(String name, String? value, List<String> allowed) {
          if (value != null && !allowed.contains(value)) {
            throw PlaywrightException(
                '$name: expected one of (${allowed.join('|')})');
          }
        }

        check('media', media, const ['screen', 'print', 'no-override']);
        check('colorScheme', colorScheme,
            const ['dark', 'light', 'no-preference', 'no-override']);
        check('reducedMotion', reducedMotion,
            const ['reduce', 'no-preference', 'no-override']);
        check('forcedColors', forcedColors,
            const ['active', 'none', 'no-override']);
        check('contrast', contrast,
            const ['no-preference', 'more', 'no-override']);
        return _corePage.emulateMedia(
            media: media,
            colorScheme: colorScheme,
            reducedMotion: reducedMotion,
            forcedColors: forcedColors,
            contrast: contrast);
      });

  @override
  ViewportSize? viewportSize() {
    final size = _corePage.viewportSize;
    return size == null
        ? null
        : ViewportSize(width: size.width, height: size.height);
  }

  @override
  Future<void> bringToFront() =>
      _call('Page', 'bringToFront', const {}, () => _corePage.bringToFront());

  @override
  Future<void> requestGC() =>
      _call('Page', 'requestGC', const {}, () => _corePage.requestGC());

  @override
  void setDefaultTimeout(Duration timeout) =>
      _timeouts.setDefaultTimeout(timeout);

  @override
  void setDefaultNavigationTimeout(Duration timeout) =>
      _timeouts.setDefaultNavigationTimeout(timeout);

  static bool _sinceNavigation(String filter) {
    switch (filter) {
      case 'since-navigation':
        return true;
      case 'all':
        return false;
    }
    throw ArgumentError.value(
        filter, 'filter', "expected 'all' or 'since-navigation'");
  }

  @override
  Future<List<ConsoleMessage>> consoleMessages(
      {String filter = 'since-navigation'}) async {
    final messages =
        _corePage.consoleMessages(sinceNavigation: _sinceNavigation(filter));
    return [for (final message in messages) ConsoleMessageImpl(message)];
  }

  @override
  Future<void> clearConsoleMessages() async => _corePage.clearConsoleMessages();

  @override
  Future<List<PageError>> pageErrors(
      {String filter = 'since-navigation'}) async {
    final errors =
        _corePage.pageErrors(sinceNavigation: _sinceNavigation(filter));
    return [for (final error in errors) PageErrorImpl(error)];
  }

  @override
  Future<void> clearPageErrors() async => _corePage.clearPageErrors();

  @override
  Future<List<Request>> requests() async => [
        for (final request in _corePage.networkRequests)
          RequestImpl(request as dynamic)
      ];

  @override
  Future<void> addLocatorHandler(
      Locator locator, FutureOr<void> Function(Locator locator) handler,
      {int? times, bool noWaitAfter = false}) async {
    if (locator.frame != mainFrame()) {
      throw PlaywrightException(
          'Locator must belong to the main frame of this page');
    }
    if (times == 0) return;
    _locatorHandlersOf(_corePage).handlers.add(_LocatorHandler(
        locator: locator,
        handler: handler,
        times: times,
        noWaitAfter: noWaitAfter));
  }

  @override
  Future<void> removeLocatorHandler(Locator locator) async {
    _locatorHandlersOf(_corePage).handlers.removeWhere((entry) =>
        entry.locator.frame == locator.frame &&
        entry.locator.selector.description == locator.selector.description);
  }

  @override
  Future<void> pause() async {
    // See the doc comment: with no inspector this is upstream's "debugger
    // not enabled" branch, which returns at once. The timeouts are still
    // suspended and restored around it, as upstream does, so that a future
    // inspector only has to fill in the wait.
    final timeouts = _timeouts;
    timeouts.suspend();
    try {
      await Future<void>.value();
    } finally {
      timeouts.resume();
    }
  }

  @override
  late final WebStorage localStorage = WebStorageImpl(this, 'local');

  @override
  late final WebStorage sessionStorage = WebStorageImpl(this, 'session');

  @override
  APIRequestContext get request => context().request;

  @override
  Future<String> content() =>
      _call('Frame', 'content', const {}, () => _corePage.mainFrame.content());

  @override
  String url() => _mainFrame.url();

  @override
  Future<ElementHandle?> waitForSelector(String selector,
          {WaitForSelectorState state = WaitForSelectorState.visible,
          Duration? timeout,
          bool strict = false}) =>
      _call(
          'Frame',
          'waitForSelector',
          {'selector': selector, 'state': state.name},
          () => _mainFrame.waitForSelector(selector,
              state: state, timeout: timeout, strict: strict));

  @override
  Future<void> close({bool runBeforeUnload = false, String? reason}) =>
      _call('Page', 'close', const {}, () async {
        _corePage.closeReason = reason;
        if (runBeforeUnload) {
          // The page may stay open, so the video is not finished here; it is
          // finished by the closure itself if one comes.
          await _corePage.close(runBeforeUnload: true);
          return;
        }
        // The screencast has to be stopped while the page it films is still
        // open — this is the order upstream's `Page._close` uses, and for
        // WebKit, whose screencast writes the file itself, it is the only
        // order that produces one.
        await _corePage.video?.finish();
        await _corePage.close();
      });

  @override
  Future<void> routeFromHAR(String har,
      {Object? url,
      String notFound = 'abort',
      bool update = false,
      HarContent? updateContent,
      HarMode? updateMode}) async {
    if (update) {
      // Upstream records the page into the HAR; the recorder of this port is
      // context-wide, so the context's is used.
      await context().tracing.startHar(har,
          mode: updateMode ?? HarMode.minimal,
          content: updateContent ?? HarContent.attach,
          urlFilter: url);
      return;
    }
    await (await HarRouter.open(har, notFound: notFound, url: url))
        .install((pattern, handler) => route(pattern, handler));
  }

  @override
  Video? video() {
    final video = _corePage.video;
    return video == null ? null : (_videos[video] ??= VideoImpl(video));
  }

  @override
  Stream<void> get onClose => _corePage.stream<void>('close');

  @override
  Stream<void> get onLoad => _corePage.stream<void>('load');

  @override
  Stream<void> get onDomContentLoaded =>
      _corePage.stream<void>('domcontentloaded');

  @override
  Stream<Frame> get onFrameAttached =>
      _corePage.stream('frameAttached').map((frame) => FrameImpl(frame, this));

  @override
  Stream<Frame> get onFrameNavigated => _corePage
      .stream('publicFrameNavigated')
      .map((frame) => FrameImpl(frame as CoreFrame, this));

  @override
  Stream<Frame> get onFrameDetached =>
      _corePage.stream('frameDetached').map((frame) => FrameImpl(frame, this));

  @override
  Stream<Request> get onRequest =>
      _corePage.stream('request').map((r) => RequestImpl(r));

  @override
  Stream<Response> get onResponse =>
      _corePage.stream('response').map((r) => ResponseImpl(r));

  @override
  Stream<Request> get onRequestFinished =>
      _corePage.stream('requestFinished').map((r) => RequestImpl(r));

  @override
  Stream<Request> get onRequestFailed =>
      _corePage.stream('requestFailed').map((r) => RequestImpl(r));

  bool _urlMatches(Object? url, String actual) =>
      url == null ||
      urlMatches(_corePage.browserContext?.options.baseURL, actual, url);

  @override
  Future<Request> waitForRequest(
          {Object? url,
          FutureOr<bool> Function(Request)? predicate,
          Duration? timeout}) =>
      _waitForNetworkEvent('request', onRequest, url, predicate,
          (request) => request.url(), timeout);

  @override
  Future<Response> waitForResponse(
          {Object? url,
          FutureOr<bool> Function(Response)? predicate,
          Duration? timeout}) =>
      _waitForNetworkEvent('response', onResponse, url, predicate,
          (response) => response.url(), timeout);

  /// client/page.ts#waitForRequest/#waitForResponse: the first event whose
  /// URL matches and that the (possibly async) predicate accepts, within the
  /// page's timeout, failing with the URL in the log.
  Future<T> _waitForNetworkEvent<T>(
      String event,
      Stream<T> source,
      Object? url,
      FutureOr<bool> Function(T)? predicate,
      String Function(T) urlOf,
      Duration? timeout) {
    final effective = _timeouts.timeout(timeout);
    final completer = Completer<T>();
    final subscription = source.listen((value) async {
      if (completer.isCompleted || !_urlMatches(url, urlOf(value))) return;
      try {
        if (predicate != null && !await predicate(value)) return;
      } catch (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
        return;
      }
      if (!completer.isCompleted) completer.complete(value);
    });
    final log = _trimmedUrl(url);
    final timer = Timer(effective, () {
      if (completer.isCompleted) return;
      completer.completeError(PlaywrightTimeoutException(
          'Timeout ${effective.inMilliseconds}ms exceeded while waiting for '
          'event "$event"'
          '${log == null ? '' : _formatLog(['waiting for $event $log'])}',
          timeout: effective));
    });
    final aborts = [
      for (final abort in _pageAborts)
        abort.stream.listen((_) {
          if (!completer.isCompleted) completer.completeError(abort.error());
        }),
    ];
    return completer.future.whenComplete(() {
      timer.cancel();
      subscription.cancel();
      for (final abort in aborts) {
        abort.cancel();
      }
    });
  }

  /// client/page.ts#trimUrl.
  static String? _trimmedUrl(Object? url) {
    String trim(String text) =>
        text.length > 50 ? '${text.substring(0, 49)}\u2026' : text;
    if (url is RegExp) {
      final flags = '${url.isCaseSensitive ? '' : 'i'}'
          '${url.isMultiLine ? 'm' : ''}${url.isDotAll ? 's' : ''}'
          '${url.isUnicode ? 'u' : ''}';
      return '/${trim(url.pattern)}/$flags';
    }
    if (url is String) return '"${trim(url)}"';
    return null;
  }

  /// utils/logUtils.ts#formatLogRecording.
  static String _formatLog(List<String> log) {
    const header = ' logs ';
    const width = 60;
    final left = (width - header.length) ~/ 2;
    final right = width - header.length - left;
    return '\n${'=' * left}$header${'=' * right}\n${log.join('\n')}'
        '\n${'=' * width}';
  }

  @override
  Stream<ConsoleMessage> get onConsole => _corePage
      .stream<core_events.CoreConsoleMessage>('console')
      .map((message) => ConsoleMessageImpl(message));

  @override
  Stream<PageError> get onPageError => _corePage
      .stream<core_events.CorePageError>('pageerror')
      .map((error) => PageErrorImpl(error));

  @override
  Stream<Page> get onPopup =>
      _corePage.stream<CorePage>('popup').map(PageImpl.forCore);

  @override
  Stream<void> get onCrash => _corePage.stream<void>('crash');

  /// Interception is turned on the first time anybody asks for the stream;
  /// re-arming it is cheap and idempotent on all three engines.
  @override
  Stream<FileChooser> get onFileChooser {
    _corePage.setInterceptFileChooser(true).catchError((Object _) {});
    return _corePage.stream<CoreFileChooser>('filechooser').map((chooser) =>
        _fileChoosers[chooser] ??=
            FileChooserImpl(this, chooser, (paths) async {
          final frame = _corePage.mainFrame;
          await _corePage.setInputFilePaths(frame, chooser.element, paths);
        }));
  }

  /// One public file chooser per engine one, whoever listens: upstream's
  /// waiters all get the same object.
  final _fileChoosers = Expando<FileChooserImpl>('FileChooser');

  @override
  Stream<Download> get onDownload =>
      _corePage.stream<CoreDownload>('download').map(DownloadImpl.new);

  @override
  Future<Download> waitForDownload({Duration? timeout}) => waitForStreamEvent(
        'download',
        onDownload,
        timeout: _timeouts.timeout(timeout),
        abortOn: _pageAborts,
      );

  @override
  Future<FileChooser> waitForFileChooser({Duration? timeout}) =>
      waitForStreamEvent(
        'filechooser',
        onFileChooser,
        timeout: _timeouts.timeout(timeout),
        abortOn: _pageAborts,
      );

  /// The waits that a page-scoped waiter gives up on: the page closing and
  /// the page crashing, exactly the two upstream registers.
  List<WaitAbort> get _pageAborts => [
        (
          stream: onClose,
          error: () => TargetClosedException('Page closed'),
        ),
        (
          stream: onCrash,
          error: () => PlaywrightException('Page crashed'),
        ),
      ];

  @override
  Stream<WebSocket> get onWebSocket => _corePage
      .stream<CoreWebSocket>('websocket', sync: true)
      .map(WebSocketImpl.forCore);

  @override
  Future<WebSocket> waitForWebSocket(
          {bool Function(WebSocket)? predicate, Duration? timeout}) =>
      waitForStreamEvent(
        'websocket',
        onWebSocket,
        predicate: predicate,
        timeout: _timeouts.timeout(timeout),
        abortOn: _pageAborts,
      );

  @override
  List<Worker> workers() =>
      _corePage.workers.map(WorkerImpl.forCore).toList(growable: false);

  @override
  Stream<Worker> get onWorker => _corePage
      .stream<CoreWorker>('worker', sync: true)
      .map(WorkerImpl.forCore);

  @override
  Future<Worker> waitForWorker(
          {bool Function(Worker)? predicate, Duration? timeout}) =>
      waitForStreamEvent(
        'worker',
        onWorker,
        predicate: predicate,
        timeout: _timeouts.timeout(timeout),
        abortOn: _pageAborts,
      );

  @override
  Future<Page> waitForPopup({Duration? timeout}) => waitForStreamEvent(
        'popup',
        onPopup,
        timeout: _timeouts.timeout(timeout),
        abortOn: _pageAborts,
      );

  @override
  Future<ConsoleMessage> waitForConsoleMessage(
          {bool Function(ConsoleMessage)? predicate, Duration? timeout}) =>
      waitForStreamEvent(
        'console',
        onConsole,
        predicate: predicate,
        timeout: _timeouts.timeout(timeout),
        abortOn: _pageAborts,
      );

  @override
  Future<Dialog> waitForDialog(
          {bool Function(Dialog)? predicate, Duration? timeout}) =>
      waitForStreamEvent(
        'dialog',
        onDialog,
        predicate: predicate,
        timeout: _timeouts.timeout(timeout),
        abortOn: _pageAborts,
      );

  @override
  Page? opener() {
    final opener = _corePage.opener;
    if (opener == null || opener.isClosed) return null;
    return PageImpl.forCore(opener);
  }

  @override
  BrowserContext context() {
    final context = _corePage.browserContext;
    if (context == null) {
      throw PlaywrightException('Page does not belong to a browser context');
    }
    return BrowserContextImpl.forCore(context);
  }

  @override
  bool isClosed() => _corePage.isClosed;

  @override
  Future<T> waitForEvent<T>(String event, {Duration? timeout}) {
    // These events carry public objects, under upstream's names; the core
    // would hand back its own.
    final Stream<Object?>? network = switch (event) {
      'request' => onRequest,
      'response' => onResponse,
      'requestfinished' => onRequestFinished,
      'requestfailed' => onRequestFailed,
      'popup' => onPopup,
      'console' => onConsole,
      'download' => onDownload,
      'frameattached' => onFrameAttached,
      'framenavigated' => onFrameNavigated,
      'framedetached' => onFrameDetached,
      'pageerror' => onPageError,
      'websocket' => onWebSocket,
      'worker' => onWorker,
      'dialog' => onDialog,
      'filechooser' => onFileChooser,
      _ => null,
    };
    if (network != null) {
      return waitForStreamEvent<T>(event, network.cast<T>(),
          timeout: _timeouts.timeout(timeout), abortOn: _pageAborts);
    }
    final waiting = _corePage.waitForEvent<T>(event, timeout: timeout);
    if (event == 'crash' || event == 'close') return waiting;
    // page.ts#waitForEvent: a page that crashes or closes ends the wait.
    final gone = Completer<T>();
    void onCrash([dynamic _]) {
      if (!gone.isCompleted) {
        gone.completeError(PlaywrightException('Page crashed'));
      }
    }

    void onClose([dynamic _]) {
      if (!gone.isCompleted) {
        gone.completeError(TargetClosedException(
            'Target page, context or browser has been closed'));
      }
    }

    _corePage.once('crash', onCrash);
    _corePage.once('close', onClose);
    return Future.any([waiting, gone.future]).whenComplete(() {
      _corePage.off('crash', onCrash);
      _corePage.off('close', onClose);
    });
  }
}

/// A pagina do core por tras do wrapper publico [page].
///
/// O screencast vive no core e ainda nao tem API publica propria; sem esta
/// ponte nao ha como chegar na pagina do core a partir de um [Page], porque
/// o campo do wrapper e privado desta biblioteca. Quando a API publica de
/// video existir, ela passa a ser o caminho normal e isto vira detalhe de
/// teste.
CorePage corePageOf(Page page) => (page as PageImpl)._corePage;

/// One `page.addLocatorHandler` registration.
class _LocatorHandler {
  final Locator locator;
  final FutureOr<void> Function(Locator locator) handler;
  int? times;
  final bool noWaitAfter;

  _LocatorHandler({
    required this.locator,
    required this.handler,
    required this.times,
    required this.noWaitAfter,
  });
}

/// The locator handlers of one page, and the guard against running them
/// from inside one another.
class _LocatorHandlers {
  final List<_LocatorHandler> handlers = [];
  int running = 0;
}

final Expando<_LocatorHandlers> _locatorHandlers =
    Expando<_LocatorHandlers>('playwright.locatorHandlers');

_LocatorHandlers _locatorHandlersOf(CorePage page) =>
    _locatorHandlers[page] ??= _LocatorHandlers();

/// The locator handlers checkpoint of [page], for package:playwright_test:
/// upstream's `expect` (frames.ts#_expectImpl) and `toHaveScreenshot`
/// (page.ts#expectScreenshot) run it before each check, as an action does.
Future<void> performLocatorHandlersCheckpoint(Page page) async {
  if (page is PageImpl) await runLocatorHandlersCheckpoint(page._corePage);
}

/// Upstream's `page._performLocatorHandlersCheckpoint`, run before each
/// attempt of an actionability-checked action.
///
/// A handler whose locator is visible runs; unless it was added with
/// `noWaitAfter`, the action then waits for that locator to be hidden. While
/// a handler runs no other handler is checked, so the actions a handler
/// performs cannot re-enter it.
Future<void> runLocatorHandlersCheckpoint(CorePage page) async {
  final state = _locatorHandlers[page];
  if (state == null || state.handlers.isEmpty || state.running > 0) return;
  for (final entry in List.of(state.handlers)) {
    if (!state.handlers.contains(entry)) continue;
    state.running++;
    try {
      bool visible;
      try {
        visible = await entry.locator.isVisible();
      } catch (_) {
        visible = false;
      }
      if (!visible) continue;
      final times = entry.times;
      if (times != null) {
        entry.times = times - 1;
        if (entry.times == 0) state.handlers.remove(entry);
      }
      // page.ts#_performLocatorHandlersCheckpoint logs the interception in
      // these words.
      logToCall('  found ${entry.locator}, intercepting action to run the '
          'handler');
      await entry.handler(entry.locator);
      if (!entry.noWaitAfter) {
        logToCall('  locator handler has finished, waiting for '
            '${entry.locator} to be hidden');
        await entry.locator
            .waitFor(state: WaitForSelectorState.hidden, strict: false);
      } else {
        logToCall('  locator handler has finished');
      }
      logToCall('  interception handler has finished, continuing');
    } finally {
      state.running--;
    }
  }
}
