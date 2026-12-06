import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright_protocol/playwright_protocol.dart';
import '../core_browser.dart';
import '../core_page.dart';
import 'cr_connection.dart';
import 'cr_page.dart';
import 'cr_service_worker.dart';

/// Represents a Chromium browser instance.
class CrBrowser extends EventEmitter implements CoreBrowser {
  @override
  String get name => 'chromium';

  @override
  final CRConnection connection;
  final Process? process;
  final String? _tempUserDataDir;
  final _contexts = <CrBrowserContext>[];

  bool _isClosed = false;

  /// Pages by CDP target id, so a popup can find the page that opened it.
  final _pagesByTarget = <String, CrPage>{};

  /// One completer per target id, completed once the page is fully adopted
  /// (attached, initialized, emulation applied and registered on a context).
  final _pageCompleters = <String, Completer<CrPage>>{};

  CrBrowser._(this.connection, this.process, this._tempUserDataDir) {
    connection.on('closed', () => _onClosed());
    connection.on('Target.targetCreated', _onTargetCreated);
    connection.on('Target.targetDestroyed', _onTargetDestroyed);
    connection.on('Target.attachedToTarget', _onAttachedToTarget);
    connection.on('Browser.downloadWillBegin', _onDownloadWillBegin);
    connection.on('Browser.downloadProgress', _onDownloadProgress);
    connection.on('Target.detachedFromTarget', _onDetachedFromTarget);
  }

  /// Where this browser's downloads land when a context does not say.
  String? launchDownloadsPath;

  /// Where trace artifacts are written.
  String? tracesDir;

  /// Whether closing this browser should shut the process down.
  ///
  /// False for `connectOverCDP`: that browser belongs to whoever started it,
  /// and `close()` must only drop our connection to it.
  bool ownsBrowserProcess = true;

  /// Connect to a Chromium instance.
  static Future<CrBrowser> connect(
      CRConnection connection, Process? process, String? tempUserDataDir,
      {bool persistentContext = false,
      CoreContextOptions contextOptions = const CoreContextOptions(),
      String? downloadsPath,
      String? tracesDir,
      bool ownsBrowserProcess = true}) async {
    final browser = CrBrowser._(connection, process, tempUserDataDir);
    browser.launchDownloadsPath = downloadsPath;
    browser.tracesDir = tracesDir;
    browser.ownsBrowserProcess = ownsBrowserProcess;
    await browser._initialize();
    if (persistentContext) {
      // The browser's own default context — browserContextId null — is the
      // one a persistent launch hands back, and the one a CDP connection
      // finds the existing pages in.
      final context = CrBrowserContext(browser, null, contextOptions)
        ..startHarRecordingIfNeeded();
      browser._contexts.add(context);
      await context.applyDownloadBehavior();
      final permissions = contextOptions.permissions;
      if (permissions != null && permissions.isNotEmpty) {
        await context.doGrantPermissions('*', permissions);
      }
    }
    return browser;
  }

  /// The default context of a persistent launch, or null for a plain launch.
  CrBrowserContext? get defaultContext {
    for (final context in _contexts) {
      if (context.browserContextId == null) return context;
    }
    return null;
  }

  /// The browser's major version, as crBrowser.ts#majorVersion; 0 when the
  /// browser did not say.
  int majorVersion = 0;

