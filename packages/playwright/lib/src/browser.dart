import 'dart:async';
import 'dart:io';

import 'package:playwright_core/src/server/chromium/cr_browser.dart';
import 'package:playwright_core/src/server/core_browser.dart';
import 'package:playwright_core/src/server/launch_options.dart';
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;
import 'api_request.dart' show loadStorageState;
import 'browser_context.dart';
import 'browser_type.dart' show BrowserType, ProxySettings;
import 'cdp_session.dart';
import 'har.dart';
import 'page.dart';
import 'video.dart';

/// A browser instance.
abstract class Browser {
  /// Create a new browser context.
  ///
  /// [viewport] sets the page viewport size, 1280x720 unless given;
  /// `viewport: null` turns the emulation off, so the page takes the size of
  /// the browser window. [userAgent] overrides the browser user agent for
  /// every page in the context.
  ///
  /// [acceptDownloads] decides whether downloads are written to disk at all;
  /// with it off the engines refuse them. [downloadsPath] is where they land,
  /// defaulting to a temporary directory removed when the browser closes.
  ///
  /// [locale] is a BCP 47 tag driving `navigator.language`, `Accept-Language`
  /// and locale-dependent formatting. [timezoneId] is an IANA zone; an
  /// unknown one is rejected with `Invalid timezone ID`.
  ///
  /// [colorScheme] (`light`, `dark`, `no-preference`), [reducedMotion]
  /// (`reduce`, `no-preference`) and [forcedColors] (`active`, `none`) drive
  /// the matching media queries.
  ///
  /// [deviceScaleFactor], [isMobile] and [hasTouch] emulate a device;
  /// [deviceScaleFactor] and [isMobile] need a [viewport], and [hasTouch] is
  /// what [Page.tap] needs: without it the tap throws, as the engines would
  /// discard the touch event. [screen] sets `window.screen`, which is the
  /// viewport unless given. The `devices` map has ready-made combinations.
  ///
  /// [offline] cuts the pages off the network. [extraHTTPHeaders] are added
  /// to every request. [httpCredentials] answers HTTP basic auth challenges.
  ///
  /// [proxy] routes this context alone, overriding any proxy the browser was
  /// launched with. All three engines take one per context.
  ///
  /// [baseURL] is resolved against every relative URL: `page.goto('/login')`,
  /// and an unanchored glob in [Page.route], [Page.unroute] and
  /// [Page.waitForURL].
  ///
  /// [recordVideo] films every page of the context into a directory. The file
  /// of a page is only complete once that page closes, so read it through
  /// [Page.video]; see [RecordVideoOptions].
  ///
  /// [recordHar] records every request of the context into a HAR document,
  /// written when the context closes; see [RecordHarOptions].
  ///
  /// [geolocation] sets what `navigator.geolocation` reports; it also needs
  /// `geolocation` in [permissions]. The permission names each engine knows
  /// differ a lot — Chromium seventeen, WebKit six, Firefox five — and asking
  /// for one an engine does not have throws rather than passing silently.
  ///
  /// [storageState] starts the context with the cookies and per-origin
  /// storage (`localStorage`, and IndexedDB when it was captured) of a
  /// [BrowserContext.storageState] snapshot: the map itself, or the path of
  /// the JSON file it was saved to.
  ///
  /// [ignoreHTTPSErrors] accepts invalid TLS certificates (self-signed,
  /// expired, wrong host) on every page of the context.
  ///
  /// [serviceWorkers] is `allow` (the default) or `block`; with `block`
  /// `navigator.serviceWorker.register` does nothing, so no page of the
  /// context ever runs a service worker — useful with [BrowserContext.route]
  /// and `routeFromHAR`, which a service worker would bypass.
  Future<BrowserContext> newContext({
    ({int width, int height})? viewport,
    ({int width, int height})? screen,
    String? userAgent,
    bool acceptDownloads,
    String? downloadsPath,
    String? locale,
    String? timezoneId,
    String? colorScheme,
    String? reducedMotion,
    String? forcedColors,
    double? deviceScaleFactor,
    bool isMobile,
    bool hasTouch,
    bool offline,
    Map<String, String>? extraHTTPHeaders,
    ({String username, String password, String? origin})? httpCredentials,
    ({double latitude, double longitude, double accuracy})? geolocation,
    List<String>? permissions,
    ProxySettings? proxy,
    String? baseURL,
    RecordVideoOptions? recordVideo,
    RecordHarOptions? recordHar,
    Object? storageState,
    bool ignoreHTTPSErrors,
    String? serviceWorkers,
  });

