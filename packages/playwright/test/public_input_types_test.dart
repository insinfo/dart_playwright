// Os tipos de `page.keyboard`, `page.mouse` e `page.touchscreen` saem do
// import publico, para que um helper possa recebe-los como parametro.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

Future<void> _typeWith(Keyboard keyboard) => keyboard.type('ok');
Future<void> _moveWith(Mouse mouse) => mouse.move(1, 1);
Future<void> _tapWith(Touchscreen touchscreen) => touchscreen.tap(1, 1);

void main() {
  test('Keyboard, Mouse e Touchscreen sao nomeaveis pelo import publico',
      () async {
    final playwright = await Playwright.create();
    final browser = await playwright.chromium.launch(headless: true);
    addTearDown(browser.close);
    final context = await browser.newContext(hasTouch: true);
    final page = await context.newPage();
    await page.setContent('<input autofocus>');
    await page.focus('input');

    final Keyboard keyboard = page.keyboard;
    final Mouse mouse = page.mouse;
    final Touchscreen touchscreen = page.touchscreen;
    await _typeWith(keyboard);
    await _moveWith(mouse);
    await _tapWith(touchscreen);
    expect(await page.inputValue('input'), 'ok');
  });
}