  Future<void> _initialize() async {
    // crBrowser.ts#connect: the version decides which protocol features a
    // page can count on (`Inspector.workerScriptLoaded`, for one).
    try {
      final version = await connection.send('Browser.getVersion');
      final product = version['product'] as String? ?? '';
      majorVersion = int.tryParse(
              product.substring(product.indexOf('/') + 1).split('.').first) ??
          0;
    } catch (_) {
      // An old or unusual endpoint: features stay at their oldest behavior.
    }
    // Enable target discovery
    await connection.send('Target.setDiscoverTargets', {'discover': true});
    // Auto-attach is what makes popups observable: a page opened by
    // `window.open` is never handed to us by a command response, so the only
    // way to get a session for it is to be attached as it appears. Flattened
    // sessions ride the same websocket with a `sessionId` field.
    //
    // crBrowser.ts: new targets start paused, so that a popup's first
    // request (its navigation) happens after its Network domain is on and
    // reaches the context. Every target attached here gets resumed: a page
    // by CrPage's initialization, a service worker by its own, and anything
    // else by detaching from it (see _onAttachedToTarget). OOPIFs and
    // dedicated workers attach to their page's session, not here.
    await connection.send('Target.setAutoAttach', {
      'autoAttach': true,
      'waitForDebuggerOnStart': true,
      'flatten': true,
    });
  }

  /// Service workers by target id; see [CrServiceWorker].
  final _serviceWorkers = <String, CrServiceWorker>{};

  /// The service workers of [context].
  Iterable<CrServiceWorker> serviceWorkersOf(CrBrowserContext context) =>
      _serviceWorkers.values.where((worker) => worker.context == context);

  void _onAttachedToTarget(Map<String, dynamic> params) {
    final targetInfo = params['targetInfo'] as Map<String, dynamic>?;
    final owned = targetInfo != null &&
        _contextFor(targetInfo['browserContextId'] as String?) != null;
    if (targetInfo != null && targetInfo['type'] == 'service_worker' && owned) {
      _adoptServiceWorker(params['sessionId'] as String, targetInfo);
      return;
    }
    if (targetInfo == null || targetInfo['type'] != 'page' || !owned) {
      // crBrowser.ts: detach from the targets not modelled here, which also
      // lets one that is waiting for the debugger run.
      if (params['waitingForDebugger'] == true &&
          targetInfo?['type'] != 'browser') {
        connection.send('Target.detachFromTarget', {
          'sessionId': params['sessionId']
        }).catchError((Object _) => <String, dynamic>{});
      }
      return;
    }
    final targetId = targetInfo['targetId'] as String;
    if (_pagesByTarget.containsKey(targetId)) return;
    // Fire-and-forget: adopting is async, and a target that goes away
    // mid-adoption must not surface as an unhandled error.
    _adoptTarget(params['sessionId'] as String, targetId, targetInfo)
        .catchError((Object _) {});
  }

  Future<void> _adoptTarget(String sessionId, String targetId,
      Map<String, dynamic> targetInfo) async {
    final context = _contextFor(targetInfo['browserContextId'] as String?);
    // A target from a context we do not own (the launch-time about:blank of a
    // non-persistent browser, for instance) is left alone.
    if (context == null) return;

    final session = connection.createSession(sessionId, 'page');
    CrPage? created;
    try {
      final page = await CrPage.create(session,
          targetId: targetId,
          browserMajorVersion: majorVersion,
          browserContext: context,
          beforeResume: context.applyContextOptions,
          onCreated: (page) => created = page);
      // The page must carry the context's init scripts and bindings before
      // anyone can navigate it.
      await context.initializePage(page);
      // HTTP credentials are answered through the Fetch domain.
      if (context.httpCredentials != null) {
        await page.updateRequestInterception();
      }

      // Handed out with its first real document, as upstream.
      await page.waitForInitialNavigation();

      final openerId = targetInfo['openerId'] as String?;
      _pagesByTarget[targetId] = page;
      context.registerPage(page,
          opener: openerId == null ? null : _pagesByTarget[openerId]);

      final completer = _pageCompleters.remove(targetId);
      if (completer != null && !completer.isCompleted) completer.complete(page);
    } catch (error, stack) {
      // Este e um manipulador de evento: ninguem aguarda o future que ele
      // devolve. Sem este bloco, uma falha na inicializacao — uma opcao de
      // contexto que o motor recusa, como um `timezoneId` invalido — some, o
      // completer nunca completa, e `newPage()` espera para sempre em vez de
      // receber o erro. O chamador precisa saber que a pagina nao nasceu.
      final completer = _pageCompleters.remove(targetId);
      if (completer != null && !completer.isCompleted) {
        completer.completeError(error, stack);
        return;
      }
      // crPage.ts#_reportAsNew with an error: a popup that went away while
      // it was being set up (closed right after `window.open`) is still
      // reported, followed by its `close`.
      final page = created;
      if (page != null) {
        final openerId = targetInfo['openerId'] as String?;
        context.reportFailedPage(page,
            opener: openerId == null ? null : _pagesByTarget[openerId]);
        return;
      }
      rethrow;
    }
  }

