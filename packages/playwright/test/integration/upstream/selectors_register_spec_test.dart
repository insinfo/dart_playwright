// Porte de tests/page/selectors-register.spec.ts.
//
// O upstream registra uma funcao (`createDummySelector`), que o cliente
// avalia como `(fn)()`; aqui o script e essa chamada, por extenso. Os motores
// registrados valem para o processo, como no upstream; o spec roda uma vez por
// navegador no mesmo processo, entao a partir do segundo navegador o registro
// ja existe e o erro de nome repetido e ignorado (como em
// page_dispatchevent_spec_test.dart).
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('selectors-register.spec.ts', (t) {
    Future<void> register(String name, String script) async {
      try {
        await t.playwright.selectors.register(name, script);
      } on ArgumentError catch (error) {
        if (!'${error.message}'.contains('already registered')) rethrow;
      }
    }

    test('textContent should be atomic', () async {
      await register('textContent', '''(() => ({
    query(root, selector) {
      const result = root.querySelector(selector);
      if (result)
        void Promise.resolve().then(() => result.textContent = 'modified');
      return result;
    },
    queryAll(root, selector) {
      const result = Array.from(root.querySelectorAll(selector));
      for (const e of result)
        void Promise.resolve().then(() => e.textContent = 'modified');
      return result;
    }
  }))()''');
      await t.page.goto('data:text/html,<div>Hello</div>');
      final tc = await t.page.textContent('textContent=div');
      expect(tc, 'Hello');
      expect(
          await t.page
              .evaluate("() => document.querySelector('div').textContent"),
          'modified');
    });

    test('innerText should be atomic', () async {
      await register('innerText', '''(() => ({
    query(root, selector) {
      const result = root.querySelector(selector);
      if (result)
        void Promise.resolve().then(() => result.textContent = 'modified');
      return result;
    },
    queryAll(root, selector) {
      const result = Array.from(root.querySelectorAll(selector));
      for (const e of result)
        void Promise.resolve().then(() => e.textContent = 'modified');
      return result;
    }
  }))()''');
      await t.page.goto('data:text/html,<div>Hello</div>');
      final tc = await t.page.innerText('innerText=div');
      expect(tc, 'Hello');
      expect(
          await t.page
              .evaluate("() => document.querySelector('div').innerText"),
          'modified');
    });

    test('innerHTML should be atomic', () async {
      await register('innerHTML', '''(() => ({
    query(root, selector) {
      const result = root.querySelector(selector);
      if (result)
        void Promise.resolve().then(() => result.textContent = 'modified');
      return result;
    },
    queryAll(root, selector) {
      const result = Array.from(root.querySelectorAll(selector));
      for (const e of result)
        void Promise.resolve().then(() => e.textContent = 'modified');
      return result;
    }
  }))()''');
      await t.page.goto('data:text/html,<div>Hello<span>world</span></div>');
      final tc = await t.page.innerHTML('innerHTML=div');
      expect(tc, 'Hello<span>world</span>');
      expect(
          await t.page
              .evaluate("() => document.querySelector('div').innerHTML"),
          'modified');
    });

    test('getAttribute should be atomic', () async {
      await register('getAttribute', '''(() => ({
    query(root, selector) {
      const result = root.querySelector(selector);
      if (result)
        void Promise.resolve().then(() => result.setAttribute('foo', 'modified'));
      return result;
    },
    queryAll(root, selector) {
      const result = Array.from(root.querySelectorAll(selector));
      for (const e of result)
        void Promise.resolve().then(() => e.setAttribute('foo', 'modified'));
      return result;
    }
  }))()''');
      await t.page.goto('data:text/html,<div foo=hello></div>');
      final tc = await t.page.getAttribute('getAttribute=div', 'foo');
      expect(tc, 'hello');
      expect(
          await t.page.evaluate(
              "() => document.querySelector('div').getAttribute('foo')"),
          'modified');
    });

    test('isVisible should be atomic', () async {
      await register('isVisible', '''(() => ({
    query(root, selector) {
      const result = root.querySelector(selector);
      if (result)
        void Promise.resolve().then(() => result.style.display = 'none');
      return result;
    },
    queryAll(root, selector) {
      const result = Array.from(root.querySelectorAll(selector));
      for (const e of result)
        void Promise.resolve().then(() => e.style.display = 'none');
      return result;
    }
  }))()''');
      await t.page.goto('data:text/html,<div>Hello</div>');
      final result = await t.page.isVisible('isVisible=div');
      expect(result, true);
      expect(
          await t.page
              .evaluate("() => document.querySelector('div').style.display"),
          'none');
    });

    test('should take java-style string', () async {
      const createDummySelector = '''{
    query(root, selector) {
      return root.querySelector(selector);
    },
    queryAll(root, selector) {
      return root.querySelectorAll(selector);
    }
  }''';
      await register('objectLiteral', createDummySelector);
      await t.page.goto('data:text/html,<div>Hello</div>');
      await t.page.textContent('objectLiteral=div');
    });
  });
}
