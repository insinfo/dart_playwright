// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/playwright-core/src/server/chromium/crServiceWorker.ts.

import '../core_page.dart';
import '../core_request.dart';
import '../core_response.dart';
import 'cr_browser.dart';
import 'cr_connection.dart';
import 'cr_execution_context.dart';
import 'cr_network_manager.dart';

/// A service worker of a Chromium context.
///
/// Service workers are browser-level targets in Chromium, not sub-targets of
/// a page, so they arrive through the browser's auto-attach and belong to the
/// context rather than to any page. Like upstream, the worker gets a network
/// manager of its own: its fetches are context `request`/`response` events
/// whose `serviceWorker` is this worker and which have no frame.
///
/// What this port leaves out of upstream's class: routing a service worker's
/// requests through `context.route` (they are always continued), and the
/// user agent metadata override, which this port does not compute for pages
/// either.
class CrServiceWorker extends CoreWorker {
  final CrBrowserContext context;
  final CDPSession session;
  final String targetId;
  late final CrNetworkManager networkManager;
  final _attemptedAuthentications = <String>{};
  bool _fetchEnabled = false;

  CrServiceWorker(this.context, this.session, this.targetId, String url)
      : super(url) {
    networkManager = CrNetworkManager(session, isServiceWorker: true);
    for (final event in const [
      'request',
      'response',
      'requestFinished',
      'requestFailed'
    ]) {
      networkManager.on(event, (dynamic payload) {
        final request = payload is CoreResponse ? payload.request : payload;
        if (request is CoreRequestState) request.serviceWorker = this;
        context.emit(event, payload);
      });
    }

    session.on('Runtime.executionContextCreated', (Map<String, dynamic> event) {
      final description = event['context'] as Map<String, dynamic>? ?? const {};
      createExecutionContext(
          CrExecutionContext(session, (description['id'] as num?)?.toInt()));
      if (context.browser.majorVersion < 143) workerScriptLoaded();
    });
    // crServiceWorker.ts: the context can be announced before the script
    // ran — a page's auto-attach holds a worker it controls paused until it
    // lets go — and from Chromium 143 on this event says when it did.
    if (context.browser.majorVersion >= 143) {
      session.on('Inspector.workerScriptLoaded',
          ([dynamic _]) => workerScriptLoaded());
    }
    session.on('Inspector.targetCrashed', ([dynamic _]) {
      destroyExecutionContext();
    });

    // Upstream reports a service worker's console on the context, tagged
    // with the worker, and on the worker itself.
    session.on('Runtime.consoleAPICalled', (Map<String, dynamic> event) {
      final stack = event['stackTrace'] as Map<String, dynamic>?;
      final frames = stack?['callFrames'] as List?;
      final top = (frames != null && frames.isNotEmpty)
          ? frames.first as Map<String, dynamic>
          : null;
      final message = CoreConsoleMessage(
        type: normalizeConsoleType(event['type'] as String?),
        text: describeConsoleArgs(event['args'], RemoteObjectDialect.chromium),
        location: CoreSourceLocation(
          url: top?['url'] as String? ?? '',
          lineNumber: (top?['lineNumber'] as num?)?.toInt() ?? 0,
          columnNumber: (top?['columnNumber'] as num?)?.toInt() ?? 0,
        ),
        worker: this,
      );
      emit('console', message);
      context.emit('console', message);
    });

    session.on('Fetch.requestPaused', (Map<String, dynamic> params) {
      _send('Fetch.continueRequest', {'requestId': params['requestId']});
    });
    session.on('Fetch.authRequired', (Map<String, dynamic> params) {
      continueWithAuth(
          session, params, context.httpCredentials, _attemptedAuthentications);
    });
  }

  /// Sends the commands that make the worker observable, then lets it run.
  /// Every step is best effort: the worker may already be gone.
  Future<void> initialize() async {
    await _send('Runtime.enable');
    // `serviceWorkers: 'block'` turns network inspection off, as upstream's
    // `_isNetworkInspectionEnabled` does.
    if (context.options.serviceWorkers != 'block') {
      await _send('Network.enable');
      if (context.offline) await updateOffline();
      if (context.extraHTTPHeaders.isNotEmpty) await updateExtraHTTPHeaders();
      await updateRequestInterception();
    }
    final options = context.options;
    if (options.userAgent != null || options.locale != null) {
      await _send('Emulation.setUserAgentOverride', {
        'userAgent': options.userAgent ?? '',
        if (options.locale != null) 'acceptLanguage': options.locale,
      });
    }
    await _send('Runtime.runIfWaitingForDebugger');
  }

  Future<void> updateOffline() => _send('Network.emulateNetworkConditions',
      CrBrowserContext.networkConditions(context.offline));

  Future<void> updateExtraHTTPHeaders() => _send(
      'Network.setExtraHTTPHeaders', {'headers': context.extraHTTPHeaders});

  /// The Fetch domain is only needed to answer auth challenges here.
  Future<void> updateRequestInterception() async {
    final wanted = context.httpCredentials != null;
    if (wanted == _fetchEnabled) return;
    _fetchEnabled = wanted;
    if (wanted) {
      await _send('Fetch.enable', {
        'handleAuthRequests': true,
        'patterns': [
          {'requestStage': 'Request'}
        ],
      });
    } else {
      await _send('Fetch.disable');
    }
  }

  Future<void> _send(String method, [Map<String, dynamic>? params]) async {
    try {
      await session.send(method, params);
    } catch (_) {
      // The worker went away; there is nobody to apply this to.
    }
  }
}
