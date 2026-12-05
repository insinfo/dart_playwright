import 'dart:async';
import 'dart:convert';
import 'package:playwright_protocol/playwright_protocol.dart';
import 'core_clock.dart';
import 'core_page.dart';
import 'core_route.dart';
import 'injected/injected_storage_script_source.dart';
import 'launch_options.dart';
import 'page_navigation.dart';
import 'trace/har_recorder.dart';
import 'trace/instrumentation.dart';
import 'trace/tracing.dart';
import 'video/core_video.dart';
import 'video/record_video_options.dart';

export 'trace/har_recorder.dart'
    show CoreHarRecorder, CoreRecordHarOptions, HarRecordMode;
export 'trace/har_tracer.dart' show HarContentPolicy;
export 'video/core_video.dart' show CoreVideo;
export 'video/record_video_options.dart' show CoreRecordVideoOptions;

/// Options applied to every page of a browser context.
/// Latitude, longitude and accuracy in metres.
typedef CoreGeolocation = ({
  double latitude,
  double longitude,
  double accuracy
});

/// Basic-auth credentials, optionally scoped to one origin.
typedef CoreHttpCredentials = ({
  String username,
  String password,
  String? origin
});

class CoreContextOptions {
  final ({int width, int height})? viewport;

  /// What `window.screen` reports. Only applies with a [viewport], and is
  /// the viewport itself when null, as upstream's `page.emulatedSize()`.
  final ({int width, int height})? screen;

  /// The screen size the pages of this context emulate: [screen], else the
  /// [viewport], else null (no emulation).
  ({int width, int height})? get emulatedScreen =>
      viewport == null ? null : screen ?? viewport;
  final String? userAgent;

  /// Whether downloads are written to disk. With this off the engines refuse
  /// them outright, which is upstream's `acceptDownloads: false`.
  final bool acceptDownloads;

  /// Where downloads land. Null means a temporary directory created for the
  /// browser, which is deleted when it closes.
  final String? downloadsPath;

  /// BCP 47 language tag, e.g. `pt-BR`. Drives `navigator.language`, the
  /// `Accept-Language` header and locale-dependent formatting.
  final String? locale;

  /// IANA time zone, e.g. `America/Sao_Paulo`. An unknown one is rejected by
  /// every engine, and the drivers surface that as a clear error.
  final String? timezoneId;

  /// `light`, `dark` or `no-preference`. Null leaves the engine's own.
  final String? colorScheme;

  /// `reduce` or `no-preference`.
  final String? reducedMotion;

  /// `active` or `none`.
  final String? forcedColors;

  /// Device pixel ratio for the pages of this context.
  final double? deviceScaleFactor;

  /// Emulates a mobile device: viewport meta tag handling and orientation.
  /// Requires a viewport.
  final bool isMobile;

  /// Emulates touch support, which is what makes `tap` land.
  final bool hasTouch;

  /// Cuts the pages off the network.
  final bool offline;

  /// Headers added to every request of this context.
  final Map<String, String>? extraHTTPHeaders;

  /// Credentials for HTTP basic auth challenges.
  final CoreHttpCredentials? httpCredentials;

  /// The position `navigator.geolocation` reports. Needs the `geolocation`
  /// permission to be granted as well.
  final CoreGeolocation? geolocation;

  /// Permissions granted to every origin of this context.
  final List<String>? permissions;

  /// A proxy for this context alone, overriding the browser's own. All three
  /// engines take one per context, so this is not a Chromium special case.
  final CoreProxySettings? proxy;

  /// The base every relative URL is resolved against: `page.goto('/login')`,
  /// and the glob of `route`/`unroute`/`waitForURL` when it is not anchored
  /// with a leading `*`. Port of upstream's `baseURL` context option.
  final String? baseURL;

  /// Records a video of every page of this context. Null records nothing.
  final CoreRecordVideoOptions? recordVideo;

  /// Records every request of this context into a standalone HAR document,
  /// written when the context closes. Null records nothing.
  final CoreRecordHarOptions? recordHar;

  /// Cookies and per-origin storage to start from, in the shape
  /// [CoreBrowserContext.storageState] produces. Applied before the context
  /// is handed out.
  final Map<String, dynamic>? storageState;

