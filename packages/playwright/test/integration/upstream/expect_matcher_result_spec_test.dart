// Porte de tests/page/expect-matcher-result.spec.ts.
//
// O `e.matcherResult` do upstream e o `matcherResult` do `ExpectError` de
// package:playwright_test; `toMap()` devolve os campos presentes (os
// `undefined` do upstream ficam de fora), que o `toEqual` do upstream compara
// como `equals` aqui. `expect.stringContaining` vira `contains`,
// `expect.any(Array)` e `expect.any(String)` viram `isA`.
//
// O `toHaveScreenshot('screenshot-sanity.png')` compara com as imagens do
// upstream, copiadas sem mudanca de
// tests/page/expect-matcher-result.spec.ts-snapshots. Neste porte o arquivo
// de saida leva o nome da imagem de referencia (com o motor:
// `screenshot-sanity-chromium-actual.png`), nao o nome pedido, entao o
// `actual`/`diff` e conferido com o motor no meio.
//
// O `e.toString()` de um `Error` em JS e `Error: <mensagem>`; o do
// `ExpectError` e a mensagem, entao o texto comparado comeca nela.
import 'dart:io';

import 'package:playwright_test/playwright_test.dart'
    show ExpectError, expectLocator, expectPage;
import 'package:test/test.dart';

import 'page_specs_server.dart';

String stripAnsi(String text) =>
    text.replaceAll(RegExp(r'\x1B\[[0-9;]*[A-Za-z]'), '');

Future<ExpectError> expectErrorOf(Future<void> future) async =>
    await errorOf(future) as ExpectError;

/// O `matcherResult` como mapa, com a mensagem sem cores.
Map<String, Object?> matcherResultOf(ExpectError e) {
  final map = e.matcherResult.toMap();
  map['message'] = stripAnsi(map['message'] as String);
  return map;
}

Matcher regExp(String pattern) =>
    isA<RegExp>().having((r) => r.pattern, 'pattern', pattern);

const ms1 = Duration(milliseconds: 1);