  /// Port of the `service_worker` branch of upstream's `_onAttachedToTarget`.
  void _adoptServiceWorker(String sessionId, Map<String, dynamic> targetInfo) {
    final targetId = targetInfo['targetId'] as String;
    if (_serviceWorkers.containsKey(targetId)) return;
    final context = _contextFor(targetInfo['browserContextId'] as String?);
    if (context == null) return;
    final session = connection.createSession(sessionId, 'service_worker');
    final worker = CrServiceWorker(
        context, session, targetId, targetInfo['url'] as String? ?? '');
    _serviceWorkers[targetId] = worker;
    context.serviceWorkers.add(worker);
    context.emit('serviceworker', worker);
    worker.initialize().catchError((Object _) {});
  }

  void _onDetachedFromTarget(Map<String, dynamic> params) {
    final sessionId = params['sessionId'] as String?;
    if (sessionId != null) connection.closeSession(sessionId);
    final targetId = params['targetId'] as String?;
    if (targetId == null) return;
    // A CDP session the user opened on a page (`newCDPSession`) detaching
    // must not make the browser forget the page itself.
    final page = _pagesByTarget[targetId];
    if (page != null &&
        (sessionId == null ||
            (page.session as CDPSession).sessionId == sessionId)) {
      _pagesByTarget.remove(targetId);
    }
    final worker = _serviceWorkers[targetId];
    if (worker != null && worker.session.sessionId == sessionId) {
      _serviceWorkers.remove(targetId);
      worker.context.serviceWorkers.remove(worker);
      worker.didClose();
    }
  }

  // ------------------------------------------------------------ CDP sessions

  /// A raw CDP session on the browser target. Port of
  /// `CRBrowser.newBrowserCDPSession`.
  Future<CDPSession> newBrowserCDPSession() async {
    final result = await connection.send('Target.attachToBrowserTarget');
    return connection.createSession(result['sessionId'] as String, 'browser');
  }

  /// A raw CDP session of its own on [page]'s target, independent of the one
  /// the driver uses.
  Future<CDPSession> newCDPSession(CrPage page) async {
    final targetId = page.targetId;
    if (targetId == null) {
      throw PlaywrightException('This page has no CDP target of its own');
    }
    final result = await connection
        .send('Target.attachToTarget', {'targetId': targetId, 'flatten': true});
    return connection.createSession(result['sessionId'] as String, 'page');
  }

  /// Detaches a session made by [newCDPSession] or [newBrowserCDPSession].
  Future<void> detachCDPSession(CDPSession session) async {
    await connection
        .send('Target.detachFromTarget', {'sessionId': session.sessionId});
    connection.closeSession(session.sessionId);
  }

  // ----------------------------------------------------------------- tracing

  /// The session the running trace was started on: a page's, or null for the
  /// browser itself.
  CDPSession? _tracingSession;
  bool _tracingRecording = false;

  static const _defaultTracingCategories = [
    '-*',
    'devtools.timeline',
    'v8.execute',
    'disabled-by-default-devtools.timeline',
    'disabled-by-default-devtools.timeline.frame',
    'toplevel',
    'blink.console',
    'blink.user_timing',
    'latencyInfo',
    'disabled-by-default-devtools.timeline.stack',
    'disabled-by-default-v8.cpu_profiler',
    'disabled-by-default-v8.cpu_profiler.hires',
  ];

