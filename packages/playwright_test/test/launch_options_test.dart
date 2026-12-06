// `PlaywrightTestOptions.launchOptions`: o que vai para o `BrowserType.launch`
// do navegador dos testes (o `use.launchOptions` do upstream).
@TestOn('mac-os || linux')
library;

import 'dart:io';

import 'package:playwright_test/playwright_test.dart';

void main() {
  const userAgent = 'agente-de-teste/1.0';

  // Um executavel que deixa uma marca e passa a vez ao Chromium de verdade:
  // se a marca aparece, foi ele que o teste lancou. O caminho tem de existir
  // ja ao montar as opcoes; o binario real so se sabe no setUpAll.
  final temporary = Directory.systemTemp.createTempSync('pw-launch-options');
  final marker = File('${temporary.path}/lancado');
  final realPath = File('${temporary.path}/real');
  final wrapper = File('${temporary.path}/chromium')
    ..writeAsStringSync('#!/bin/sh\n'
        'touch "${marker.path}"\n'
        'exec "\$(cat "${realPath.path}")" "\$@"\n');

  setUpAll(() async {
    await Process.run('chmod', ['+x', wrapper.path]);
    final playwright = await Playwright.create();
    realPath.writeAsStringSync(playwright.chromium.executablePath());
  });

  tearDownAll(() async {
    await temporary.delete(recursive: true);
  });

  playwrightGroup('launchOptions', () {
    playwrightTest('args chegam ao navegador', (t) async {
      expect(await t.page.evaluate('() => navigator.userAgent'), userAgent);
    },
        options: const PlaywrightTestOptions(
          artifactsPath: null,
          launchOptions: LaunchOptions(args: ['--user-agent=$userAgent']),
        ));

    playwrightTest('executablePath escolhe o binario', (t) async {
      expect(marker.existsSync(), isTrue);
      await t.page.setContent('<p>ok</p>');
      await expectLocator(t.page.locator('p')).toHaveText('ok');
    },
        options: PlaywrightTestOptions(
          artifactsPath: null,
          launchOptions: LaunchOptions(executablePath: wrapper.path),
        ));
  });
}
