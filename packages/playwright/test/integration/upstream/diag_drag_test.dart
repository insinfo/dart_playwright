import 'dart:io';
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

const _track = '''() => {
  const events = [];
  const t0 = performance.now();
  for (const event of ['mousedown','mousemove','mouseup','mouseover','mouseenter','dragstart','click']) {
    document.documentElement.addEventListener(event, e => {
      events.push(event + ' at ' + e.clientX + ';' + e.clientY + ' trusted=' + e.isTrusted + ' buttons=' + e.buttons + ' t=' + Math.round(performance.now()-t0) + ' rs=' + document.readyState);
    }, false);
  }
  return events;
}''';

void main() {
  final engine = Platform.environment['DIAG_ENGINE'] ?? 'firefox';
  final n = int.parse(Platform.environment['DIAG_N'] ?? '100');
  test('diag drag $engine x$n', () async {
    final pw = await Playwright.create();
    final type = engine == 'firefox'
        ? pw.firefox
        : engine == 'webkit'
            ? pw.webkit
            : pw.chromium;
    final browser = await type.launch(headless: true);
    var failures = 0;
    for (var i = 0; i < n; i++) {
      final ctx = await browser.newContext();
      final page = await ctx.newPage();
      final h = await page.mainFrame().evaluateHandle(_track);
      await page.mouse.move(50, 50);
      await page.mouse.down();
      await page.mouse.move(100, 100);
      await page.mouse.up();
      final v = (await h.evaluate('(o) => o') as List).cast<String>();
      final short = v
          .where((e) =>
              e.startsWith('mouse') &&
              !e.startsWith('mouseover') &&
              !e.startsWith('mouseenter'))
          .map((e) => e.split(' trusted')[0])
          .toList();
      final ok = short.join('|') ==
          'mousemove at 50;50|mousedown at 50;50|mousemove at 100;100|mouseup at 100;100';
      if (!ok) {
        failures++;
        print('FAIL iter $i:\n   ${v.join('\n   ')}');
      }
      await ctx.close();
    }
    print('RESULT $engine failures=$failures/$n');
    await browser.close();
  }, timeout: Timeout(Duration(minutes: 20)));
}
