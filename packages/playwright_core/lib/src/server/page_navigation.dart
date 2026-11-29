import 'package:playwright_protocol/playwright_protocol.dart';

import 'core_page.dart';
import 'core_response.dart';

/// The navigations of a page (`goto`, `reload`, history), implemented once
/// on top of the frame's navigation model (frames.ts#gotoImpl,
/// page.ts#reload/goBack/goForward). Each engine only says how to start one.
mixin CorePageNavigation {
  CoreFrameManager get frameManager;
  CoreTimeoutSettings get timeoutSettings;

  /// The headers `page.setExtraHTTPHeaders` asked for.
  Map<String, String>? get pageExtraHTTPHeaders;

  /// Starts navigating [frame] to [url]: the id of the document the
  /// navigation will create, or null for a same-document navigation.
  ///
  /// Fails with a [NavigationAbortedException] when the engine refuses the
  /// navigation outright.
  Future<String?> navigateFrame(CoreFrame frame, String url, String? referer);

  /// Asks the engine to reload the main frame.
  Future<void> reloadPage();

  /// Asks the engine to move [delta] entries in the history; false when
  /// there is no such entry.
  Future<bool> navigateHistory(int delta);

  Duration? _navigationTimeout(Duration? timeout) =>
      timeout ?? timeoutSettings.navigationTimeoutOrNull();

  Future<CoreResponse?> goto(String url,
      {WaitUntilState? waitUntil, Duration? timeout, String? referer}) async {
    final frame = await frameManager.waitForMainFrame();
    return gotoFrame(frame, url,
        waitUntil: waitUntil, timeout: timeout, referer: referer);
  }

  Future<CoreResponse?> gotoFrame(CoreFrame frame, String url,
      {WaitUntilState? waitUntil, Duration? timeout, String? referer}) {
    return frame.raceNavigationAction(() async {
      // frames.ts#gotoImpl: a referer set as an extra header is the
      // navigation's referer, and asking for another one is an error.
      String? headerReferer;
      for (final entry in (pageExtraHTTPHeaders ?? const {}).entries) {
        if (entry.key.toLowerCase() == 'referer') headerReferer = entry.value;
      }
      if (referer != null &&
          headerReferer != null &&
          headerReferer != referer) {
        throw PlaywrightException(
            '"referer" is already specified as extra HTTP header');
      }
      return frame.navigateWith(
          url, () => navigateFrame(frame, url, referer ?? headerReferer),
          waitUntil: waitUntil);
    }, timeout: _navigationTimeout(timeout));
  }

  Future<CoreResponse?> waitForNavigation(
      {WaitUntilState? waitUntil, Duration? timeout}) async {
    final frame = await frameManager.waitForMainFrame();
    return frame.waitForNavigation(
        waitUntil: waitUntil, timeout: _navigationTimeout(timeout));
  }

  Future<void> waitForLoadState(
      {WaitUntilState state = WaitUntilState.load, Duration? timeout}) async {
    final frame = await frameManager.waitForMainFrame();
    await frame.waitForLoadState(state, timeout: timeout);
  }

  /// Replaces the main frame's document; see [CoreFrame.setContent].
  Future<void> setContent(String html,
      {WaitUntilState? waitUntil, Duration? timeout}) async {
    final frame = await frameManager.waitForMainFrame();
    await frame.setContent(html, waitUntil: waitUntil, timeout: timeout);
  }

  /// page.ts#reload: a reload is a new document, never a stray pushState.
  Future<CoreResponse?> reload(
      {WaitUntilState? waitUntil, Duration? timeout}) async {
    final frame = await frameManager.waitForMainFrame();
    return frame.raceNavigationAction(() async {
      // The navigation may fail before the command answers: wait for it
      // from the start.
      final navigation = frame.waitForNextNavigation(
          waitUntil: waitUntil, requiresNewDocument: true);
      navigation.ignore();
      await reloadPage();
      return navigation;
    }, timeout: _navigationTimeout(timeout));
  }

  Future<CoreResponse?> goBack(
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _goHistory(-1, waitUntil, timeout);

  Future<CoreResponse?> goForward(
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _goHistory(1, waitUntil, timeout);

  /// page.ts#goBack: null when there is no entry to go to.
  Future<CoreResponse?> _goHistory(
      int delta, WaitUntilState? waitUntil, Duration? timeout) async {
    final frame = await frameManager.waitForMainFrame();
    return frame.raceNavigationAction(() async {
      final navigation = frame.waitForNextNavigation(waitUntil: waitUntil);
      navigation.ignore();
      if (!await navigateHistory(delta)) return null;
      return navigation;
    }, timeout: _navigationTimeout(timeout));
  }
}
