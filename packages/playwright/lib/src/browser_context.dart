import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_core/src/server/chromium/cr_browser.dart';
import 'package:playwright_core/src/server/chromium/cr_page.dart';
import 'package:playwright_core/src/server/core_browser.dart';
import 'package:playwright_core/src/server/core_events.dart' as core_events;
import 'package:playwright_core/src/server/core_page.dart'
    show CoreDownload, CoreFrame, CorePage, CoreWorker, initScriptSource;
import 'package:playwright_core/src/server/core_route.dart' show CoreRoute;
import 'package:playwright_core/src/server/dialog.dart' as core;
import 'package:playwright_isomorphic/playwright_isomorphic.dart'
    show urlMatchesEqual;
import 'package:playwright_protocol/playwright_protocol.dart';
import 'api_request.dart';
import 'binding_source.dart';
import 'browser.dart';
import 'cdp_session.dart';
import 'clock.dart';
import 'console_message.dart';
import 'dialog.dart';
import 'download.dart';
import 'frame.dart';
import 'har.dart';
import 'har_router.dart';
import 'network.dart';
import 'instrumented.dart';
import 'page.dart';
import 'page_error.dart';
import 'route.dart';
import 'timeout_settings.dart';
import 'tracing.dart';
import 'web_socket_route.dart';
import 'waiter.dart';
import 'worker.dart';

/// An uncaught error of a page, as the context reports it: the error and the
/// page it happened in. Upstream's `WebError`.
abstract class WebError {
  /// The page the error was thrown in.
  Page? page();

  /// The error itself.
  PageError error();
}

class WebErrorImpl implements WebError {
  final Page? _page;
  final PageError _error;

  WebErrorImpl(this._page, this._error);

  @override
  Page? page() => _page;

  @override
  PageError error() => _error;

  @override
  String toString() => 'WebError(${_error.message})';
}

/// An isolated browser context.
///
/// A context has its own cookie jar and storage, and its pages report their
/// events here as well as on themselves — so a listener on the context sees
/// what happens in every page it owns, including pages the pages themselves
/// opened.
abstract class BrowserContext {
  /// Create a new page in this context.
  ///
  /// Throws for the context of a page made by [Browser.newPage], which
  /// belongs to that page.
  Future<Page> newPage();

  /// The browser that owns this context, or null for a persistent context,
  /// which has no [Browser] object.
  Browser? browser();

  /// Background pages of Chromium extensions. Always empty: Manifest V3
  /// extensions have none, and upstream returns an empty list too.
  List<Page> backgroundPages();

  /// The service workers running for this context's pages.
  ///
  /// **Chromium only**, as upstream: Firefox and WebKit do not expose
  /// service workers over their protocols, so the list stays empty there.
  List<Worker> serviceWorkers();

  /// Pages opened in this context.
  ///
  /// Includes pages opened by the pages themselves (`window.open`), not only
  /// the ones created through [newPage].
  List<Page> pages();

  /// Whether this context has been closed.
  bool isClosed();

  /// Return all cookies in this context, or only the ones that would be sent
  /// to one of [urls].
  Future<List<Map<String, dynamic>>> cookies([List<String>? urls]);

  /// Add the given cookies to this context.
  Future<void> addCookies(List<Map<String, dynamic>> cookies);

  /// Remove cookies from this context: all of them, or the ones matching
  /// every filter given. Each filter is a [String] compared exactly or a
  /// [RegExp].
  Future<void> clearCookies({Object? name, Object? domain, Object? path});

  /// Capture cookies and per-origin storage as a portable snapshot:
  /// `{cookies: [...], origins: [{origin, localStorage: [...]}]}`.
  ///
  /// The origins are every one a page of this context visited, including
  /// pages already closed. [indexedDB] adds each origin's IndexedDB
  /// databases. [path] also writes the snapshot there as JSON, which is what
  /// `newContext(storageState: path)` reads back.
  Future<Map<String, dynamic>> storageState(
      {String? path, bool indexedDB = false});

  /// Replaces this context's cookies and per-origin storage with
  /// [storageState]: a snapshot map, or the path of a JSON file holding one.
  Future<void> setStorageState(Object storageState);