  /// Creates a page in a new context of its own, which closes with it.
  ///
  /// A convenience for scripts that need one page and no context of their
  /// own; the options are [newContext]'s. Calling `newPage` on the context
  /// of such a page throws, as upstream does: it belongs to the page.
  Future<Page> newPage({
    ({int width, int height})? viewport,
    ({int width, int height})? screen,
    String? userAgent,
    bool acceptDownloads,
    String? downloadsPath,
    String? locale,
    String? timezoneId,
    String? colorScheme,
    String? reducedMotion,
    String? forcedColors,
    double? deviceScaleFactor,
    bool isMobile,
    bool hasTouch,
    bool offline,
    Map<String, String>? extraHTTPHeaders,
    ({String username, String password, String? origin})? httpCredentials,
    ({double latitude, double longitude, double accuracy})? geolocation,
    List<String>? permissions,
    ProxySettings? proxy,
    String? baseURL,
    RecordVideoOptions? recordVideo,
    RecordHarOptions? recordHar,
    Object? storageState,
    bool ignoreHTTPSErrors,
    String? serviceWorkers,
  });

  /// The [BrowserType] that launched this browser.
  BrowserType browserType();

  /// Event emitted when a context is created through [newContext] or
  /// [newPage].
  Stream<BrowserContext> get onContext;

  /// Starts a Chromium performance trace — the `chrome://tracing` /
  /// DevTools Performance kind, not a Playwright trace — of [page] alone or
  /// of the whole browser. [path] is where [stopTracing] writes it.
  /// [categories] replaces the default trace categories, and [screenshots]
  /// adds the screenshot one.
  ///
  /// **Chromium only**; the other engines throw
  /// `Tracing is only available in Chromium`, as upstream.
  Future<void> startTracing(
      {Page? page,
      String? path,
      bool screenshots = false,
      List<String>? categories});

  /// Stops the trace [startTracing] began and returns its JSON bytes,
  /// writing them to the `path` given there too.
  Future<List<int>> stopTracing();

  /// A raw CDP session on the browser target. **Chromium only.**
  Future<CDPSession> newBrowserCDPSession();

  /// Currently open browser contexts.
  List<BrowserContext> contexts();

  /// Whether the browser connection is still open.
  bool isConnected();

  /// Event emitted when the browser disconnects.
  Stream<void> get onDisconnected;

  /// Close the browser.
  Future<void> close();

  /// Browser version.
  Future<String> version();
}

/// Public wrappers keyed by the core browser, so the same browser always
/// yields the same [Browser] object.
final Expando<BrowserImpl> _browserWrappers =
    Expando<BrowserImpl>('playwright.browser');

class BrowserImpl implements Browser {
  final CoreBrowser _coreBrowser;
  BrowserType? _browserType;
  String? _tracingPath;
  final _contextCreated =
      StreamController<BrowserContext>.broadcast(sync: true);

  BrowserImpl._(this._coreBrowser, this._browserType);

  /// The single wrapper for [coreBrowser], created on first use.
  factory BrowserImpl(CoreBrowser coreBrowser, [BrowserType? browserType]) {
    final existing = _browserWrappers[coreBrowser];
    if (existing != null) {
      existing._browserType ??= browserType;
      return existing;
    }
    return _browserWrappers[coreBrowser] =
        BrowserImpl._(coreBrowser, browserType);
  }

