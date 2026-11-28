import 'package:playwright_core/src/server/chromium/cr_browser.dart';
import 'package:playwright_core/src/server/chromium/cr_connection.dart' as cr;

/// A raw Chrome DevTools Protocol session. **Chromium only.**
///
/// Obtained from `context.newCDPSession(page)` or
/// `browser.newBrowserCDPSession()`. It is a session of its own on the
/// target, separate from the one Playwright drives the page with, so domains
/// enabled here do not disturb Playwright and the other way round.
///
/// ```dart
/// final session = await context.newCDPSession(page);
/// await session.send('Animation.enable');
/// session.on('Animation.animationCreated').listen((_) => print('created'));
/// await session.send('Animation.setPlaybackRate', {'playbackRate': 0.5});
/// ```
abstract class CDPSession {
  /// Sends a protocol command and returns its result.
  Future<Map<String, dynamic>> send(String method,
      [Map<String, dynamic>? params]);

  /// The payloads of protocol event [event] on this session.
  Stream<Map<String, dynamic>> on(String event);

  /// Detaches the session; no command can be sent afterwards.
  Future<void> detach();
}

class CDPSessionImpl implements CDPSession {
  final CrBrowser _browser;
  final cr.CDPSession _session;

  CDPSessionImpl(this._browser, this._session);

  @override
  Future<Map<String, dynamic>> send(String method,
          [Map<String, dynamic>? params]) =>
      _session.send(method, params);

  @override
  Stream<Map<String, dynamic>> on(String event) =>
      _session.stream<dynamic>(event).map((payload) => payload is Map
          ? Map<String, dynamic>.from(payload)
          : <String, dynamic>{});

  @override
  Future<void> detach() => _browser.detachCDPSession(_session);
}