  /// Grants [permissions] to [origin] (every origin when null), adding to
  /// what it already had. The names each engine knows differ; see
  /// [Browser.newContext].
  Future<void> grantPermissions(List<String> permissions, {String? origin});

  /// Revokes every permission granted so far.
  Future<void> clearPermissions();

  /// Cuts every page of the context off the network, or reconnects it.
  Future<void> setOffline(bool offline);

  /// Changes what `navigator.geolocation` reports; null clears it. Needs the
  /// `geolocation` permission.
  Future<void> setGeolocation(
      ({double latitude, double longitude, double accuracy})? geolocation);

  /// Headers added to every request of every page. A page's own
  /// `setExtraHTTPHeaders` wins over these for the same name.
  Future<void> setExtraHTTPHeaders(Map<String, String> headers);

  /// Changes the HTTP basic auth credentials; null removes them. Browsers
  /// may cache credentials per origin after a successful authentication.
  Future<void> setHTTPCredentials(
      ({String username, String password, String? origin})? httpCredentials);

  /// The timeout of every navigation of every page of this context, unless
  /// the page or the call says otherwise. [Duration.zero] disables it; null
  /// goes back to the default.
  void setDefaultNavigationTimeout(Duration? timeout);

  /// The default timeout of this context's pages, which also applies to
  /// navigations when [setDefaultNavigationTimeout] was not called.
  ///
  /// Locator actions, waits and navigations of every page read it, unless
  /// the page set its own with `page.setDefaultTimeout`.
  void setDefaultTimeout(Duration? timeout);

  /// A raw Chrome DevTools Protocol session on [page] — a [Page], or the main
  /// [Frame] of one. **Chromium only.**
  Future<CDPSession> newCDPSession(Object page);

  /// Answers the requests of this context from the HAR at [har] (a `.har`,
  /// or a `.zip` holding one) instead of the network.
  ///
  /// [url] limits which requests the HAR serves (glob or [RegExp]).
  /// [notFound] is `abort` (default) or `fallback` — pass to the next
  /// handler or to the network — for a request the HAR has no entry for.
  ///
  /// With [update] nothing is served: every request goes to the network and
  /// is recorded into [har], written when the context closes. [updateMode]
  /// (default [HarMode.minimal]) and [updateContent] (default
  /// [HarContent.attach]) shape that recording.
  Future<void> routeFromHAR(String har,
      {Object? url,
      String notFound = 'abort',
      bool update = false,
      HarContent? updateContent,
      HarMode? updateMode});

  /// Run [script] at the start of every document of every page of this
  /// context, before any of the page's own scripts.
  ///
  /// Applies to the pages that already exist and to the ones created later,
  /// popups included. See [Page.addInitScript] for what [arg] carries and for
  /// why the document that is already open is left alone.
  Future<void> addInitScript(String script, {Object? arg});

  /// Expose [callback] as `window.<name>` on every page of this context,
  /// present and future.
  ///
  /// See [Page.exposeFunction]; the only difference is the reach.
  Future<void> exposeFunction(String name, ExposedFunction callback);

  /// Like [exposeFunction], but the callback is also told which page and
  /// frame called it. See [Page.exposeBinding].
  Future<void> exposeBinding(String name, BindingCallback callback);

  /// Intercept the requests of every page of this context, present and
  /// future, whose URL matches [urlPattern].
  ///
  /// See [Page.route] for the matching rules. A page-level handler is always
  /// consulted before a context-level one, whatever the registration order,
  /// which is upstream's order too.
  ///
  /// [times] makes the handler step aside after that many requests: later
  /// ones fall through to the next handler as if it were not there.
  Future<void> route(Object urlPattern, void Function(Route) handler,
      {int? times});

  /// Remove the context handlers registered for [urlPattern], or only
  /// [handler] among them when given.
  Future<void> unroute(Object urlPattern, [void Function(Route)? handler]);

  /// Remove every context handler, the HAR routers included.
  ///
  /// [behavior] decides what happens to handlers still running: `default`
  /// leaves them be, `wait` waits for them to finish, and `ignoreErrors`
  /// swallows whatever they throw from now on.
  Future<void> unrouteAll({String behavior = 'default'});