  /// The engine-level browser this wraps.
  CoreBrowser get coreBrowser => _coreBrowser;

  @override
  BrowserType browserType() {
    final type = _browserType;
    if (type == null) {
      throw StateError('This browser was not launched through a BrowserType');
    }
    return type;
  }

  @override
  Stream<BrowserContext> get onContext => _contextCreated.stream;

  @override
  Future<Page> newPage({
    ({int width, int height})? viewport = defaultViewport,
    ({int width, int height})? screen,
    String? userAgent,
    bool acceptDownloads = true,
    String? downloadsPath,
    String? locale,
    String? timezoneId,
    String? colorScheme,
    String? reducedMotion,
    String? forcedColors,
    double? deviceScaleFactor,
    bool isMobile = false,
    bool hasTouch = false,
    bool offline = false,
    Map<String, String>? extraHTTPHeaders,
    ({String username, String password, String? origin})? httpCredentials,
    ({double latitude, double longitude, double accuracy})? geolocation,
    List<String>? permissions,
    ProxySettings? proxy,
    String? baseURL,
    RecordVideoOptions? recordVideo,
    RecordHarOptions? recordHar,
    Object? storageState,
    bool ignoreHTTPSErrors = false,
    String? serviceWorkers,
  }) async {
    final context = await newContext(
      viewport: viewport,
      screen: screen,
      userAgent: userAgent,
      acceptDownloads: acceptDownloads,
      downloadsPath: downloadsPath,
      locale: locale,
      timezoneId: timezoneId,
      colorScheme: colorScheme,
      reducedMotion: reducedMotion,
      forcedColors: forcedColors,
      deviceScaleFactor: deviceScaleFactor,
      isMobile: isMobile,
      hasTouch: hasTouch,
      offline: offline,
      extraHTTPHeaders: extraHTTPHeaders,
      httpCredentials: httpCredentials,
      geolocation: geolocation,
      permissions: permissions,
      proxy: proxy,
      baseURL: baseURL,
      recordVideo: recordVideo,
      recordHar: recordHar,
      storageState: storageState,
      ignoreHTTPSErrors: ignoreHTTPSErrors,
      serviceWorkers: serviceWorkers,
    ) as BrowserContextImpl;
    try {
      final page = await context.newPage();
      context.markOwnedBy(page);
      return page;
    } catch (_) {
      await context.close();
      rethrow;
    }
  }

  @override
  Future<BrowserContext> newContext({
    ({int width, int height})? viewport = defaultViewport,
    ({int width, int height})? screen,
    String? userAgent,
    bool acceptDownloads = true,
    String? downloadsPath,
    String? locale,
    String? timezoneId,
    String? colorScheme,
    String? reducedMotion,
    String? forcedColors,
    double? deviceScaleFactor,
    bool isMobile = false,
    bool hasTouch = false,
    bool offline = false,
    Map<String, String>? extraHTTPHeaders,
    ({String username, String password, String? origin})? httpCredentials,
    ({double latitude, double longitude, double accuracy})? geolocation,
    List<String>? permissions,
    ProxySettings? proxy,
    String? baseURL,
    RecordVideoOptions? recordVideo,
    RecordHarOptions? recordHar,
    Object? storageState,
    bool ignoreHTTPSErrors = false,
    String? serviceWorkers,
  }) async {
    validateViewportOptions(viewport, deviceScaleFactor, isMobile);
    final initialState = await loadStorageState(storageState);
    final coreContext = await _coreBrowser.createBrowserContext(
        options: CoreContextOptions(
      viewport: viewport,
      screen: screen,
      userAgent: userAgent,
      acceptDownloads: acceptDownloads,
      downloadsPath: downloadsPath,
      locale: locale,
      timezoneId: timezoneId,
      colorScheme: colorScheme,
      reducedMotion: reducedMotion,
      forcedColors: forcedColors,
      deviceScaleFactor: deviceScaleFactor,
      isMobile: isMobile,
      hasTouch: hasTouch,
      offline: offline,
      extraHTTPHeaders: extraHTTPHeaders,
      httpCredentials: httpCredentials,
      geolocation: geolocation,
      permissions: permissions,
      proxy: proxy == null
          ? null
          : CoreProxySettings(
              server: proxy.server,
              bypass: proxy.bypass,
              username: proxy.username,
              password: proxy.password,
            ),
      baseURL: baseURL,
      recordVideo: recordVideo?.toCore(),
      recordHar: recordHar?.toCore(),
      storageState: initialState,
      ignoreHTTPSErrors: ignoreHTTPSErrors,
      serviceWorkers: serviceWorkers,
    ));
    await applyServiceWorkerPolicy(coreContext);
    if (initialState != null) {
      try {
        await coreContext.setStorageState(initialState, initial: true);
      } catch (_) {
        await coreContext.close();
        rethrow;
      }
    }
    final context = BrowserContextImpl.forCore(coreContext);
    _contextCreated.add(context);
    return context;
  }

