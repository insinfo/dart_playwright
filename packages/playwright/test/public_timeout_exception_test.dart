// `package:playwright` e `dart:async` importados juntos, sem `hide`: o
// `TimeoutException` que o Playwright exporta e o proprio do `dart:async`, e
// o timeout do Playwright (`PlaywrightTimeoutException`) o implementa.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

void main() {
  late Playwright playwright;
  late Browser browser;
  late Page page;

  setUpAll(() async {
    playwright = await Playwright.create();
    browser = await playwright.chromium.launch(headless: true);
    page = await browser.newPage();
  });
  tearDownAll(() async => browser.close());

  test('on TimeoutException pega o timeout de uma acao', () async {
    await page.setContent('<div>sem botao</div>');
    Object? caught;
    try {
      await page.click('button', timeout: const Duration(milliseconds: 200));
    } on TimeoutException catch (error) {
      caught = error;
      expect(error.duration, const Duration(milliseconds: 200));
      expect(error.message, contains('Timeout 200ms exceeded'));
    }
    expect(caught, isA<PlaywrightTimeoutException>());
    expect(caught, isA<PlaywrightException>());
  });

  test('o TimeoutException do Future.timeout continua o de sempre', () async {
    await expectLater(
        Completer<void>().future.timeout(const Duration(milliseconds: 10)),
        throwsA(isA<TimeoutException>().having((e) => e, 'nao e do Playwright',
            isNot(isA<PlaywrightTimeoutException>()))));
  });
}