  /// Intercept the WebSockets every page of this context opens whose URL
  /// matches [urlPattern]. See [Page.routeWebSocket], which this is the
  /// context-wide form of; a page-level handler wins over this one.
  Future<void> routeWebSocket(Object urlPattern, WebSocketRouteHandler handler);

  /// Deterministic time for every page of this context.
  ///
  /// See [Clock]: the same object is reachable as `page.clock`.
  Clock get clock;

  /// Close the context and every page that belongs to it.
  Future<void> close();

  /// An HTTP client that shares this context's cookie jar.
  ///
  /// Cookies stored in the context are sent with the request, and
  /// `Set-Cookie` on the response is written back, so a session established
  /// through the API is visible to the pages and the other way round.
  APIRequestContext get request;

  /// Records a trace of this context that `npx playwright show-trace` opens.
  Tracing get tracing;

  /// Event emitted when a page is opened in this context.
  Stream<Page> get onPage;

  /// Event emitted when the context closes.
  Stream<void> get onClose;

  /// Event emitted when any page in this context logs to the console.
  Stream<ConsoleMessage> get onConsole;

  /// Event emitted when any page in this context raises an uncaught error.
  Stream<PageError> get onPageError;

  /// Event emitted when any page in this context opens a JavaScript dialog.
  ///
  /// Subscribing here suppresses the automatic dismissal, exactly as
  /// subscribing on the page does; see [Page.onDialog].
  Stream<Dialog> get onDialog;

  /// Event emitted when any page in this context starts a download.
  Stream<Download> get onDownload;

  /// Event emitted when any page in this context issues a request.
  Stream<Request> get onRequest;

  /// Event emitted when any page in this context receives a response.
  Stream<Response> get onResponse;

  /// Event emitted when a request in this context finishes successfully.
  Stream<Request> get onRequestFinished;

  /// Event emitted when a request in this context fails.
  Stream<Request> get onRequestFailed;

  /// Event emitted when a service worker starts for this context.
  /// **Chromium only**, as upstream.
  Stream<Worker> get onServiceWorker;

  /// Never fires; see [backgroundPages].
  Stream<Page> get onBackgroundPage;

  /// Event emitted when any page of this context throws an uncaught error,
  /// with the page attached.
  Stream<WebError> get onWebError;

  /// Event emitted when any page of this context closes.
  Stream<Page> get onPageClose;

  /// Event emitted when any page of this context fires `load`.
  Stream<Page> get onPageLoad;

  /// Event emitted when a frame is attached in any page of this context.
  Stream<Frame> get onFrameAttached;

  /// Event emitted when a frame is detached in any page of this context.
  Stream<Frame> get onFrameDetached;

  /// Event emitted when a frame of any page of this context navigates.
  Stream<Frame> get onFrameNavigated;

  /// Wait for a service worker to start for this context (Chromium only).
  Future<Worker> waitForServiceWorker(
      {bool Function(Worker)? predicate, Duration? timeout});

  /// Wait for a page to be opened in this context.
  ///
  /// Start the wait before the action that opens the page, then await both.
  Future<Page> waitForPage({bool Function(Page)? predicate, Duration? timeout});

  /// Wait for a console message from any page in this context.
  Future<ConsoleMessage> waitForConsoleMessage(
      {bool Function(ConsoleMessage)? predicate, Duration? timeout});

  /// Wait for the next occurrence of a context event.
  Future<T> waitForEvent<T>(String event, {Duration? timeout});
}

/// Public wrappers keyed by the core context, so the same context always
/// yields the same [BrowserContext] object.
final Expando<BrowserContextImpl> _contextWrappers =
    Expando<BrowserContextImpl>('playwright.browserContext');

class BrowserContextImpl implements BrowserContext {
  final CoreBrowserContext _coreContext;

  BrowserContextImpl(this._coreContext);

  /// The single wrapper for [coreContext], created on first use.
  factory BrowserContextImpl.forCore(CoreBrowserContext coreContext) =>
      _contextWrappers[coreContext] ??= BrowserContextImpl(coreContext);

  /// The engine-level context this wraps.
  CoreBrowserContext get coreContext => _coreContext;