void main() {
  pageSpecs('expect-matcher-result.spec.ts', (t) {
    test('toMatchText-based assertions should have matcher result', () async {
      final page = t.page;
      await page.setContent('<div id=node>Text content</div>');
      final locator = page.locator('#node');

      {
        final e = await expectErrorOf(
            expectLocator(locator).toHaveText(RegExp('Text2'), timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'Text content',
          'expected': regExp('Text2'),
          'message': contains('expect(locator).toHaveText(expected) failed'),
          'name': 'toHaveText',
          'pass': false,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).toHaveText(expected) failed

Locator: locator('#node')
Expected pattern: /Text2/
Received string:  "Text content"
Timeout: 1ms

Call log'''));
      }

      {
        final e = await expectErrorOf(expectLocator(locator)
            .not
            .toHaveText(RegExp('Text'), timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'Text content',
          'expected': regExp('Text'),
          'message':
              contains('expect(locator).not.toHaveText(expected) failed'),
          'name': 'toHaveText',
          'pass': true,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });
        expect(stripAnsi(e.toString()), contains('''
expect(locator).not.toHaveText(expected) failed

Locator: locator('#node')
Expected pattern: not /Text/
Received string: "Text content"
Timeout: 1ms

Call log'''));
      }
    });

    test('toBeTruthy-based assertions should have matcher result', () async {
      final page = t.page;
      await page.setContent('<div id=node>Text content</div>');

      {
        final e = await expectErrorOf(
            expectLocator(page.locator('#node2')).toBeVisible(timeout: ms1));
        expect(matcherResultOf(e), {
          'expected': 'visible',
          'message': contains('expect(locator).toBeVisible() failed'),
          'name': 'toBeVisible',
          'pass': false,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).toBeVisible() failed

Locator: locator('#node2')
Expected: visible
Timeout: 1ms
Error: element(s) not found

Call log:
'''));
      }

      {
        final e = await expectErrorOf(
            expectLocator(page.locator('#node')).not.toBeVisible(timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'visible',
          'expected': 'visible',
          'message': contains('expect(locator).not.toBeVisible() failed'),
          'name': 'toBeVisible',
          'pass': true,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).not.toBeVisible() failed

Locator:  locator('#node')
Expected: not visible
Received: visible
Timeout:  1ms

Call log:
'''));
      }
    });

    test('toEqual-based assertions should have matcher result', () async {
      final page = t.page;
      await page.setContent('<div id=node>Text content</div>');

      {
        final e = await expectErrorOf(
            expectLocator(page.locator('#node2')).toHaveCount(1, timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 0,
          'expected': 1,
          'message': contains('expect(locator).toHaveCount(expected) failed'),
          'name': 'toHaveCount',
          'pass': false,
          'log': isA<List>(),
          'timeout': 1,
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).toHaveCount(expected) failed

Locator:  locator('#node2')
Expected: 1
Received: 0
Timeout:  1ms

Call log'''));
      }

      {
        final e = await expectErrorOf(expectLocator(page.locator('#node'))
            .not
            .toHaveCount(1, timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 1,
          'expected': 1,
          'message':
              contains('expect(locator).not.toHaveCount(expected) failed'),
          'name': 'toHaveCount',
          'pass': true,
          'log': isA<List>(),
          'timeout': 1,
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).not.toHaveCount(expected) failed

Locator:  locator('#node')
Expected: not 1
Received: 1
Timeout:  1ms

Call log'''));
      }
    });

    test('toBeChecked({ checked }) should have expected', () async {
      final page = t.page;
      await page.setContent('''
    <input id=checked type=checkbox checked></input>
    <input id=unchecked type=checkbox></input>
  ''');

      {
        final e = await expectErrorOf(expectLocator(page.locator('#unchecked'))
            .toBeChecked(timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'unchecked',
          'expected': 'checked',
          'message': contains('expect(locator).toBeChecked() failed'),
          'name': 'toBeChecked',
          'pass': false,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).toBeChecked() failed

Locator:  locator('#unchecked')
Expected: checked
Received: unchecked
Timeout:  1ms

Call log'''));
      }

      {
        final e = await expectErrorOf(expectLocator(page.locator('#checked'))
            .not
            .toBeChecked(timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'checked',
          'expected': 'checked',
          'message': contains('expect(locator).not.toBeChecked() failed'),
          'name': 'toBeChecked',
          'pass': true,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).not.toBeChecked() failed

Locator:  locator('#checked')
Expected: not checked
Received: checked
Timeout:  1ms

Call log'''));
      }

      {
        final e = await expectErrorOf(expectLocator(page.locator('#checked'))
            .toBeChecked(checked: false, timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'checked',
          'expected': 'unchecked',
          'message': contains(
              'expect(locator).toBeChecked({ checked: false }) failed'),
          'name': 'toBeChecked',
          'pass': false,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).toBeChecked({ checked: false }) failed

Locator:  locator('#checked')
Expected: unchecked
Received: checked
Timeout:  1ms

Call log'''));
      }

      {
        final e = await expectErrorOf(expectLocator(page.locator('#unchecked'))
            .not
            .toBeChecked(checked: false, timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'unchecked',
          'expected': 'unchecked',
          'message': contains(
              'expect(locator).not.toBeChecked({ checked: false }) failed'),
          'name': 'toBeChecked',
          'pass': true,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).not.toBeChecked({ checked: false }) failed

Locator:  locator('#unchecked')
Expected: not unchecked
Received: unchecked
Timeout:  1ms

Call log'''));
      }

      {
        final e = await expectErrorOf(expectLocator(page.locator('#unchecked'))
            .toBeChecked(indeterminate: true, timeout: ms1));
        expect(matcherResultOf(e), {
          'actual': 'unchecked',
          'expected': 'indeterminate',
          'message': contains(
              'expect(locator).toBeChecked({ indeterminate: true }) failed'),
          'name': 'toBeChecked',
          'pass': false,
          'log': isA<List>(),
          'timeout': 1,
          'ariaSnapshot': isA<String>(),
        });

        expect(stripAnsi(e.toString()), contains('''
expect(locator).toBeChecked({ indeterminate: true }) failed

Locator:  locator('#unchecked')
Expected: indeterminate
Received: unchecked
Timeout:  1ms

Call log'''));
      }
    });

    test('toHaveScreenshot should populate matcherResult', () async {
      final page = t.page;
      await page.setViewportSize(500, 500);
      await page.goto(t.server.EMPTY_PAGE);
      final outputDir = Directory.systemTemp.createTempSync('pw-matcher-');
      addTearDown(() => outputDir.deleteSync(recursive: true));
      final e = await expectErrorOf(expectPage(page).toHaveScreenshot(
          upstreamSnapshotPath('expect-matcher-result.spec.ts',
              'screenshot-sanity.png', t.browserName),
          outputDir: outputDir.path));

      expect(matcherResultOf(e), {
        'attachments': [isA<Object>(), isA<Object>(), isA<Object>()],
        'actual': contains('screenshot-sanity-${t.browserName}-actual'),
        'expected': contains('screenshot-sanity-'),
        'diff': contains('screenshot-sanity-${t.browserName}-diff'),
        'message': contains('expect(page).toHaveScreenshot(expected)'),
        'name': 'toHaveScreenshot',
        'pass': false,
        'log': isA<List>(),
      });

      expect(stripAnsi(e.toString()), contains('''
expect(page).toHaveScreenshot(expected) failed

  23362 pixels (ratio 0.10 of all image pixels) are different.
'''));
    });
  });
}