  Future<Map<String, dynamic>> _tracingSend(String method,
          [Map<String, dynamic>? params]) =>
      _tracingSession?.send(method, params) ?? connection.send(method, params);

  /// Port of `CRBrowser.startTracing`.
  @override
  Future<void> startTracing(
      {CorePage? page,
      bool screenshots = false,
      List<String>? categories}) async {
    if (_tracingRecording) {
      throw PlaywrightException(
          'Cannot start recording trace while already recording trace.');
    }
    _tracingSession =
        page == null ? null : (page as CrPage).session as CDPSession;
    final effective = [...(categories ?? _defaultTracingCategories)];
    if (screenshots) effective.add('disabled-by-default-devtools.screenshot');
    _tracingRecording = true;
    try {
      await _tracingSend('Tracing.start', {
        'transferMode': 'ReturnAsStream',
        'categories': effective.join(','),
      });
    } catch (_) {
      _tracingRecording = false;
      _tracingSession = null;
      rethrow;
    }
  }

  /// Port of `CRBrowser.stopTracing`: the trace comes back as a protocol
  /// stream, read to the end here.
  @override
  Future<List<int>> stopTracing() async {
    if (!_tracingRecording) {
      throw PlaywrightException('Tracing was not started.');
    }
    final completer = Completer<Map<String, dynamic>>();
    void onComplete(dynamic params) {
      if (!completer.isCompleted) {
        completer.complete(Map<String, dynamic>.from(params as Map));
      }
    }

    final session = _tracingSession;
    if (session != null) {
      session.once('Tracing.tracingComplete', onComplete);
    } else {
      connection.once('Tracing.tracingComplete', onComplete);
    }
    await _tracingSend('Tracing.end');
    final event = await completer.future;
    final handle = event['stream'] as String;
    final bytes = <int>[];
    var eof = false;
    while (!eof) {
      final chunk = await _tracingSend('IO.read', {'handle': handle});
      final data = chunk['data'] as String? ?? '';
      bytes.addAll(chunk['base64Encoded'] == true
          ? base64Decode(data)
          : utf8.encode(data));
      eof = chunk['eof'] == true;
    }
    await _tracingSend('IO.close', {'handle': handle});
    _tracingRecording = false;
    _tracingSession = null;
    return bytes;
  }

  void _onDownloadWillBegin(Map<String, dynamic> params) {
    final guid = params['guid'] as String?;
    final frameId = params['frameId'] as String?;
    if (guid == null) return;
    // The frame id is also the target id of the page that owns it, which is
    // how the download finds its page and therefore its context.
    final page = frameId == null ? null : _pagesByTarget[frameId];
    final context = page?.browserContext as CrBrowserContext? ??
        (_contexts.length == 1 ? _contexts.first : null);
    if (context == null) return;
    context.registerDownload(
      CoreDownload(
        uuid: guid,
        url: params['url'] as String? ?? '',
        // `allowAndName` makes Chromium write the file under the download
        // directory named by the guid.
        downloadPath: p.join(context.downloadsDirectory, guid),
        suggestedFilename: params['suggestedFilename'] as String?,
        cancel: () async {
          await connection.send('Browser.cancelDownload', {
            'guid': guid,
            if (context.browserContextId != null)
              'browserContextId': context.browserContextId,
          });
        },
      ),
      page: page,
    );
  }

  void _onDownloadProgress(Map<String, dynamic> params) {
    final guid = params['guid'] as String?;
    final state = params['state'] as String?;
    if (guid == null || state == 'inProgress') return;
    for (final context in _contexts) {
      final download = context.downloads[guid];
      if (download == null) continue;
      download.markFinished(state == 'canceled' ? 'canceled' : null);
      return;
    }
  }