  /// The page made by [Browser.newPage] that owns this context.
  Page? _ownerPage;

  /// Ties this context to [page], the way upstream's `browser.newPage` does:
  /// the context closes with the page and refuses further pages.
  void markOwnedBy(Page page) {
    _ownerPage = page;
    corePageOf(page).once('close', ([dynamic _]) {
      close().catchError((Object _) {});
    });
  }

  @override
  Future<Page> newPage() {
    if (_ownerPage != null) {
      return Future.error(
          PlaywrightException('Please use browser.newContext()'));
    }
    return instrumentedOnContext(
      instrumentation: _coreContext.instrumentation,
      type: 'BrowserContext',
      method: 'newPage',
      body: () async {
        final corePage = await _coreContext.newPage();
        return PageImpl.forCore(corePage);
      },
    );
  }

  @override
  Browser? browser() {
    final browser = _coreContext.browser;
    // A persistent context has no Browser object upstream, and its default
    // context is the only one of its browser.
    if (_coreContext.isPersistent) return null;
    return BrowserImpl(browser);
  }

  @override
  List<Page> backgroundPages() => const [];

  @override
  List<Worker> serviceWorkers() =>
      _coreContext.serviceWorkers.map(WorkerImpl.forCore).toList();

  @override
  List<Page> pages() => _coreContext.pages.map(PageImpl.forCore).toList();

  @override
  bool isClosed() => _coreContext.isClosed;

  @override
  Future<List<Map<String, dynamic>>> cookies([List<String>? urls]) =>
      instrumentedOnContext(
        instrumentation: _coreContext.instrumentation,
        type: 'BrowserContext',
        method: 'cookies',
        body: () async =>
            filterCookies(await _coreContext.cookies(urls), urls ?? const []),
      );

  /// Port of upstream's `network.filterCookies`: the cookies a request to
  /// one of [urls] would carry. No URL means every cookie.
  static List<Map<String, dynamic>> filterCookies(
      List<Map<String, dynamic>> cookies, List<String> urls) {
    if (urls.isEmpty) return cookies;
    final parsed = urls.map(Uri.parse).toList();
    bool isLocal(String host) =>
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '[::1]';
    return cookies.where((cookie) {
      for (final url in parsed) {
        var domain = '${cookie['domain'] ?? ''}';
        if (!domain.startsWith('.')) domain = '.$domain';
        if (!'.${url.host}'.endsWith(domain)) continue;
        final path = '${cookie['path'] ?? '/'}';
        final urlPath = url.path.isEmpty ? '/' : url.path;
        if (!urlPath.startsWith(path)) continue;
        if (url.scheme != 'https' &&
            !isLocal(url.host) &&
            cookie['secure'] == true) {
          continue;
        }
        return true;
      }
      return false;
    }).toList();
  }

  @override
  Future<void> addCookies(List<Map<String, dynamic>> cookies) =>
      instrumentedOnContext(
        instrumentation: _coreContext.instrumentation,
        type: 'BrowserContext',
        method: 'addCookies',
        body: () => _coreContext.addCookies(cookies),
      );

  @override
  Future<void> clearCookies({Object? name, Object? domain, Object? path}) =>
      instrumentedOnContext(
        instrumentation: _coreContext.instrumentation,
        type: 'BrowserContext',
        method: 'clearCookies',
        body: () => _coreContext.clearCookiesMatching(
            name: name, domain: domain, path: path),
      );

  @override
  Future<Map<String, dynamic>> storageState(
          {String? path, bool indexedDB = false}) =>
      instrumentedOnContext(
        instrumentation: _coreContext.instrumentation,
        type: 'BrowserContext',
        method: 'storageState',
        body: () async {
          final state = await _coreContext.storageState(indexedDB: indexedDB);
          if (path != null) {
            final file = File(path);
            await file.parent.create(recursive: true);
            await file.writeAsString(
                const JsonEncoder.withIndent('  ').convert(state));
          }
          return state;
        },
      );

  @override
  Future<void> setStorageState(Object storageState) => instrumentedOnContext(
        instrumentation: _coreContext.instrumentation,
        type: 'BrowserContext',
        method: 'setStorageState',
        body: () async =>
            _coreContext.setStorageState(await loadStorageState(storageState)),
      );

