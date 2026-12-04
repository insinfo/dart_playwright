// Porte de tests/page/page-add-style-tag.spec.ts.
//
// `addStyleTag` do porte recebe parametros nomeados; 'should throw an error
// if no options are provided' chama sem nenhum (o upstream passa uma string
// em vez do objeto).
//
// injectedstyle.css e csp.html nao estao em test/assets; o teste os serve
// com o conteudo do upstream, e o arquivo lido por `path` e escrito numa
// pasta temporaria `assets/`.
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _injectedStyle = '''body {
  background-color: red;
}
''';

const _csp =
    '''<meta http-equiv="Content-Security-Policy" content="default-src 'self'">
<script type='text/javascript'>window.__inlineScriptValue = 42;</script>";''';

const _bodyBackground =
    "window.getComputedStyle(document.querySelector('body'))"
    ".getPropertyValue('background-color')";

void main() {
  pageSpecs('page-add-style-tag.spec.ts', (t) {
    Page page() => t.page;
    late Directory assetsDir;

    /// O `asset()` do upstream: o caminho de um arquivo em `assets/`.
    String asset(String name) =>
        '${assetsDir.path}${Platform.pathSeparator}$name';

    setUpAll(() async {
      final tmp = await Directory.systemTemp.createTemp('pw_style_tag');
      assetsDir = Directory('${tmp.path}${Platform.pathSeparator}assets');
      File(asset('injectedstyle.css'))
        ..createSync(recursive: true)
        ..writeAsStringSync(_injectedStyle);
    });

    tearDownAll(() => assetsDir.parent.delete(recursive: true));

    setUp(() {
      t.server.setContent('/injectedstyle.css', _injectedStyle, 'text/css');
      t.server.setContent('/csp.html', _csp, 'text/html');
    });

    test('should throw an error if no options are provided', () async {
      Object? error;
      try {
        await page().addStyleTag();
      } catch (e) {
        error = e;
      }
      expect(
          '$error',
          contains(
              'Provide an object with a `url`, `path` or `content` property'));
    });

    test('should work with a url @smoke', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final styleHandle = await page().addStyleTag(url: '/injectedstyle.css');
      expect(styleHandle.asElement(), isNotNull);
      expect(await page().evaluate(_bodyBackground), 'rgb(255, 0, 0)');
    });

    test('should throw an error if loading from url fail', () async {
      await page().goto(t.server.EMPTY_PAGE);
      Object? error;
      try {
        await page().addStyleTag(url: '/nonexistfile.js');
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
    });

    test('should work with a path', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final styleHandle =
          await page().addStyleTag(path: asset('injectedstyle.css'));
      expect(styleHandle.asElement(), isNotNull);
      expect(await page().evaluate(_bodyBackground), 'rgb(255, 0, 0)');
    });

    test('should include sourceURL when path is provided', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().addStyleTag(path: asset('injectedstyle.css'));
      final styleHandle = await page().querySelector('style');
      final styleContent =
          await page().evaluate('style => style.innerHTML', arg: styleHandle);
      expect(styleContent,
          contains('assets${Platform.pathSeparator}injectedstyle.css'));
    });

    test('should work with content', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final styleHandle = await page()
          .addStyleTag(content: 'body { background-color: green; }');
      expect(styleHandle.asElement(), isNotNull);
      expect(await page().evaluate(_bodyBackground), 'rgb(0, 128, 0)');
    });

    test('should throw when added with content to the CSP page', () async {
      await page().goto('${t.server.PREFIX}/csp.html');
      Object? error;
      try {
        await page().addStyleTag(content: 'body { background-color: green; }');
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
    });

    test('should throw when added with URL to the CSP page', () async {
      await page().goto('${t.server.PREFIX}/csp.html');
      Object? error;
      try {
        await page().addStyleTag(
            url: '${t.server.CROSS_PROCESS_PREFIX}/injectedstyle.css');
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
    });
  });
}