  /// Accepts invalid TLS certificates on every page of the context.
  final bool ignoreHTTPSErrors;

  /// `allow` (the default) or `block`: with `block`, pages cannot register
  /// service workers at all, which is upstream's init script verbatim.
  final String? serviceWorkers;

  const CoreContextOptions({
    this.viewport,
    this.screen,
    this.userAgent,
    this.acceptDownloads = true,
    this.downloadsPath,
    this.locale,
    this.timezoneId,
    this.colorScheme,
    this.reducedMotion,
    this.forcedColors,
    this.deviceScaleFactor,
    this.isMobile = false,
    this.hasTouch = false,
    this.offline = false,
    this.extraHTTPHeaders,
    this.httpCredentials,
    this.geolocation,
    this.permissions,
    this.proxy,
    this.baseURL,
    this.recordVideo,
    this.recordHar,
    this.storageState,
    this.ignoreHTTPSErrors = false,
    this.serviceWorkers,
  });

  /// Whether anything here needs emulation applied at all.
  bool get hasEmulation =>
      viewport != null ||
      userAgent != null ||
      locale != null ||
      timezoneId != null ||
      colorScheme != null ||
      reducedMotion != null ||
      forcedColors != null ||
      deviceScaleFactor != null ||
      isMobile ||
      hasTouch ||
      offline ||
      extraHTTPHeaders != null ||
      httpCredentials != null ||
      geolocation != null;
}

/// Maps Playwright's permission names onto what each engine calls them.
///
/// The three tables are very different sizes, and that is the engines'
/// doing, not an omission here: Chromium knows eighteen, WebKit six and
/// Firefox five. Asking for one an engine does not have throws, which is what
/// upstream does too — silently ignoring it would leave a test passing for
/// the wrong reason.
class CorePermissions {
  /// Chromium `Browser.grantPermissions`. One name can expand to several.
  static const chromium = <String, List<String>>{
    'geolocation': ['geolocation'],
    'midi': ['midi'],
    'midi-sysex': ['midiSysex'],
    'notifications': ['notifications'],
    'camera': ['videoCapture'],
    'microphone': ['audioCapture'],
    'background-sync': ['backgroundSync'],
    'ambient-light-sensor': ['sensors'],
    'accelerometer': ['sensors'],
    'gyroscope': ['sensors'],
    'magnetometer': ['sensors'],
    'clipboard-read': ['clipboardReadWrite'],
    'clipboard-write': ['clipboardSanitizedWrite'],
    'payment-handler': ['paymentHandler'],
    'storage-access': ['storageAccess'],
    'local-fonts': ['localFonts'],
    'screen-wake-lock': ['wakeLockScreen'],
  };

  /// Firefox `Browser.grantPermissions`. Juggler exposes only these five.
  static const firefox = <String, List<String>>{
    'geolocation': ['geo'],
    'persistent-storage': ['persistent-storage'],
    'push': ['push'],
    'notifications': ['desktop-notification'],
    'screen-wake-lock': ['screen-wake-lock'],
  };

  /// WebKit `Emulation.grantPermissions`, which is a pageProxy command.
  static const webkit = <String, List<String>>{
    'geolocation': ['geolocation'],
    'notifications': ['notifications'],
    'clipboard-read': ['clipboard-read'],
    'screen-wake-lock': ['screen-wake-lock'],
    'camera': ['camera'],
    'microphone': ['microphone'],
  };

  /// Translates [permissions] for [table], throwing on a name the engine
  /// does not know.
  static List<String> resolve(
      Map<String, List<String>> table, List<String> permissions) {
    final resolved = <String>[];
    for (final permission in permissions) {
      final mapped = table[permission];
      if (mapped == null) {
        throw ArgumentError.value(
            permission,
            'permission',
            'This engine does not support that permission. It knows: '
                '${table.keys.join(', ')}');
      }
      resolved.addAll(mapped);
    }
    return resolved;
  }
}

/// Base interface for internal browser implementations.
abstract class CoreBrowser extends EventEmitter {
  /// `chromium`, `firefox` or `webkit`. Written into the trace metadata, which
  /// is how the viewer labels the run.
  String get name;

  /// Exposes the underlying connection for CDP/Juggler/WebKit operations.
  dynamic get connection;

  /// Returns the browser version.
  Future<String> version();