  @override
  Future<void> grantPermissions(List<String> permissions, {String? origin}) =>
      _coreContext.grantPermissions(permissions, origin: origin);

  @override
  Future<void> clearPermissions() => _coreContext.clearPermissions();

  @override
  Future<void> setOffline(bool offline) => _coreContext.setOffline(offline);

  @override
  Future<void> setGeolocation(
          ({
            double latitude,
            double longitude,
            double accuracy
          })? geolocation) =>
      _coreContext.setGeolocation(geolocation);

  @override
  Future<void> setExtraHTTPHeaders(Map<String, String> headers) =>
      _coreContext.setExtraHTTPHeaders(headers);

  @override
  Future<void> setHTTPCredentials(
          ({
            String username,
            String password,
            String? origin
          })? httpCredentials) =>
      _coreContext.setHTTPCredentials(httpCredentials);

  @override
  void setDefaultNavigationTimeout(Duration? timeout) {
    // The page layer reads the public settings; the core keeps its own copy
    // for the waits the engines run without a caller-supplied timeout.
    timeoutSettingsForContext(_coreContext)
        .setDefaultNavigationTimeout(timeout);
    _coreContext.timeoutSettings.setDefaultNavigationTimeout(timeout);
  }

  @override
  void setDefaultTimeout(Duration? timeout) {
    timeoutSettingsForContext(_coreContext).setDefaultTimeout(timeout);
    _coreContext.timeoutSettings.setDefaultTimeout(timeout);
  }

  @override
  Future<CDPSession> newCDPSession(Object page) async {
    final browser = _coreContext.browser;
    if (browser is! CrBrowser) {
      throw PlaywrightException('CDP session is only available in Chromium');
    }
    final CorePage corePage;
    if (page is Page) {
      corePage = corePageOf(page);
    } else if (page is FrameImpl) {
      if (page.coreFrame.parentFrame != null) {
        throw PlaywrightException('This frame does not have a separate CDP '
            "session, it is a part of the parent frame's session");
      }
      corePage = page.coreFrame.page;
    } else {
      throw ArgumentError('page: expected Page or Frame');
    }
    return CDPSessionImpl(
        browser, await browser.newCDPSession(corePage as CrPage));
  }

  final _harRouters = <HarRouter>[];

  @override
  Future<void> routeFromHAR(String har,
      {Object? url,
      String notFound = 'abort',
      bool update = false,
      HarContent? updateContent,
      HarMode? updateMode}) async {
    if (update) {
      // Upstream's `_recordIntoHAR`: nothing is served, everything is
      // recorded, and the file is written when the context closes.
      await tracing.startHar(har,
          mode: updateMode ?? HarMode.minimal,
          content: updateContent ?? HarContent.attach,
          urlFilter: url);
      return;
    }
    final router = await HarRouter.open(har, notFound: notFound, url: url);
    _harRouters.add(router);
    await router.install((pattern, handler) => route(pattern, handler));
  }

  @override
  Future<void> addInitScript(String script, {Object? arg}) async {
    await _coreContext.addInitScript(initScriptSource(script, arg: arg));
  }

  @override
  Future<void> exposeFunction(String name, ExposedFunction callback) =>
      withApiName(() => _coreContext.exposeBinding(
          name, (source, args) => callback(args),
          noGlobal: false));

  @override
  Future<void> exposeBinding(String name, BindingCallback callback) =>
      withApiName(() => _coreContext.exposeBinding(
          name, adaptBindingCallback(callback),
          noGlobal: false));

  /// Handlers still running, so `unrouteAll(behavior:)` can wait for them
  /// or silence them.
  final _inFlight = <Future<void>>{};
  bool _ignoreHandlerErrors = false;

