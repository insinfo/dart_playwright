// Porte de tests/page/page-dialog.spec.ts.
//
// `page.on('dialog' | 'dialogclosed')` sao os streams `onDialog` e
// `onDialogClosed`; o `waitForEvent('dialogclosed')` e o
// `onDialogClosed.first`. O `window.builtins.setTimeout` do upstream e o
// `setTimeout` da pagina: o porte nao instala `builtins`. Os `expect` de
// dentro dos handlers viram verificacoes depois da chamada, porque um
// `expect` falho dentro de um listener nao chegaria ao teste.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-dialog.spec.ts', (t) {
    Page page() => t.page;

    /// `page.on('dialog', handler)`, desligado ao fim do teste.
    void onDialog(void Function(Dialog dialog) handler) {
      final sub = page().onDialog.listen(handler);
      addTearDown(sub.cancel);
    }

    test('should fire', () async {
      final seen = <Dialog>[];
      onDialog((dialog) {
        seen.add(dialog);
        unawaited(dialog.accept());
      });
      await page().evaluate("() => alert('yo')");
      expect(seen, hasLength(1));
      expect(seen[0].type, 'alert');
      expect(seen[0].defaultValue, '');
      expect(seen[0].message, 'yo');
    });

    test('should fire dialogclosed when dialog is accepted', () async {
      final closed = <Dialog>[];
      final sub = page().onDialogClosed.listen(closed.add);
      addTearDown(sub.cancel);
      Dialog? opened;
      onDialog((dialog) {
        opened = dialog;
        unawaited(dialog.accept());
      });
      await page().evaluate("() => alert('yo')");
      await expectPoll(() async => closed.length, 1);
      expect(closed[0], opened);
      // Perform some roundtrips to ensure the event does not fire twice.
      await page().evaluate('() => 1');
      await page().evaluate('() => 1');
      expect(closed.length, 1);
    });

    test('should fire dialogclosed when dialog is dismissed', () async {
      final closedPromise = page().onDialogClosed.first;
      onDialog((dialog) => unawaited(dialog.dismiss()));
      await page().evaluate("() => confirm('boolean?')");
      final dialog = await closedPromise;
      expect(dialog.type, 'confirm');
      expect(dialog.message, 'boolean?');
    });

    test('should fire dialogclosed for auto-dismissed dialogs', () async {
      final closedPromise = page().onDialogClosed.first;
      await page().evaluate("() => alert('yo')");
      final dialog = await closedPromise;
      expect(dialog.message, 'yo');
    });

    test('should allow accepting prompts @smoke', () async {
      final seen = <Dialog>[];
      onDialog((dialog) {
        seen.add(dialog);
        unawaited(dialog.accept('answer!'));
      });
      final result = await page().evaluate("() => prompt('question?', 'yes.')");
      expect(seen, hasLength(1));
      expect(seen[0].type, 'prompt');
      expect(seen[0].defaultValue, 'yes.');
      expect(seen[0].message, 'question?');
      expect(result, 'answer!');
    });

    test('should dismiss the prompt', () async {
      onDialog((dialog) => unawaited(dialog.dismiss()));
      final result = await page().evaluate("() => prompt('question?')");
      expect(result, isNull);
    });

    test('should accept the confirm prompt', () async {
      onDialog((dialog) {
        unawaited(dialog.accept());
      });
      final result = await page().evaluate("() => confirm('boolean?')");
      expect(result, true);
    });

    test('should dismiss the confirm prompt', () async {
      onDialog((dialog) {
        unawaited(dialog.dismiss());
      });
      final result = await page().evaluate("() => confirm('boolean?')");
      expect(result, false);
    });

    test('should be able to close context with open alert', () async {
      final alertPromise = page().onDialog.first;
      await page().evaluate('''() => {
        setTimeout(() => alert('hello'), 0);
      }''');
      await alertPromise;
    });

    test('should handle multiple alerts', () async {
      onDialog((dialog) {
        unawaited(dialog.accept().catchError((Object e) {}));
      });
      await page().setContent('''
        <p>Hello World</p>
        <script>
          alert('Please dismiss this dialog');
          alert('Please dismiss this dialog');
          alert('Please dismiss this dialog');
        </script>
      ''');
      expect(await page().textContent('p'), 'Hello World');
    });

    test('should handle multiple confirms', () async {
      onDialog((dialog) {
        unawaited(dialog.accept().catchError((Object e) {}));
      });
      await page().setContent('''
        <p>Hello World</p>
        <script>
          confirm('Please confirm me?');
          confirm('Please confirm me?');
          confirm('Please confirm me?');
        </script>
      ''');
      expect(await page().textContent('p'), 'Hello World');
    });

    test('should auto-dismiss the prompt without listeners', () async {
      final result = await page().evaluate("() => prompt('question?')");
      expect(result, isNull);
    });

    test('should auto-dismiss the alert without listeners', () async {
      await page().setContent(
          '<div onclick="window.alert(123); window._clicked=true">Click me</div>');
      await page().click('div');
      expect(await page().evaluate('window._clicked'), true);
    });
  });
}
