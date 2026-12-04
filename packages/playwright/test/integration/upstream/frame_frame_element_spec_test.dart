// Porte de tests/page/frame-frame-element.spec.ts.
//
// `frame.frameElement()` devolve `ElementHandle?` no porte; os testes usam
// `!` onde o upstream conta com o handle. Os `Frame` do porte nao sao
// instancias canonicas: o `toBe` do upstream vira igualdade (`==` compara o
// frame do core), como em elementhandle_content_frame_spec_test.dart.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('frame-frame-element.spec.ts', (t) {
    Page page() => t.page;

    test('should work @smoke', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame1 = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame2', t.server.EMPTY_PAGE);
      final frame3 = await attachFrame(page(), 'frame3', t.server.EMPTY_PAGE);
      final frame1handle1 = (await page().querySelector('#frame1'))!;
      final frame1handle2 = await frame1.frameElement();
      final frame3handle1 = (await page().querySelector('#frame3'))!;
      final frame3handle2 = await frame3.frameElement();
      expect(
          await frame1handle1.evaluate('(a, b) => a === b', arg: frame1handle2),
          true);
      expect(
          await frame3handle1.evaluate('(a, b) => a === b', arg: frame3handle2),
          true);
      expect(
          await frame1handle1.evaluate('(a, b) => a === b', arg: frame3handle1),
          false);
    });

    test('should work with contentFrame', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final handle = (await frame.frameElement())!;
      final contentFrame = await handle.contentFrame();
      expect(contentFrame, frame);
    });

    test('should work with frameset', () async {
      await page().goto('${t.server.PREFIX}/frames/frameset.html');
      final frameElement1 = (await page().querySelector('frame'))!;
      final frame = (await frameElement1.contentFrame())!;
      final frameElement2 = await frame.frameElement();
      expect(
          await frameElement1.evaluate('(a, b) => a === b', arg: frameElement2),
          true);
    });

    test('should throw when detached', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame1 = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await page().evalOnSelector('#frame1', 'e => e.remove()');
      final error = await errorOf(frame1.frameElement());
      expect(error.toString(), contains('Frame has been detached.'));
    });

    test('should work inside closed shadow root', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
    <div id=framecontainer>
    </div>
    <script>
      const iframe = document.createElement('iframe');
      iframe.setAttribute('name', 'myframe');
      iframe.setAttribute('srcdoc', 'find me');
      const div = document.getElementById('framecontainer');
      const host = div.attachShadow({ mode: 'closed' });
      host.appendChild(iframe);
    </script>
  ''');

      final frame = page().frames()[1];
      final element = (await frame.frameElement())!;
      expect(await element.getAttribute('name'), 'myframe');
    });

    test('should work inside declarative shadow root', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
    <div>
      <template shadowrootmode="open">
        <iframe name="myframe" srcdoc="<h1>Hi!</h1>"></iframe>
        <slot></slot>
      </template>
      <span>footer</span>
    </div>
  ''');
      final frame = page().frames()[1];
      final element = (await frame.frameElement())!;
      expect(await element.getAttribute('name'), 'myframe');
    });
  });
}