  /// Chromium never proxies loopback unless told to, so a proxy on
  /// localhost — every local test, and plenty of real setups — would be
  /// skipped silently. `<-loopback>` un-exempts it, unless the caller's
  /// bypass list already has an opinion about loopback.
  static String? _proxyBypassList(String? bypass) {
    const loopback = [
      'localhost',
      '127.0.0.1',
      '::1',
      '[::]',
      '[::1]',
      '<loopback>',
      '<-loopback>',
    ];
    final hosts = (bypass ?? '').split(',').map((s) => s.trim()).toList();
    if (hosts.any(loopback.contains)) return bypass;
    return bypass == null ? '<-loopback>' : '<-loopback>,$bypass';
  }

  /// The context for [browserContextId], falling back to the profile's own
  /// context.
  ///
  /// The fallback is not a nicety: the engines report a real id for the
  /// default context, not a missing one, so a persistent context would never
  /// recognise its own pages by id alone and every `newPage()` there would
  /// time out waiting for a session that was quietly discarded. Upstream
  /// takes the same fallback. For a non-persistent browser there is no
  /// default context, so an unknown id still means "not ours".
  CrBrowserContext? _contextFor(String? browserContextId) {
    for (final context in _contexts) {
      if (context.browserContextId == browserContextId) return context;
    }
    return defaultContext;
  }

  /// The page for [targetId], waiting for the auto-attach to land.
  ///
  /// `Target.createTarget` answers with a target id before the session for it
  /// exists, so page creation funnels through the same adoption path as a
  /// popup and both end up on `context.pages`.
  Future<CrPage> pageForTarget(String targetId,
      {Duration timeout = const Duration(seconds: 30)}) {
    final existing = _pagesByTarget[targetId];
    if (existing != null) return Future.value(existing);
    final completer =
        _pageCompleters.putIfAbsent(targetId, () => Completer<CrPage>());
    return completer.future.timeout(timeout, onTimeout: () {
      _pageCompleters.remove(targetId);
      throw PlaywrightException(
          'Timeout waiting for the Chromium page session of target $targetId');
    });
  }

  void _onTargetCreated(Map<String, dynamic> params) {
    final targetInfo = params['targetInfo'] as Map<String, dynamic>;
    emit('targetcreated', targetInfo);
  }

  void _onTargetDestroyed(Map<String, dynamic> params) {
    final targetId = params['targetId'] as String;
    emit('targetdestroyed', targetId);
  }

  Future<String> version() async {
    final result = await connection.send('Browser.getVersion');
    return result['product'] as String;
  }

  @override
  List<CoreBrowserContext> get contexts => List.unmodifiable(_contexts);

  @override
  bool get isConnected => !_isClosed;

  @override
  Future<CoreBrowserContext> createBrowserContext(
      {CoreContextOptions options = const CoreContextOptions()}) async {
    final proxy = options.proxy?.normalized();
    final result = await connection.send('Target.createBrowserContext', {
      'disposeOnDetach': true,
      if (proxy != null) 'proxyServer': proxy.server,
      if (proxy != null) 'proxyBypassList': _proxyBypassList(proxy.bypass),
    });
    final context =
        CrBrowserContext(this, result['browserContextId'] as String, options)
          ..startHarRecordingIfNeeded();
    _contexts.add(context);
    await context.applyDownloadBehavior();
    final permissions = options.permissions;
    if (permissions != null && permissions.isNotEmpty) {
      await context.doGrantPermissions('*', permissions);
    }
    return context;
  }

  /// Close the browser.
  ///
  /// Two things here are load-bearing for not leaking processes:
  ///
  /// The graceful `Browser.close` is bounded. A browser wedged on a
  /// `beforeunload` dialog or a hung renderer never answers it, and an
  /// unbounded await meant `close()` never returned — the run was interrupted
  /// and Chromium, with its renderer and GPU children, outlived the Dart
  /// process. Firefox and WebKit already bounded theirs; this matches them.
  ///
  /// And the transport is closed — which is what kills the process — even
  /// when the connection already reported itself closed. Returning early on
  /// `_isClosed` skipped the kill entirely whenever the pipe dropped first.
  Future<void> close() async {
    if (ownsBrowserProcess) {
      try {
        await connection.send('Browser.close').timeout(_gracefulCloseTimeout);
      } catch (_) {
        // Already dead, or not answering. Either way the kill below settles it.
      }
    }

    if (process != null) {
      process!.kill();
    }
    await connection.close();
    // `close()` returning has to mean disconnected. The transport announces
    // its closure through a stream, so _onClosed would otherwise land a tick
    // later and `isConnected()` would still say true right after the await.
    // _onClosed is idempotent, so the stream event that follows is a no-op.
    _onClosed();
  }