  /// Currently open browser contexts.
  List<CoreBrowserContext> get contexts;

  /// Whether the browser connection is still open.
  bool get isConnected;

  /// Creates an isolated browser context (cookies/storage separated).
  Future<CoreBrowserContext> createBrowserContext(
      {CoreContextOptions options = const CoreContextOptions()});

  /// Starts a Chromium performance trace (the `chrome://tracing` kind, not a
  /// Playwright trace), of [page] alone or of the whole browser.
  ///
  /// Chromium only; the other engines throw, as upstream's dispatcher does.
  Future<void> startTracing(
      {CorePage? page, bool screenshots = false, List<String>? categories});

  /// Stops the trace [startTracing] began and returns its JSON bytes.
  Future<List<int>> stopTracing();

  /// Closes the browser.
  Future<void> close();
}

/// The error the non-Chromium engines give for Chromium-only features.
PlaywrightException chromiumOnly(String feature) =>
    PlaywrightException('$feature is only available in Chromium');

/// An isolated browser context owned by a [CoreBrowser].
///
/// Emits, mirroring upstream's `BrowserContext` events:
/// `page` ([CorePage]), `close`, `console` ([CoreConsoleMessage]),
/// `pageerror` ([CorePageError]), `dialog` ([Dialog]), and the network
/// events `request`/`response`/`requestFinished`/`requestFailed`.
abstract class CoreBrowserContext extends EventEmitter {
  /// The browser that owns this context.
  CoreBrowser get browser;

  /// The options this context was created with.
  CoreContextOptions get options;

  /// Where the public API layer reports its calls, and where the trace
  /// recorder listens. Empty and free when nothing is tracing.
  CoreInstrumentation get instrumentation;

  /// Records a trace of this context that the official Playwright viewer
  /// opens.
  CoreTracing get tracing;

  /// The standalone HAR recorder of this context, while one is recording.
  ///
  /// Settable so `tracing.stopHar` can hand the recording back before
  /// flushing it: the context's own `close` must not flush a document the
  /// caller has already written.
  CoreHarRecorder? harRecorder;

  /// Starts recording a HAR into `options.path`.
  void startHarRecording(CoreRecordHarOptions options);

  /// Writes the HAR document, if one is being recorded.
  Future<void> finishHar();

  /// Pages opened in this context.
  List<CorePage> get pages;

  /// Whether this context has been closed.
  bool get isClosed;

  /// Creates a new page inside this context.
  Future<CorePage> newPage();

  /// Returns all cookies in this context (optionally filtered by [urls]).
  Future<List<Map<String, dynamic>>> cookies([List<String>? urls]);

  /// Adds the given cookies to this context.
  Future<void> addCookies(List<Map<String, dynamic>> cookies);

  /// Removes all cookies from this context.
  Future<void> clearCookies();

  /// Removes the cookies matching every filter given; see
  /// [BrowserContextStorage.clearCookiesMatching].
  Future<void> clearCookiesMatching(
      {Object? name, Object? domain, Object? path});

  /// Captures cookies and per-origin storage as a portable snapshot:
  /// `{ 'cookies': [...], 'origins': [{ 'origin': ..., 'localStorage': [...] }] }`,
  /// plus each origin's `indexedDB` when [indexedDB] is set.
  Future<Map<String, dynamic>> storageState({bool indexedDB = false});

  /// Replaces cookies and per-origin storage with [state]; see
  /// [BrowserContextStorage.setStorageState].
  Future<void> setStorageState(Map<String, dynamic>? state,
      {bool initial = false});

  /// This context's default timeouts, the parent of every page's.
  CoreTimeoutSettings get timeoutSettings;

  /// Whether the pages are cut off the network. Changed by [setOffline].
  bool get offline;

  /// What `navigator.geolocation` reports, or null.
  CoreGeolocation? get geolocation;

  /// Headers added to every request of this context.
  Map<String, String> get extraHTTPHeaders;

  /// Credentials answering HTTP basic auth challenges, or null.
  CoreHttpCredentials? get httpCredentials;

  /// Permissions granted so far, by origin (`*` for every origin).
  Map<String, List<String>> get grantedPermissions;

  Future<void> setOffline(bool offline);
  Future<void> setGeolocation(CoreGeolocation? geolocation);
  Future<void> setExtraHTTPHeaders(Map<String, String> headers);
  Future<void> setHTTPCredentials(CoreHttpCredentials? credentials);

