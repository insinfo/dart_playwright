import 'package:playwright_core/src/server/core_browser.dart';
import 'package:playwright_core/src/server/core_page.dart';
import 'package:test/test.dart';

class FakeCorePage extends CorePage {
  // The frame reads the context to find its baseURL; a bare fake has none.
  @override
  CoreBrowserContext? browserContext;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('waitForNavigation ignores lifecycle events from the current loader',
      () async {
    final manager = CoreFrameManager(FakeCorePage());
    manager.frameAttached('main', null);
    manager.frameNavigated('main', 'about:blank', '', 'loader-1');

    final frame = manager.mainFrame!;
    var completed = false;
    final navigation = frame
        .waitForNavigation(timeout: const Duration(seconds: 1))
        .then((_) => completed = true);

    manager.frameLifecycleEvent('main', 'load');
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);

    manager.frameNavigated('main', 'https://example.com', '', 'loader-2');
    manager.frameLifecycleEvent('main', 'load');

    await navigation;
    expect(completed, isTrue);
  });

  test('waitForNavigation waits for a new navigation when loader is missing',
      () async {
    final manager = CoreFrameManager(FakeCorePage());
    manager.frameAttached('main', null);

    final frame = manager.mainFrame!;
    var completed = false;
    final navigation = frame
        .waitForNavigation(timeout: const Duration(seconds: 1))
        .then((_) => completed = true);

    manager.frameLifecycleEvent('main', 'load');
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);

    manager.frameNavigated('main', 'https://example.com', '', '');
    manager.frameLifecycleEvent('main', 'load');

    await navigation;
    expect(completed, isTrue);
  });

  test('waitForLoadState resolves immediately for existing lifecycle state',
      () async {
    final manager = CoreFrameManager(FakeCorePage());
    manager.frameAttached('main', null);
    manager.frameNavigated('main', 'https://example.com', '', 'loader-1');
    manager.frameLifecycleEvent('main', 'DOMContentLoaded');

    await manager.mainFrame!.waitForLoadState(WaitUntilState.domcontentloaded,
        timeout: const Duration(milliseconds: 10));
  });

  test('manager emits frame and main-frame lifecycle events', () async {
    final page = FakeCorePage();
    final manager = CoreFrameManager(page);
    final events = <String>[];

    page.on('frameAttached', (_) => events.add('attached'));
    page.on('frameNavigated', (_) => events.add('navigated'));
    page.on('load', () => events.add('load'));
    page.on('frameDetached', (_) => events.add('detached'));

    manager.frameAttached('main', null);
    manager.frameNavigated('main', 'https://example.com', '', 'loader-1');
    manager.frameLifecycleEvent('main', 'load');
    manager.frameDetached('main');

    expect(events, ['attached', 'navigated', 'load', 'detached']);
  });

  test('duplicate lifecycle signals complete navigation only once', () async {
    final page = FakeCorePage();
    final manager = CoreFrameManager(page);
    manager.frameAttached('main', null);
    manager.frameNavigated('main', 'about:blank', '', 'loader-1');

    var loadEvents = 0;
    page.on('load', () => loadEvents++);
    final navigation = manager.mainFrame!
        .waitForNavigation(timeout: const Duration(seconds: 1));

    manager.frameNavigated('main', 'https://example.com', '', 'loader-2');
    manager.frameLifecycleEvent('main', 'load');
    manager.frameLifecycleEvent('main', 'load');

    await navigation;
    expect(loadEvents, 1);
  });

  // As upstream's crPage.ts#_onLifecycleEvent: the commit of a document is
  // Page.frameNavigated's, never a lifecycle event. Chromium names the
  // document of each lifecycle event; one of a document that has not
  // committed yet (its `init`, or a stray `load` racing the commit) must not
  // finish a navigation or touch the current document's lifecycle.
  test('Chromium lifecycle of an uncommitted loader waits for frameNavigated',
      () async {
    final manager = CoreFrameManager(FakeCorePage());
    manager.frameAttached('main', null);
    manager.frameNavigated('main', 'about:blank', '', 'loader-1');
    final frame = manager.mainFrame!;
    manager.frameLifecycleEvent('main', 'load', loaderId: 'loader-1');
    var done = false;
    final navigation = frame
        .waitForNavigation(timeout: const Duration(seconds: 1))
        .then((_) => done = true);

    manager.frameLifecycleEvent('main', 'init', loaderId: 'loader-2');
    manager.frameLifecycleEvent('main', 'commit', loaderId: 'loader-2');
    manager.frameLifecycleEvent('main', 'load', loaderId: 'loader-2');
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse);
    expect(frame.currentLoaderId, 'loader-1');
    // The old document's lifecycle is untouched by the new loader's `init`.
    await frame.waitForLoadState(WaitUntilState.load,
        timeout: const Duration(milliseconds: 100));

    manager.frameNavigated('main', 'https://example.com', '', 'loader-2');
    expect(done, isFalse, reason: 'committed, but not loaded yet');
    manager.frameLifecycleEvent('main', 'DOMContentLoaded',
        loaderId: 'loader-2');
    manager.frameLifecycleEvent('main', 'load', loaderId: 'loader-2');

    await navigation;
    expect(frame.currentLoaderId, 'loader-2');
    expect(frame.url, 'https://example.com');
  });

  test('waitForURL supports exact, glob, regex and same-document URLs',
      () async {
    final manager = CoreFrameManager(FakeCorePage());
    manager.frameAttached('main', null);
    manager.frameNavigated('main', 'https://example.com/start', '', 'loader-1');
    // waitForURL also waits for the load state (`load` by default).
    manager.frameLifecycleEvent('main', 'load');
    final frame = manager.mainFrame!;

    await frame.waitForURL('https://example.com/start');

    final globWait = frame.waitForURL('**/target?tab=*',
        timeout: const Duration(seconds: 1));
    manager.frameNavigatedWithinDocument(
        'main', 'https://example.com/target?tab=one');
    await globWait;

    final regexWait = frame.waitForURL(RegExp(r'/done$'),
        timeout: const Duration(seconds: 1));
    manager.frameNavigatedWithinDocument('main', 'https://example.com/done');
    await regexWait;
  });
}
