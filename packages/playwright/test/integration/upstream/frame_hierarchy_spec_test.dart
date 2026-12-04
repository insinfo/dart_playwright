// Porte de tests/page/frame-hierarchy.spec.ts.
//
// Os `page.on('frameattached' | 'framenavigated' | 'framedetached')` do
// upstream vem dos streams `onFrameAttached`/`onFrameNavigated`/
// `onFrameDetached`. Os `Frame` do porte nao sao instancias canonicas: o
// `toBe` do upstream vira igualdade (`==` compara o frame do core).
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

List<String> _dumpFrames(Frame frame, [String indentation = '']) {
  var description = frame.url();
  if (frame.name().isNotEmpty) description += ' (${frame.name()})';
  final result = ['$indentation$description'];
  final childFrames = frame.childFrames().toList();
  childFrames.sort((a, b) {
    if (a.url() != b.url()) return a.url().compareTo(b.url()) < 0 ? -1 : 1;
    return a.name().compareTo(b.name()) < 0 ? -1 : 1;
  });
  for (final child in childFrames) {
    result.addAll(_dumpFrames(child, '    $indentation'));
  }
  return result;
}

void main() {
  pageSpecs('frame-hierarchy.spec.ts', (t) {
    Page page() => t.page;

    /// Assina [stream] ate o fim do teste.
    void listen<T>(Stream<T> stream, void Function(T) onData) {
      final sub = stream.listen(onData);
      addTearDown(sub.cancel);
    }

    test('should handle nested frames @smoke', () async {
      await page().goto('${t.server.PREFIX}/frames/nested-frames.html');
      expect(_dumpFrames(page().mainFrame()), [
        '${t.server.PREFIX}/frames/nested-frames.html',
        '    ${t.server.PREFIX}/frames/frame.html (aframe)',
        '    ${t.server.PREFIX}/frames/two-frames.html (2frames)',
        '        ${t.server.PREFIX}/frames/frame.html (dos)',
        '        ${t.server.PREFIX}/frames/frame.html (uno)',
      ]);
    });

    test('should send events when frames are manipulated dynamically',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      // validate frameattached events
      final attachedFrames = <Frame>[];
      listen(page().onFrameAttached, attachedFrames.add);
      await attachFrame(page(), 'frame1', './assets/frame.html');
      expect(attachedFrames.length, 1);
      expect(attachedFrames[0].url(), contains('/assets/frame.html'));

      // validate framenavigated events
      final navigatedFrames = <Frame>[];
      listen(page().onFrameNavigated, navigatedFrames.add);
      await page().evaluate('''() => {
        const frame = document.getElementById('frame1');
        frame.src = './empty.html';
        return new Promise(x => frame.onload = x);
      }''');
      expect(navigatedFrames.length, 1);
      expect(navigatedFrames[0].url(), t.server.EMPTY_PAGE);

      // validate framedetached events
      final detachedFrames = <Frame>[];
      listen(page().onFrameDetached, detachedFrames.add);
      await detachFrame(page(), 'frame1');
      expect(detachedFrames.length, 1);
      expect(detachedFrames[0].isDetached(), true);
    });

    test('should send "framenavigated" when navigating on anchor URLs',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await Future.wait([
        page().goto('${t.server.EMPTY_PAGE}#foo'),
        page().waitForEvent<Frame>('framenavigated'),
      ]);
      expect(page().url(), '${t.server.EMPTY_PAGE}#foo');
    });

    test('should persist mainFrame on cross-process navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final mainFrame = page().mainFrame();
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      expect(page().mainFrame() == mainFrame, isTrue);
    });

    test('should not send attach/detach events for main frame', () async {
      var hasEvents = false;
      listen(page().onFrameAttached, (_) => hasEvents = true);
      listen(page().onFrameDetached, (_) => hasEvents = true);
      await page().goto(t.server.EMPTY_PAGE);
      expect(hasEvents, false);
    });

    test('should detach child frames on navigation', () async {
      var attachedFrames = <Frame>[];
      var detachedFrames = <Frame>[];
      var navigatedFrames = <Frame>[];
      listen(page().onFrameAttached, (f) => attachedFrames.add(f));
      listen(page().onFrameDetached, (f) => detachedFrames.add(f));
      listen(page().onFrameNavigated, (f) => navigatedFrames.add(f));
      await page().goto('${t.server.PREFIX}/frames/nested-frames.html');
      expect(attachedFrames.length, 4);
      expect(detachedFrames.length, 0);
      expect(navigatedFrames.length, 5);

      attachedFrames = [];
      detachedFrames = [];
      navigatedFrames = [];
      await page().goto(t.server.EMPTY_PAGE);
      expect(attachedFrames.length, 0);
      expect(detachedFrames.length, 4);
      expect(navigatedFrames.length, 1);
    });

    test('should support framesets', () async {
      var attachedFrames = <Frame>[];
      var detachedFrames = <Frame>[];
      var navigatedFrames = <Frame>[];
      listen(page().onFrameAttached, (f) => attachedFrames.add(f));
      listen(page().onFrameDetached, (f) => detachedFrames.add(f));
      listen(page().onFrameNavigated, (f) => navigatedFrames.add(f));
      await page().goto('${t.server.PREFIX}/frames/frameset.html');
      expect(attachedFrames.length, 4);
      expect(detachedFrames.length, 0);
      expect(navigatedFrames.length, 5);

      attachedFrames = [];
      detachedFrames = [];
      navigatedFrames = [];
      await page().goto(t.server.EMPTY_PAGE);
      expect(attachedFrames.length, 0);
      expect(detachedFrames.length, 4);
      expect(navigatedFrames.length, 1);
    });

    test('should report frame from-inside shadow DOM', () async {
      await page().goto('${t.server.PREFIX}/shadow.html');
      await page().evaluate('''async url => {
        const frame = document.createElement('iframe');
        frame.src = url;
        document.body.shadowRoot.appendChild(frame);
        await new Promise(x => frame.onload = x);
      }''', arg: t.server.EMPTY_PAGE);
      expect(page().frames().length, 2);
      expect(page().frames()[1].url(), t.server.EMPTY_PAGE);
    });

    test('should report frame.name()', () async {
      await attachFrame(page(), 'theFrameId', t.server.EMPTY_PAGE);
      await page().evaluate('''url => {
        const frame = document.createElement('iframe');
        frame.name = 'theFrameName';
        frame.src = url;
        document.body.appendChild(frame);
        return new Promise(x => frame.onload = x);
      }''', arg: t.server.EMPTY_PAGE);
      expect(page().frames()[0].name(), '');
      expect(page().frames()[1].name(), 'theFrameId');
      expect(page().frames()[2].name(), 'theFrameName');
    });

    test('should report frame.parent()', () async {
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame2', t.server.EMPTY_PAGE);
      expect(page().frames()[0].parentFrame(), isNull);
      expect(page().frames()[1].parentFrame(), page().mainFrame());
      expect(page().frames()[2].parentFrame(), page().mainFrame());
    });

    test('should report different frame instance when frame re-attaches',
        () async {
      final frame1 = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await page().evaluate('''() => {
        window['frame'] = document.querySelector('#frame1');
        window['frame'].remove();
      }''');
      expect(frame1.isDetached(), true);
      final [frame2 as Frame, _] = await Future.wait([
        page().waitForEvent<Frame>('frameattached'),
        page().evaluate("() => document.body.appendChild(window['frame'])"),
      ]);
      expect(frame2.isDetached(), false);
      expect(frame1, isNot(frame2));
    });

    test('should refuse to display x-frame-options:deny iframe', () async {
      t.server.setRoute('/x-frame-options-deny.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.headers.set('X-Frame-Options', 'DENY');
        res.write('<!DOCTYPE html><html><head><title>login</title></head>'
            '<body style="background-color: red;"><p>dangerous login page'
            '</p></body></html>');
        await res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);
      final refusalText = Completer<String>();
      listen(page().onConsole, (msg) {
        if (RegExp('Refused to display', caseSensitive: false)
                .hasMatch(msg.text()) &&
            !refusalText.isCompleted) {
          refusalText.complete(msg.text());
        }
      });
      await page().setContent('<iframe src="${t.server.CROSS_PROCESS_PREFIX}'
          '/x-frame-options-deny.html"></iframe>');
      expect(
          await refusalText.future,
          matches(RegExp(
              "Refused to display .* in a frame because it set "
              "'X-Frame-Options' to 'deny'.",
              caseSensitive: false)));
    }, skip: t.isFirefox ? 'upstream pula no firefox' : null);

    test('should return frame.page()', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      expect(page().mainFrame().page(), same(page()));
      expect(page().mainFrame().childFrames()[0].page(), same(page()));
    });
  });
}
