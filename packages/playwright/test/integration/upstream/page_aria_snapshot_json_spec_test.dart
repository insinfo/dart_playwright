// Porte de tests/page/page-aria-snapshot-json.spec.ts.
//
// O `ariaSnapshotJSON()` devolve o `AriaSnapshotJSON` do upstream como
// `List<Object>`: os nos sao mapas e o texto dentro de `children` e `String`.
// `findNode` e o helper do spec.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

typedef NodeJSON = Map<String, dynamic>;

NodeJSON? findNode(
    List<Object?> nodes, bool Function(NodeJSON node) predicate) {
  for (final node in nodes) {
    if (node is String) continue;
    final map = node as NodeJSON;
    if (predicate(map)) return map;
    final result =
        findNode((map['children'] as List<Object?>?) ?? const [], predicate);
    if (result != null) return result;
  }
  return null;
}

void main() {
  pageSpecs('page-aria-snapshot-json.spec.ts', (t) {
    test('should snapshot roles, names and text', () async {
      final page = t.page;
      await page.setContent('''
    <h1>title</h1>
    <ul aria-label="my list">
      <li>one</li>
      <li>two</li>
    </ul>
  ''');
      expect(await page.ariaSnapshotJSON(), [
        {'role': 'heading', 'name': 'title', 'level': 1},
        {
          'role': 'list',
          'name': 'my list',
          'children': [
            {'role': 'listitem', 'text': 'one'},
            {'role': 'listitem', 'text': 'two'},
          ],
        },
      ]);
    });

    test('should snapshot flags as properties', () async {
      final page = t.page;
      await page.setContent('''
    <input type="checkbox" title="Check" checked>
    <button disabled>Click</button>
  ''');
      expect(await page.ariaSnapshotJSON(), [
        {'role': 'checkbox', 'name': 'Check', 'checked': true},
        {'role': 'button', 'name': 'Click', 'disabled': true},
      ]);
    });

    test('should snapshot link url and textbox value', () async {
      final page = t.page;
      await page.setContent('''
    <a href="https://example.com/">Link</a>
    <input title="Input" value="hello">
  ''');
      expect(await page.ariaSnapshotJSON(), [
        {'role': 'link', 'name': 'Link', 'url': 'https://example.com/'},
        {'role': 'textbox', 'name': 'Input', 'text': 'hello'},
      ]);
    });

    test('should snapshot text fragments in children', () async {
      final page = t.page;
      await page.setContent('<p>Hello <a href="/link">world</a> again</p>');
      expect(await page.ariaSnapshotJSON(), [
        {
          'role': 'paragraph',
          'children': [
            'Hello',
            {'role': 'link', 'name': 'world', 'url': '/link'},
            'again',
          ],
        },
      ]);
    });

    test('should snapshot top-level text fragments as text nodes', () async {
      final page = t.page;
      await page.setContent('Hello <button>One</button> again');
      expect(await page.ariaSnapshotJSON(), [
        {'role': 'text', 'text': 'Hello'},
        {'role': 'button', 'name': 'One'},
        {'role': 'text', 'text': 'again'},
      ]);
    });

    test('should generate refs in ai mode', () async {
      final page = t.page;
      await page.setContent('''
    <button>One</button>
    <button>Two</button>
  ''');
      expect(await page.ariaSnapshotJSON(mode: AriaSnapshotMode.ai), [
        {
          'role': 'generic',
          'active': true,
          'ref': 'e1',
          'children': [
            {'role': 'button', 'name': 'One', 'ref': 'e2'},
            {'role': 'button', 'name': 'Two', 'ref': 'e3'},
          ],
        },
      ]);
      await expectLocator(page.locator('aria-ref=e2')).toHaveText('One');
    });

    test('should mark clickable elements with cursor in ai mode', () async {
      final page = t.page;
      await page.setContent('<button style="cursor: pointer">One</button>');
      final json = await page.ariaSnapshotJSON(mode: AriaSnapshotMode.ai);
      final button = findNode(json, (node) => node['role'] == 'button');
      expect(button?['cursor'], 'pointer');
    });

    test('should snapshot iframes in ai mode', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Hello</h1>
    <iframe srcdoc="<button>In frame</button>"></iframe>
  ''');
      final json = await page.ariaSnapshotJSON(mode: AriaSnapshotMode.ai);
      final iframe = findNode(json, (node) => node['role'] == 'iframe');
      expect(iframe?['ref'], isNotNull);
      expect(iframe?['ref'], isNot(''));
      final button = findNode(iframe!['children'] as List<Object?>,
          (node) => node['role'] == 'button');
      expect(button?['name'], 'In frame');
      expect(button?['ref'], matches(RegExp(r'^f\d+e\d+$')));
    });

    test('should limit depth', () async {
      final page = t.page;
      await page.setContent('<ul><li><button>One</button></li></ul>');
      expect(await page.ariaSnapshotJSON(depth: 1), [
        {
          'role': 'list',
          'children': [
            {'role': 'listitem'},
          ],
        },
      ]);
    });

    test('should include boxes when requested', () async {
      final page = t.page;
      await page.setContent('<button>One</button>');
      final json = await page.ariaSnapshotJSON(boxes: true);
      final button = findNode(json, (node) => node['role'] == 'button');
      expect(button?['box'], {
        'x': isA<num>(),
        'y': isA<num>(),
        'width': isA<num>(),
        'height': isA<num>(),
      });
      expect(button!['box']['width'], greaterThan(0));
      expect(button['box']['height'], greaterThan(0));
    });

    test('should snapshot a locator', () async {
      final page = t.page;
      await page.setContent('''
    <h1>title</h1>
    <ul>
      <li>one</li>
      <li>two</li>
    </ul>
  ''');
      expect(await page.locator('ul').ariaSnapshotJSON(), [
        {
          'role': 'list',
          'children': [
            {'role': 'listitem', 'text': 'one'},
            {'role': 'listitem', 'text': 'two'},
          ],
        },
      ]);
    });
  });
}