  /// Grants [permissions] to [origin] (every origin when null), adding to
  /// what that origin already had.
  Future<void> grantPermissions(List<String> permissions, {String? origin});

  /// Revokes every permission granted so far, the initial ones included.
  Future<void> clearPermissions();

  /// The service workers running for this context's pages. Only Chromium
  /// reports them, as upstream; the list stays empty on the other engines.
  List<CoreWorker> get serviceWorkers;

  /// Adds [source] to the scripts every new document of every page of this
  /// context runs before any of its own. See
  /// [CoreBrowserContextBindings.addInitScript].
  Future<CoreInitScript> addInitScript(String source);

  /// Exposes [name] as a function on every page of this context. See
  /// [CoreBrowserContextBindings.exposeBinding].
  Future<void> exposeBinding(String name, CoreBindingCallback callback,
      {bool noGlobal});

  /// Functions exposed on this context.
  Map<String, CoreBinding> get contextBindings;

  /// Intercepts the requests of every page of this context, present and
  /// future. See [CoreBrowserContextBindings.route].
  Future<void> route(Object pattern, void Function(CoreRoute) handler);

  /// Drops the context handlers registered for [pattern], or only [handler]
  /// among them when given.
  Future<void> unroute(Object pattern, {void Function(CoreRoute)? handler});

  /// Drops every context handler.
  Future<void> unrouteAll();

  /// The engine this context belongs to: `chromium`, `firefox` or `webkit`.
  String get engineName;

  /// Whether this is the profile's own context of a persistent launch.
  bool get isPersistent;

  /// Deterministic time for every page of this context.
  CoreClock get clock;

  /// `routeWebSocket` for every page of this context.
  CoreWebSocketRouteManager get webSocketRoutes;

  /// Every video this context started, finished ones included.
  List<CoreVideo> get videos;

  /// Ends every video of this context and waits for the files to be closed.
  ///
  /// [close] does this itself; it is public because stopping a screencast
  /// needs the page to still be alive, so anything that is about to take the
  /// pages away has to come through here first.
  Future<void> finishVideos();

  /// Disposes this context and every page that belongs to it.
  Future<void> close();
}