  @override
  Future<void> startTracing(
      {Page? page,
      String? path,
      bool screenshots = false,
      List<String>? categories}) async {
    await _coreBrowser.startTracing(
      page: page == null ? null : corePageOf(page),
      screenshots: screenshots,
      categories: categories,
    );
    _tracingPath = path;
  }

  @override
  Future<List<int>> stopTracing() async {
    final bytes = await _coreBrowser.stopTracing();
    final path = _tracingPath;
    _tracingPath = null;
    if (path != null) {
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }
    return bytes;
  }

  @override
  Future<CDPSession> newBrowserCDPSession() async {
    final browser = _coreBrowser;
    if (browser is! CrBrowser) {
      throw PlaywrightException('CDP session is only available in Chromium');
    }
    return CDPSessionImpl(browser, await browser.newBrowserCDPSession());
  }

  @override
  List<BrowserContext> contexts() =>
      _coreBrowser.contexts.map(BrowserContextImpl.forCore).toList();

  @override
  bool isConnected() => _coreBrowser.isConnected;

  @override
  Stream<void> get onDisconnected => _coreBrowser.stream<void>('disconnected');

  @override
  Future<void> close() => _coreBrowser.close();

  @override
  Future<String> version() => _coreBrowser.version();
}

/// Upstream's `serviceWorkers: 'block'`: an init script that turns
/// `navigator.serviceWorker.register` into a no-op that only warns.
Future<void> applyServiceWorkerPolicy(CoreBrowserContext context) async {
  final policy = context.options.serviceWorkers;
  if (policy == null || policy == 'allow') return;
  if (policy != 'block') {
    throw ArgumentError.value(
        policy, 'serviceWorkers', 'Expected "allow" or "block"');
  }
  await context.addInitScript('''
if (navigator.serviceWorker) navigator.serviceWorker.register = async () => { console.warn('Service Worker registration blocked by Playwright'); };
''');
}

/// The viewport a context gets when `viewport` is not given: upstream's
/// `validateBrowserContextOptions` default.
const ({int width, int height}) defaultViewport = (width: 1280, height: 720);

/// Upstream's checks for a context created with `viewport: null`
/// (`noDefaultViewport`): without a viewport there is nothing to scale or to
/// lay out as a phone.
void validateViewportOptions(({int width, int height})? viewport,
    double? deviceScaleFactor, bool isMobile) {
  if (viewport != null) return;
  if (deviceScaleFactor != null) {
    throw ArgumentError(
        '"deviceScaleFactor" option is not supported with null "viewport"');
  }
  if (isMobile) {
    throw ArgumentError(
        '"isMobile" option is not supported with null "viewport"');
  }
}
