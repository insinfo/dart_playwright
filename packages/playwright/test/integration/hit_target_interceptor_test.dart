// O interceptador de hit target do upstream (injectedScript.ts
// #setupHitTargetInterceptor): o alvo do clique e conferido no proprio
// evento, nao so antes de mover o mouse.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream/page_specs_server.dart';

void main() {
  pageSpecs('hit target interceptor', (t) {
    // Um `:hover` que tira o botao de baixo do ponteiro: a primeira tentativa
    // cai no <div>, e a pagina nao pode ver esse clique.
    const content = '''
      <style>
        div:hover button { margin-left: 200px; }
      </style>
      <div><button onclick="window.clicked = (window.clicked || 0) + 1">
        click me</button></div>
      <script>
        window.targets = [];
        for (const type of ['mousedown', 'mouseup', 'click'])
          window.addEventListener(type,
              e => window.targets.push(type + ':' + e.target.nodeName));
      </script>
    ''';

    test('clique que cai em outro elemento e bloqueado e tentado de novo',
        () async {
      await t.page.setContent(content);
      await t.page.locator('button').click();
      expect(await t.page.evaluate('window.clicked'), 1);
      expect(await t.page.evaluate('window.targets'),
          ['mousedown:BUTTON', 'mouseup:BUTTON', 'click:BUTTON']);
    });

    test('force pula a conferencia e o clique vai para onde cair', () async {
      await t.page.setContent(content);
      await t.page.locator('button').click(force: true);
      expect(await t.page.evaluate('window.clicked'), isNull);
      expect(await t.page.evaluate('window.targets'),
          ['mousedown:DIV', 'mouseup:DIV', 'click:DIV']);
    });

    test('o log da chamada mostra quem interceptou e a nova tentativa',
        () async {
      await t.page.setContent('''
        <style>div:hover button { margin-left: 200px; }</style>
        <div><button>click me</button></div>
        <section style="position: fixed; inset: 0"></section>
      ''');
      final error = await t.page
          .locator('button')
          .click(timeout: const Duration(milliseconds: 1500))
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<PlaywrightTimeoutException>());
      expect('$error', contains('intercepts pointer events'));
    });

    // Com um listener, a acao espera o dialogo ser respondido (como no
    // upstream); depois disso, a conferencia do alvo nao pode travar.
    test('um alert aberto pelo clique nao trava a conferencia', () async {
      await t.page.setContent('<button onclick="alert(\'oi\'); '
          'window.clicked = (window.clicked || 0) + 1">click me</button>');
      final sub = t.page.onDialog.listen((dialog) => Future<void>.delayed(
          const Duration(milliseconds: 300), dialog.dismiss));
      addTearDown(sub.cancel);
      await t.page.locator('button').click();
      expect(await t.page.evaluate('window.clicked'), 1);
    });
  });
}