/// Shared cookie/storageState plumbing for the engine contexts.
///
/// Each engine supplies raw cookie access; localStorage is gathered by
/// evaluating in the pages this context has opened.
mixin BrowserContextStorage on EventEmitter {
  /// Where the public API layer reports its calls.
  final CoreInstrumentation instrumentation = CoreInstrumentation();

  /// The trace recorder for this context, created on first use so a context
  /// that never traces pays nothing.
  late final CoreTracing tracing = CoreTracing(this as CoreBrowserContext);

  /// The standalone HAR recorder, when `recordHar` asked for one.
  CoreHarRecorder? harRecorder;

  /// Starts the HAR recording this context was configured with.
  ///
  /// Eager and not lazy, unlike [tracing]: the recorder has to be listening
  /// before the context's first request, and by the time anybody asks for it
  /// the first navigation has already happened. Called by each engine right
  /// after it builds the context object.
  void startHarRecordingIfNeeded() {
    final options = (this as CoreBrowserContext).options.recordHar;
    if (options == null || harRecorder != null) return;
    startHarRecording(options);
  }

  /// Starts recording a HAR into `options.path`.
  void startHarRecording(CoreRecordHarOptions options) {
    harRecorder?.dispose();
    harRecorder = CoreHarRecorder.start(this as CoreBrowserContext, options);
  }

  /// Writes the HAR document, if one was being recorded.
  ///
  /// Called from `close` while the pages are still there, for the same reason
  /// [finishVideos] is: a response body still in flight is read over the
  /// protocol, and a closed context cannot answer.
  Future<void> finishHar() async {
    final recorder = harRecorder;
    if (recorder == null) return;
    await recorder.flush();
  }

  CoreBrowserContext get _self => this as CoreBrowserContext;

  /// Pages opened by this context, used to snapshot localStorage per origin.
  final List<CorePage> trackedPages = [];

  /// See [CoreBrowserContext.timeoutSettings].
  final CoreTimeoutSettings timeoutSettings = CoreTimeoutSettings();

  /// See [CoreBrowserContext.serviceWorkers]. Filled by the Chromium driver.
  final List<CoreWorker> serviceWorkers = [];

  // The context options that can change after creation. They start as the
  // options said and the engines read them from here, never from `options`,
  // so a page created after `setOffline(true)` is offline too.

  /// See [CoreBrowserContext.offline].
  late bool offline = _self.options.offline;

  /// See [CoreBrowserContext.geolocation].
  late CoreGeolocation? geolocation = _self.options.geolocation;

  /// See [CoreBrowserContext.extraHTTPHeaders].
  late Map<String, String> extraHTTPHeaders = {
    ...?_self.options.extraHTTPHeaders
  };

  /// See [CoreBrowserContext.httpCredentials].
  late CoreHttpCredentials? httpCredentials = _self.options.httpCredentials;

  /// See [CoreBrowserContext.grantedPermissions]. The `permissions` option
  /// is the `*` entry, as upstream's `_initialize` grants it.
  late final Map<String, List<String>> grantedPermissions = {
    if (_self.options.permissions?.isNotEmpty ?? false)
      '*': [..._self.options.permissions!],
  };

  // Engine hooks: push the current value of the matching field above to the
  // engine. Each runs against every page the engine applies it to.
  Future<void> doUpdateOffline();
  Future<void> doUpdateGeolocation();
  Future<void> doUpdateExtraHTTPHeaders();
  Future<void> doUpdateHttpCredentials();
  Future<void> doGrantPermissions(String origin, List<String> permissions);
  Future<void> doClearPermissions();

  /// Port of upstream's `setOffline`: the old value comes back if the engine
  /// refuses the new one.
  Future<void> setOffline(bool value) async {
    final old = offline;
    offline = value;
    try {
      await doUpdateOffline();
    } catch (_) {
      offline = old;
      unawaited(doUpdateOffline().catchError((Object _) {}));
      rethrow;
    }
  }

  Future<void> setGeolocation(CoreGeolocation? value) async {
    verifyGeolocation(value);
    geolocation = value;
    await doUpdateGeolocation();
  }

  Future<void> setExtraHTTPHeaders(Map<String, String> headers) async {
    final old = extraHTTPHeaders;
    extraHTTPHeaders = {...headers};
    try {
      await doUpdateExtraHTTPHeaders();
    } catch (_) {
      extraHTTPHeaders = old;
      unawaited(doUpdateExtraHTTPHeaders().catchError((Object _) {}));
      rethrow;
    }
  }

  Future<void> setHTTPCredentials(CoreHttpCredentials? credentials) async {
    httpCredentials = credentials;
    await doUpdateHttpCredentials();
  }

  /// Port of upstream's `grantPermissions`: an origin is normalized to its
  /// `scheme://host:port`, and the new names are added to what it had.
  Future<void> grantPermissions(List<String> permissions,
      {String? origin}) async {
    var resolved = '*';
    if (origin != null) {
      final uri = Uri.parse(origin);
      if (!uri.hasScheme || uri.host.isEmpty) {
        throw ArgumentError.value(origin, 'origin', 'Invalid URL');
      }
      resolved = uri.origin;
    }
    final list =
        <String>{...?grantedPermissions[resolved], ...permissions}.toList();
    await doGrantPermissions(resolved, list);
    grantedPermissions[resolved] = list;
  }

  Future<void> clearPermissions() async {
    grantedPermissions.clear();
    await doClearPermissions();
  }

  /// Origins the pages of this context navigated to, which is where
  /// [collectStorageState] looks for storage once the pages are gone.
  /// Upstream's `_origins`.
  final Set<String> visitedOrigins = <String>{};

  /// Set while a page is being opened only to read or write storage: that
  /// page is nobody's business, so it is not announced.
  bool _creatingStorageStatePage = false;

  /// Every video this context started, closed pages included: `saveAs` has to
  /// work long after the page that was filmed is gone, so the artifact cannot
  /// be dropped with the page.
  final List<CoreVideo> videos = [];

  List<CorePage> get pages => List.unmodifiable(trackedPages);

  /// Page-level events the context re-emits, exactly the set upstream
  /// forwards from `Page` to `BrowserContext`.
  /// The pages [registerPage] adopted, closed ones included.
  static final _registeredPages = Expando<bool>('coreRegisteredPage');

  /// Whether the context adopted [page] and announced it. Before that the
  /// page is upstream's page not yet reported (page.ts#reportAsNew): its
  /// network events reach the context alone, and its frames are not
  /// available to the API.
  static bool isRegisteredPage(CorePage page) => _registeredPages[page] == true;

  static const forwardedPageEvents = <String>[
    'console',
    'pageerror',
    'request',
    'response',
    'requestFinished',
    'requestFailed',
  ];

  /// Adopts [page]: records it, forwards its events, and announces it.
  ///
  /// Every page reaches the context through here — the ones created by
  /// [CoreBrowserContext.newPage] and the ones the page itself opened with
  /// `window.open` — so `context.pages` and the `page` event never disagree.
  /// [opener], when given, is the page that opened [page]; it also gets a
  /// `popup` event, which is what `page.waitForPopup` waits on.
  /// page.ts#_markInitialized with an error: a page that failed to set up,
  /// most often because it closed first (a popup closed right away), is
  /// still reported, with an empty main frame if it never got one, and its
  /// `close` follows, so that whoever waits for it hears both.
  void reportFailedPage(CorePage page, {CorePage? opener}) {
    if (trackedPages.contains(page)) return;
    if ((this as CoreBrowserContext).isClosed) return;
    if (page is CorePageNavigation) {
      (page as CorePageNavigation).frameManager.createDummyMainFrameIfNeeded();
    }
    registerPage(page, opener: opener);
    if (page.isClosed) page.emit('close');
  }

  void registerPage(CorePage page, {CorePage? opener}) {
    if (trackedPages.contains(page)) return;
    page.browserContext = this as CoreBrowserContext;
    page.opener = opener;
    trackedPages.add(page);
    _registeredPages[page] = true;

    for (final event in forwardedPageEvents) {
      page.on(event, (dynamic payload) => emit(event, payload));
    }
    page.once('close', ([dynamic _]) => trackedPages.remove(page));

    // Before anything else can happen to the page: upstream starts the
    // recorder in the target-attached handler, ahead of `Target.resume`, so
    // that the first painted frame is already being captured.
    _startVideoRecording(page);

    // Every origin a main frame commits to is remembered, so storageState
    // can still reach it after the page is gone.
    page.on('frameNavigated', (dynamic frame) {
      if (frame is CoreFrame && frame.parentId == null) _visit(frame.url);
    });

    // Upstream's 'pageclose', 'pageload', frame and 'weberror' context
    // events: the page's own, re-emitted with the page attached where the
    // payload does not already carry it.
    page.once('close', ([dynamic _]) => emit('pageclose', page));
    page.on('load', ([dynamic _]) => emit('pageload', page));
    page.on('frameAttached', (dynamic frame) => emit('frameattached', frame));
    page.on('frameDetached', (dynamic frame) => emit('framedetached', frame));
    page.on('publicFrameNavigated',
        (dynamic frame) => emit('framenavigated', frame));
    page.on('pageerror',
        (dynamic error) => emit('weberror', (page: page, error: error)));

    if (_creatingStorageStatePage) return;

    // The opener sees the popup first: upstream resolves `waitForPopup`
    // before the context's `page` event listeners run.
    if (opener != null) opener.emit('popup', page);
    emit('page', page);
  }

  void _visit(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return;
    }
    visitedOrigins.add(uri.origin);
  }

  /// Downloads in flight or finished, by engine id.
  final downloads = <String, CoreDownload>{};

  /// Announces a download, on the page that started it and on the context.
  ///
  /// A download the engine reports without a page (a `target=_blank` that
  /// turns out to be a file, for instance) still reaches the context, which
  /// is where upstream puts it too.
  void registerDownload(CoreDownload download, {CorePage? page}) {
    downloads[download.uuid] = download;
    page?.emit('download', download);
    emit('download', download);
  }

  /// Starts this page's video, when the context asked for one, and arranges
  /// for it to be finished however the page ends.
  ///
  /// A crash is its own ending: the page is not closed and never will be, so a
  /// recorder waiting for `close` would keep the video open — and
  /// `video.path()` with it — for the rest of the process. Upstream finishes
  /// the artifact on both paths for the same reason.
  void _startVideoRecording(CorePage page) {
    final recording = VideoRecording.maybeStart(page);
    if (recording == null) return;
    videos.add(recording.video);
    void finish([dynamic _]) => unawaited(recording.video.finish());
    page.once('close', finish);
    page.once('crash', finish);
  }

  /// Ends every video of this context and waits for the files to be closed.
  ///
  /// Called before the context is actually torn down, because stopping a
  /// screencast needs the page that is being filmed to still be there.
  Future<void> finishVideos() async {
    if (videos.isEmpty) return;
    await Future.wait([for (final video in videos) video.finish()]);
  }

  /// Announces the context's own closure and releases its streams.
  void notifyClosed() {
    // Before the streams go: the recorder has to drop its listeners and its
    // temporary directory, and it cannot talk to a closed context.
    tracing.dispose();
    // A context that went away without being closed — a crashed browser, a
    // killed process — still wrote whatever it had. `flush` is idempotent, so
    // the ordinary `close` path that already flushed costs nothing here.
    unawaited(finishHar());
    // The browser can also die without anyone closing the context — a crash,
    // a killed process. There is nothing left to await on, but the videos
    // still have to stop resolving into futures nobody will ever complete.
    unawaited(finishVideos());
    emit('close', true);
    (this as EventEmitter).disposeStreams();
  }

  Future<List<Map<String, dynamic>>> cookies([List<String>? urls]);
  Future<void> addCookies(List<Map<String, dynamic>> cookies);
  Future<void> clearCookies();
  Future<CorePage> newPage();

  /// Port of upstream's filtered `clearCookies`: with no filter everything
  /// goes; otherwise the cookies matching every filter given are expired.
  /// Each filter is a [String] compared exactly or a [RegExp].
  Future<void> clearCookiesMatching(
      {Object? name, Object? domain, Object? path}) async {
    if (name == null && domain == null && path == null) {
      await clearCookies();
      return;
    }
    bool matches(Map<String, dynamic> cookie, String field, Object? filter) {
      if (filter == null) return true;
      final value = '${cookie[field] ?? ''}';
      if (filter is RegExp) return filter.hasMatch(value);
      return value == '$filter';
    }

    final expired = [
      for (final cookie in await cookies())
        if (matches(cookie, 'name', name) &&
            matches(cookie, 'domain', domain) &&
            matches(cookie, 'path', path))
          {...normalizeCookie(cookie), 'value': '', 'expires': 0},
    ];
    if (expired.isEmpty) return;
    await addCookies(expired);
  }

  /// A cookie reduced to the fields upstream's `NetworkCookie` has, which is
  /// what [collectStorageState] writes and what every engine's `addCookies`
  /// takes back.
  static Map<String, dynamic> normalizeCookie(Map<String, dynamic> cookie) => {
        'name': cookie['name'],
        'value': cookie['value'],
        'domain': cookie['domain'],
        'path': cookie['path'] ?? '/',
        'expires': (cookie['expires'] as num?) ?? -1,
        'httpOnly': cookie['httpOnly'] ?? false,
        'secure': cookie['secure'] ?? false,
        'sameSite': cookie['sameSite'] ?? 'Lax',
      };

  /// The in-page call of the storage script, bound to this engine's name.
  String _storageCall(String body) => '''async () => {
    const script = ($kStorageScriptSource)(${jsonEncode(_self.engineName)});
    return await $body;
  }''';

  static bool _hasStorage(Map<dynamic, dynamic> storage) =>
      (storage['localStorage'] as List? ?? const []).isNotEmpty ||
      (storage['indexedDB'] as List? ?? const []).isNotEmpty;

  /// Opens a page that answers every request with an empty document, which
  /// is how upstream visits an origin only to touch its storage: the real
  /// site never loads and nothing of it runs.
  Future<CorePage> _storagePage() async {
    _creatingStorageStatePage = true;
    final CorePage page;
    try {
      page = await newPage();
    } finally {
      _creatingStorageStatePage = false;
    }
    await page.route('**/*', (route) {
      route
          .fulfill(
            status: 200,
            headers: const {'content-type': 'text/html'},
            bodyBytes: utf8.encode('<html></html>'),
          )
          .catchError((Object _) {});
    });
    return page;
  }

  /// Port of upstream's `storageState`.
  ///
  /// The live pages are asked first; an origin a page visited but no page is
  /// on any more is reached through a blank page that never loads the site.
  Future<Map<String, dynamic>> collectStorageState(
      {bool indexedDB = false}) async {
    final cookieList = [for (final c in await cookies()) normalizeCookie(c)];
    final origins = <Map<String, dynamic>>[];
    final pending = {...visitedOrigins};
    final collect = _storageCall('script.collect({ indexedDB: $indexedDB })');

    for (final page in trackedPages.toList()) {
      if (page.isClosed) continue;
      final uri = Uri.tryParse(page.mainFrame.url);
      if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
        continue;
      }
      final origin = uri.origin;
      if (!pending.contains(origin)) continue;
      try {
        final storage = await page.evaluate(collect);
        if (storage is Map && _hasStorage(storage)) {
          origins.add({'origin': origin, ...storage.cast<String, dynamic>()});
        }
        pending.remove(origin);
      } catch (_) {
        // A page that cannot answer is retried on the blank page below.
      }
    }

    if (pending.isNotEmpty) {
      final page = await _storagePage();
      try {
        for (final origin in pending) {
          await page.goto(origin);
          final storage = await page.evaluate(collect);
          if (storage is Map && _hasStorage(storage)) {
            origins.add({'origin': origin, ...storage.cast<String, dynamic>()});
          }
        }
      } finally {
        await page.close();
      }
    }
    return {'cookies': cookieList, 'origins': origins};
  }

  /// Port of upstream's `setStorageState`.
  ///
  /// Outside of [initial] (the `storageState` option of `newContext`) this
  /// replaces what the context had: cookies are cleared, and every origin the
  /// context visited is emptied along with the ones [state] fills.
  Future<void> setStorageState(Map<String, dynamic>? state,
      {bool initial = false}) async {
    try {
      if (!initial) await clearCookies();
      final cookieList = (state?['cookies'] as List?)
          ?.map((c) => Map<String, dynamic>.from(c as Map))
          .toList();
      if (cookieList != null && cookieList.isNotEmpty) {
        await addCookies(cookieList);
      }
      final newOrigins = <String, Map<String, dynamic>>{
        for (final entry in (state?['origins'] as List? ?? const []))
          (entry as Map)['origin'] as String: Map<String, dynamic>.from(entry),
      };
      final allOrigins = {...visitedOrigins, ...newOrigins.keys};
      if (allOrigins.isNotEmpty) {
        final page = await _storagePage();
        try {
          for (final origin in allOrigins) {
            await page.goto(origin);
            await page.evaluate(_storageCall(
                'script.restore(${jsonEncode(newOrigins[origin])})'));
          }
        } finally {
          await page.close();
        }
      }
      visitedOrigins
        ..clear()
        ..addAll(newOrigins.keys);
    } catch (error) {
      throw PlaywrightException('Error setting storage state:\n$error');
    }
  }

  /// Transforms 'url' into 'domain', 'path', and 'secure' fields as required by the engines.
  List<Map<String, dynamic>> rewriteCookies(
      List<Map<String, dynamic>> cookies) {
    return cookies.map((c) {
      final copy = Map<String, dynamic>.from(c);
      if (copy['url'] != null) {
        final uri = Uri.parse(copy['url'] as String);
        copy['domain'] = uri.host;
        copy['path'] = uri.path.substring(0, uri.path.lastIndexOf('/') + 1);
        copy['secure'] = uri.scheme == 'https';
        copy.remove('url');
      }
      return copy;
    }).toList();
  }
}

/// Port of upstream's `verifyGeolocation`.
void verifyGeolocation(CoreGeolocation? geolocation) {
  if (geolocation == null) return;
  if (geolocation.longitude < -180 || geolocation.longitude > 180) {
    throw ArgumentError(
        'geolocation.longitude: precondition -180 <= LONGITUDE <= 180 failed.');
  }
  if (geolocation.latitude < -90 || geolocation.latitude > 90) {
    throw ArgumentError(
        'geolocation.latitude: precondition -90 <= LATITUDE <= 90 failed.');
  }
  if (geolocation.accuracy < 0) {
    throw ArgumentError(
        'geolocation.accuracy: precondition 0 <= ACCURACY failed.');
  }
}