  @override
  Future<void> route(Object urlPattern, void Function(Route) handler,
      {int? times}) {
    var handled = 0;
    late final void Function(CoreRoute) wrapper;
    wrapper = (coreRoute) {
      final route = RouteImpl(coreRoute);
      if (times != null && handled >= times) {
        // Expired while this request was on its way: as if unregistered.
        route.fallback();
        return;
      }
      // client/network.ts#RouteHandler.willExpire: the last use unregisters
      // the handler, once it is done, so its route still answers.
      final expiring = times != null && ++handled >= times;
      if (expiring) {
        _routeWrappers.removeWhere((entry) => identical(entry.core, wrapper));
      }
      void update() {
        if (expiring) {
          _coreContext.unroute(urlPattern, handler: wrapper).ignore();
        }
      }

      final Object? result = (handler as dynamic)(route);
      if (result is Future) {
        late final Future<void> tracked;
        tracked = result.then<void>((_) {}).catchError((Object error) {
          if (!_ignoreHandlerErrors) throw error;
        }).whenComplete(() {
          _inFlight.remove(tracked);
          update();
        });
        _inFlight.add(tracked);
      } else {
        update();
      }
    };
    _routeWrappers.add((pattern: urlPattern, handler: handler, core: wrapper));
    return _coreContext.route(urlPattern, wrapper);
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
      _routeWrappers
          .removeWhere((entry) => urlMatchesEqual(entry.pattern, urlPattern));
      await _coreContext.unroute(urlPattern);
      return;
    }
    final removed = _routeWrappers
        .where((entry) =>
            identical(entry.handler, handler) &&
            urlMatchesEqual(entry.pattern, urlPattern))
        .toList();
    for (final entry in removed) {
      _routeWrappers.remove(entry);
      await _coreContext.unroute(urlPattern, handler: entry.core);
    }
  }

  @override
  Future<void> unrouteAll({String behavior = 'default'}) async {
    if (behavior != 'default' &&
        behavior != 'wait' &&
        behavior != 'ignoreErrors') {
      throw ArgumentError.value(
          behavior, 'behavior', 'Expected "default", "wait" or "ignoreErrors"');
    }
    await _coreContext.unrouteAll();
    _harRouters.clear();
    if (behavior == 'wait') {
      await Future.wait(_inFlight
          .toList()
          .map((running) => running.catchError((Object _) {})));
    } else if (behavior == 'ignoreErrors') {
      _ignoreHandlerErrors = true;
    }
  }

  @override
  Future<void> routeWebSocket(
          Object urlPattern, WebSocketRouteHandler handler) =>
      _coreContext.webSocketRoutes
          .route(urlPattern, (route) => handler(WebSocketRouteImpl(route)));

  late final Clock _clock = ClockImpl(_coreContext.clock);

  @override
  Clock get clock => _clock;

  @override
  Future<void> close() => instrumentedOnContext(
        instrumentation: _coreContext.instrumentation,
        type: 'BrowserContext',
        method: 'close',
        body: () => _coreContext.close(),
      );

  @override
  late final Tracing tracing = TracingImpl(_coreContext);

  late final APIRequestContext _request = APIRequestContextImpl(
    cookieOwner: this,
    // Live, so `setExtraHTTPHeaders`/`setHTTPCredentials` reach the API
    // client too, as they do upstream.
    baseURLProvider: () => _coreContext.options.baseURL,
    extraHTTPHeadersProvider: () => _coreContext.extraHTTPHeaders,
    httpCredentialsProvider: () {
      final credentials = _coreContext.httpCredentials;
      return credentials == null
          ? null
          : (
              username: credentials.username,
              password: credentials.password,
              origin: credentials.origin,
              send: null,
            );
    },
    ignoreHTTPSErrors: _coreContext.options.ignoreHTTPSErrors,
    userAgent: _coreContext.options.userAgent,
  );

  @override
  APIRequestContext get request => _request;

  @override
  Stream<Page> get onPage =>
      _coreContext.stream<CorePage>('page').map(PageImpl.forCore);

  @override
  Stream<void> get onClose => _coreContext.stream<void>('close');

  @override
  Stream<ConsoleMessage> get onConsole => _coreContext
      .stream<core_events.CoreConsoleMessage>('console')
      .map((message) => ConsoleMessageImpl(message));

  @override
  Stream<PageError> get onPageError => _coreContext
      .stream<core_events.CorePageError>('pageerror')
      .map((error) => PageErrorImpl(error));

  @override
  Stream<Dialog> get onDialog => _coreContext
      .stream<core.Dialog>('dialog')
      .map((coreDialog) => DialogImpl(coreDialog));

  @override
  Stream<Download> get onDownload =>
      _coreContext.stream<CoreDownload>('download').map(DownloadImpl.new);

  @override
  Stream<Request> get onRequest =>
      _coreContext.stream('request').map((r) => RequestImpl(r));

  @override
  Stream<Response> get onResponse =>
      _coreContext.stream('response').map((r) => ResponseImpl(r));

  @override
  Stream<Request> get onRequestFinished =>
      _coreContext.stream('requestFinished').map((r) => RequestImpl(r));

  @override
  Stream<Request> get onRequestFailed =>
      _coreContext.stream('requestFailed').map((r) => RequestImpl(r));

  @override
  Stream<Worker> get onServiceWorker => _coreContext
      .stream<CoreWorker>('serviceworker', sync: true)
      .map(WorkerImpl.forCore);

  @override
  Stream<Page> get onBackgroundPage => const Stream.empty();

  @override
  Stream<WebError> get onWebError => _coreContext
      .stream<({CorePage page, Object? error})>('weberror')
      .map((event) => WebErrorImpl(PageImpl.forCore(event.page),
          PageErrorImpl(event.error as core_events.CorePageError)));

  @override
  Stream<Page> get onPageClose =>
      _coreContext.stream<CorePage>('pageclose').map(PageImpl.forCore);

  @override
  Stream<Page> get onPageLoad =>
      _coreContext.stream<CorePage>('pageload').map(PageImpl.forCore);

  Frame _frame(CoreFrame frame) =>
      FrameImpl(frame, PageImpl.forCore(frame.page));

  @override
  Stream<Frame> get onFrameAttached =>
      _coreContext.stream<CoreFrame>('frameattached').map(_frame);

  @override
  Stream<Frame> get onFrameDetached =>
      _coreContext.stream<CoreFrame>('framedetached').map(_frame);

  @override
  Stream<Frame> get onFrameNavigated =>
      _coreContext.stream<CoreFrame>('framenavigated').map(_frame);

  @override
  Future<Worker> waitForServiceWorker(
          {bool Function(Worker)? predicate, Duration? timeout}) =>
      waitForStreamEvent(
        'serviceworker',
        onServiceWorker,
        predicate: predicate,
        timeout: timeoutSettingsForContext(_coreContext).timeout(timeout),
        abortOn: _contextAborts,
      );

  /// A context-scoped wait gives up when the context closes; unlike a page,
  /// a context has no crash of its own.
  List<WaitAbort> get _contextAborts => [
        (
          stream: onClose,
          error: () => TargetClosedException('Browser context closed'),
        ),
      ];

  @override
  Future<Page> waitForPage(
          {bool Function(Page)? predicate, Duration? timeout}) =>
      waitForStreamEvent(
        'page',
        onPage,
        predicate: predicate,
        timeout: timeoutSettingsForContext(_coreContext).timeout(timeout),
        abortOn: _contextAborts,
      );

  @override
  Future<ConsoleMessage> waitForConsoleMessage(
          {bool Function(ConsoleMessage)? predicate, Duration? timeout}) =>
      waitForStreamEvent(
        'console',
        onConsole,
        predicate: predicate,
        timeout: timeoutSettingsForContext(_coreContext).timeout(timeout),
        abortOn: _contextAborts,
      );

  @override
  Future<T> waitForEvent<T>(String event, {Duration? timeout}) {
    // These events carry public objects; the core would hand back its own.
    final Stream<Object?>? public = switch (event) {
      'page' => onPage,
      'console' => onConsole,
      'pageerror' => onPageError,
      'download' => onDownload,
      'request' => onRequest,
      'response' => onResponse,
      'requestfinished' => onRequestFinished,
      'requestfailed' => onRequestFailed,
      'serviceworker' => onServiceWorker,
      'weberror' => onWebError,
      'dialog' => onDialog,
      _ => null,
    };
    if (public == null) {
      return _coreContext.waitForEvent<T>(event, timeout: timeout);
    }
    return waitForStreamEvent<T>(event, public.cast<T>(),
        timeout: timeoutSettingsForContext(_coreContext).timeout(timeout));
  }
}
