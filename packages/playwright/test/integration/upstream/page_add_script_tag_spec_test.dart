// Porte de tests/page/page-add-script-tag.spec.ts.
//
// `addScriptTag` do porte recebe parametros nomeados; 'should throw an error
// if no options are provided' chama sem nenhum (o upstream passa uma string
// em vez do objeto).
//
// injectedfile.js, csp.html e es6/* nao estao em test/assets; o teste os
// serve com o conteudo do upstream, e os arquivos lidos por `path` sao
// escritos numa pasta temporaria `assets/`.
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _injectedFile = '''window.__injected = 42;
window.injected = 123;
window.__injectedError = new Error('hi');
''';

const _csp =
    '''<meta http-equiv="Content-Security-Policy" content="default-src 'self'">
<script type='text/javascript'>window.__inlineScriptValue = 42;</script>";''';

const _es6Import = '''import num from './es6module.js';
window.__es6injected = num;
''';

const _es6PathImport = '''import num from './es6/es6module.js';
window.__es6injected = num;
''';

const _es6Module = 'export default 42;\n';

void main() {
  pageSpecs('page-add-script-tag.spec.ts', (t) {
    Page page() => t.page;
    late Directory assetsDir;

    /// O `asset()` do upstream: o caminho de um arquivo em `assets/`.
    String asset(String name) =>
        '${assetsDir.path}${Platform.pathSeparator}$name';

    setUpAll(() async {
      final tmp = await Directory.systemTemp.createTemp('pw_script_tag');
      assetsDir = Directory('${tmp.path}${Platform.pathSeparator}assets');
      File(asset('injectedfile.js'))
        ..createSync(recursive: true)
        ..writeAsStringSync(_injectedFile);
      File(asset('es6/es6pathimport.js'))
        ..createSync(recursive: true)
        ..writeAsStringSync(_es6PathImport);
    });

    tearDownAll(() => assetsDir.parent.delete(recursive: true));

    setUp(() {
      const js = 'application/javascript';
      t.server.setContent('/injectedfile.js', _injectedFile, js);
      t.server.setContent('/csp.html', _csp, 'text/html');
      t.server.setContent('/es6/es6import.js', _es6Import, js);
      t.server.setContent('/es6/es6pathimport.js', _es6PathImport, js);
      t.server.setContent('/es6/es6module.js', _es6Module, js);
    });

    test('should throw an error if no options are provided', () async {
      Object? error;
      try {
        await page().addScriptTag();
      } catch (e) {
        error = e;
      }
      expect(
          '$error',
          contains(
              'Provide an object with a `url`, `path` or `content` property'));
    });

    test('should work with a url', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final scriptHandle = await page().addScriptTag(url: '/injectedfile.js');
      expect(scriptHandle.asElement(), isNotNull);
      expect(await page().evaluate("() => window['__injected']"), 42);
    });

    test('should work with a url and type=module', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().addScriptTag(url: '/es6/es6import.js', type: 'module');
      expect(await page().evaluate("() => window['__es6injected']"), 42);
    });

    test('should work with a path and type=module', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page()
          .addScriptTag(path: asset('es6/es6pathimport.js'), type: 'module');
      await page().waitForFunction('window.__es6injected');
      expect(await page().evaluate("() => window['__es6injected']"), 42);
    });

    test('should work with a content and type=module', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().addScriptTag(
          content:
              "import num from '/es6/es6module.js';window.__es6injected = num;",
          type: 'module');
      await page().waitForFunction('window.__es6injected');
      expect(await page().evaluate("() => window['__es6injected']"), 42);
    });

    test('should throw an error if loading from url fail', () async {
      await page().goto(t.server.EMPTY_PAGE);
      Object? error;
      try {
        await page().addScriptTag(url: '/nonexistfile.js');
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
    });

    test('should work with a path', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final scriptHandle =
          await page().addScriptTag(path: asset('injectedfile.js'));
      expect(scriptHandle.asElement(), isNotNull);
      expect(await page().evaluate("() => window['__injected']"), 42);
    });

    test('should include sourceURL when path is provided', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().addScriptTag(path: asset('injectedfile.js'));
      final result =
          await page().evaluate("() => window['__injectedError'].stack");
      expect(
          result, contains('assets${Platform.pathSeparator}injectedfile.js'));
    }, skip: t.isWebKit ? 'o upstream pula no WebKit' : false);

    test('should work with content', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final scriptHandle =
          await page().addScriptTag(content: 'window["__injected"] = 35;');
      expect(scriptHandle.asElement(), isNotNull);
      expect(await page().evaluate("() => window['__injected']"), 35);
    });

    test('should throw when added with content to the CSP page', () async {
      // Firefox fires onload for blocked script before it issues the CSP
      // console error.
      await page().goto('${t.server.PREFIX}/csp.html');
      Object? error;
      try {
        await page().addScriptTag(content: 'window["__injected"] = 35;');
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
    });

    test('should throw when added with URL to the CSP page', () async {
      await page().goto('${t.server.PREFIX}/csp.html');
      Object? error;
      try {
        await page().addScriptTag(
            url: '${t.server.CROSS_PROCESS_PREFIX}/injectedfile.js');
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
    });

    test('should throw a nice error when the request fails', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final url = '${t.server.PREFIX}/this_does_not_exist.js';
      final error = await errorOf(page().addScriptTag(url: url));
      expect('$error', contains(url));
    });
  });
}