  static const _gracefulCloseTimeout = Duration(seconds: 3);

  String? _downloadsDirectory;

  /// A temporary directory for this browser's downloads, created on demand
  /// and removed when the browser closes.
  String _defaultDownloadsDirectory() {
    final launchPath = launchDownloadsPath;
    if (launchPath != null) {
      Directory(launchPath).createSync(recursive: true);
      return launchPath;
    }
    return _downloadsDirectory ??=
        Directory.systemTemp.createTempSync('playwright-dart-downloads').path;
  }

  void _onClosed() {
    if (_isClosed) return;
    _isClosed = true;
    final downloads = _downloadsDirectory;
    if (downloads != null) {
      try {
        Directory(downloads).deleteSync(recursive: true);
      } catch (_) {}
    }
    for (final worker in _serviceWorkers.values.toList()) {
      worker.didClose();
    }
    _serviceWorkers.clear();
    for (final context in _contexts.toList()) {
      context.notifyClosed();
    }
    _contexts.clear();
    emit('disconnected', true);
    disposeStreams();

    // Cleanup temp profile if needed
    if (_tempUserDataDir != null) {
      try {
        Directory(_tempUserDataDir).deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}

/// An isolated Chromium browser context (incognito-like partition).
class CrBrowserContext extends EventEmitter
    with BrowserContextStorage, CoreBrowserContextBindings
    implements CoreBrowserContext {
  final CrBrowser browser;
  final String? browserContextId;
  final CoreContextOptions options;
  bool _closed = false;

  CrBrowserContext(this.browser, this.browserContextId, this.options);

  @override
  String get engineName => 'chromium';

  @override
  bool get isPersistent => browserContextId == null;

  @override
  bool get isClosed => _closed;

  @override
  Future<CorePage> newPage() async {
    if (_closed) throw PlaywrightException('Context closed');
    final targetId = (await browser.connection.send('Target.createTarget', {
      'url': 'about:blank',
      if (browserContextId != null) 'browserContextId': browserContextId,
    }))['targetId'] as String;
    // The page itself is built by the auto-attach handler; see
    // CrBrowser.pageForTarget.
    return browser.pageForTarget(targetId);
  }

  /// Where this context's downloads land.
  late final String downloadsDirectory =
      options.downloadsPath ?? browser._defaultDownloadsDirectory();

  /// Tells Chromium what to do with downloads, and where to put them.
  ///
  /// `allowAndName` is what upstream uses: the file is stored under the
  /// download directory named by its guid, so two downloads called
  /// `report.pdf` cannot collide.
  Future<void> applyDownloadBehavior() async {
    await browser.connection.send('Browser.setDownloadBehavior', {
      'behavior': options.acceptDownloads ? 'allowAndName' : 'deny',
      if (browserContextId != null) 'browserContextId': browserContextId,
      if (options.acceptDownloads) 'downloadPath': downloadsDirectory,
      'eventsEnabled': true,
    });
  }

  /// Applies the context's emulation to a freshly attached page session.
  ///
  /// Chromium has no context-wide viewport or user agent, so both are set per
  /// page - including pages the context did not create, such as popups.
  Future<void> applyContextOptions(CDPSession session) {
    // Every command goes out right away, in this order, without waiting for
    // the one before: the page may still be paused (crPage.ts sends these in
    // the batch that ends with `Runtime.runIfWaitingForDebugger`), and once it
    // runs it may be held by a dialog (`window.open('').alert(...)`), which
    // would leave a command sent afterwards unanswered.
    final viewport = options.viewport;
    final screen = options.emulatedScreen;
    final headers = extraHTTPHeaders;
    return Future.wait<void>([
      if (options.ignoreHTTPSErrors)
        // Per page in Chromium, as upstream's FrameSession does it.
        session.send('Security.setIgnoreCertificateErrors', {'ignore': true}),
      if (viewport != null)
        session.send('Emulation.setDeviceMetricsOverride', {
          'width': viewport.width,
          'height': viewport.height,
          'screenWidth': screen!.width,
          'screenHeight': screen.height,
          'deviceScaleFactor': options.deviceScaleFactor ?? 1,
          'mobile': options.isMobile,
          'screenOrientation': options.isMobile
              ? (screen.width > screen.height
                  ? {'angle': 90, 'type': 'landscapePrimary'}
                  : {'angle': 0, 'type': 'portraitPrimary'})
              : {'angle': 0, 'type': 'landscapePrimary'},
        }),
      // The user agent and the Accept-Language header travel together in
      // Chromium: there is no separate locale header here.
      if (options.userAgent != null || options.locale != null)
        session.send('Emulation.setUserAgentOverride', {
          'userAgent': options.userAgent ?? '',
          if (options.locale != null) 'acceptLanguage': options.locale,
        }),
      if (options.locale != null)
        session.send('Emulation.setLocaleOverride',
            {'locale': options.locale}).catchError((Object error) {
          // Pages sharing a renderer share the locale override; a second one
          // is refused and can be ignored.
          if (!'$error'
              .contains('Another locale override is already in effect')) {
            throw error;
          }
          return <String, dynamic>{};
        }),
      if (options.timezoneId != null)
        session.send('Emulation.setTimezoneOverride',
            {'timezoneId': options.timezoneId}).catchError((Object error) {
          if ('$error'.contains('Timezone override is already in effect')) {
            // Same story as the locale.
            return <String, dynamic>{};
          }
          if ('$error'.contains('Invalid timezone')) {
            throw PlaywrightException(
                'Invalid timezone ID: ${options.timezoneId}');
          }
          throw error;
        }),
      // page.ts#emulatedMedia: with nothing asked for, upstream still pins the
      // defaults (light, no-preference, none) instead of the OS preference.
      // One command carries all the media features in Chromium.
      session.send('Emulation.setEmulatedMedia', {
        'media': '',
        'features': [
          {
            'name': 'prefers-color-scheme',
            'value': options.colorScheme ?? 'light',
          },
          {
            'name': 'prefers-reduced-motion',
            'value': options.reducedMotion ?? 'no-preference',
          },
          {'name': 'forced-colors', 'value': options.forcedColors ?? 'none'},
        ],
      }),
      if (options.hasTouch)
        session.send('Emulation.setTouchEmulationEnabled', {'enabled': true}),
      if (offline)
        session.send(
            'Network.emulateNetworkConditions', networkConditions(true)),
      if (headers.isNotEmpty)
        session.send('Network.setExtraHTTPHeaders', {'headers': headers}),
      if (geolocation != null)
        session.send('Emulation.setGeolocationOverride', geolocationOverride()),
    ]).then<void>((_) {});
  }

  /// Grants [permissions] for [origin] (or every origin when it is `*`).
  ///
  /// Chromium is the only engine where permissions are a context-level
  /// concept, so this is a single browser command.
  @override
  Future<void> doGrantPermissions(
      String origin, List<String> permissions) async {
    await browser.connection.send('Browser.grantPermissions', {
      if (origin != '*') 'origin': origin,
      if (browserContextId != null) 'browserContextId': browserContextId,
      'permissions':
          CorePermissions.resolve(CorePermissions.chromium, permissions),
    });
  }

  /// Revokes every permission this context granted.
  @override
  Future<void> doClearPermissions() async {
    await browser.connection.send('Browser.resetPermissions', {
      if (browserContextId != null) 'browserContextId': browserContextId,
    });
  }

  Iterable<CrPage> get _livePages =>
      trackedPages.whereType<CrPage>().where((page) => !page.isClosed);

  /// Upstream's `crPage.updateOffline`, for every page: Chromium has no
  /// context-wide switch.
  @override
  Future<void> doUpdateOffline() async {
    for (final page in _livePages) {
      await page.session
          .send('Network.emulateNetworkConditions', networkConditions(offline));
    }
    for (final worker in browser.serviceWorkersOf(this)) {
      await worker.updateOffline();
    }
  }

  /// The `Network.emulateNetworkConditions` payload: zeroes and -1 mean "no
  /// throttling", so only the offline flag changes anything.
  static Map<String, dynamic> networkConditions(bool offline) => {
        'offline': offline,
        'latency': 0,
        'downloadThroughput': -1,
        'uploadThroughput': -1,
      };

  @override
  Future<void> doUpdateGeolocation() async {
    for (final page in _livePages) {
      await page.session
          .send('Emulation.setGeolocationOverride', geolocationOverride());
    }
  }

  /// An empty override clears it, which is how upstream unsets it.
  Map<String, dynamic> geolocationOverride() {
    final value = geolocation;
    if (value == null) return const {};
    return {
      'latitude': value.latitude,
      'longitude': value.longitude,
      'accuracy': value.accuracy,
    };
  }

  @override
  Future<void> doUpdateExtraHTTPHeaders() async {
    for (final page in _livePages) {
      await page.updateExtraHTTPHeaders();
    }
    for (final worker in browser.serviceWorkersOf(this)) {
      await worker.updateExtraHTTPHeaders();
    }
  }

  /// Credentials are answered from `Fetch.authRequired`, which needs the
  /// Fetch domain on with `handleAuthRequests`; see
  /// [CrPage.updateRequestInterception].
  @override
  Future<void> doUpdateHttpCredentials() async {
    for (final page in _livePages) {
      await page.updateRequestInterception();
    }
    for (final worker in browser.serviceWorkersOf(this)) {
      await worker.updateRequestInterception();
    }
  }

  @override
  Future<List<Map<String, dynamic>>> cookies([List<String>? urls]) async {
    final result = await browser.connection.send('Storage.getCookies', {
      if (browserContextId != null) 'browserContextId': browserContextId,
    });
    return (result['cookies'] as List).cast<Map<String, dynamic>>();
  }

  @override
  Future<void> addCookies(List<Map<String, dynamic>> cookies) async {
    await browser.connection.send('Storage.setCookies', {
      if (browserContextId != null) 'browserContextId': browserContextId,
      'cookies': rewriteCookies(cookies),
    });
  }

  @override
  Future<void> clearCookies() async {
    await browser.connection.send('Storage.clearCookies', {
      if (browserContextId != null) 'browserContextId': browserContextId,
    });
  }

  @override
  Future<Map<String, dynamic>> storageState({bool indexedDB = false}) =>
      collectStorageState(indexedDB: indexedDB);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // Stopping a screencast needs the page that is being filmed; do it while
    // the pages are still there, which is the order upstream's
    // `BrowserContext.close` uses too.
    await finishVideos();
    // The HAR wants the same window the videos do: the pages are
    // still alive, so a response body can still be read.
    await finishHar();
    if (browserContextId == null) {
      // The default context belongs to the profile, not to us: there is no
      // context to dispose, and closing it means closing the browser — which
      // is what upstream does for a persistent context too. Closing only its
      // pages would leave Chromium running with nobody holding it.
      trackedPages.clear();
      browser._contexts.remove(this);
      notifyClosed();
      await browser.close();
      return;
    }
    // Disposing the context closes every target that belongs to it.
    await browser.connection.send('Target.disposeBrowserContext', {
      'browserContextId': browserContextId,
    });
    trackedPages.clear();
    browser._contexts.remove(this);
    notifyClosed();
  }
}
