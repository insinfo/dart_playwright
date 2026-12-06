import 'dart:io';

import 'package:playwright_test/playwright_test.dart';

/// Uma suite com um teste que **tem de falhar**, para `artifacts_test.dart`
/// conferir de fora o que `trace`, `video` e `screenshot` deixaram em disco.
/// Nao termina em `_test.dart`: `dart test` nao a pega sozinho.
final artefatos = Platform.environment['PW_DART_ARTEFATOS']!;

void main() {
  playwrightGroup('artefatos', () {
    playwrightTest('falha e guarda tudo', (t) async {
      await t.page.setContent('<button>ok</button>');
      await t.page.mouse.click(5, 5);
      throw StateError('falha proposital');
    },
        options: PlaywrightTestOptions(
          artifactsPath: artefatos,
          trace: TraceMode.retainOnFailure,
          video: VideoMode.retainOnFailure,
        ));

    playwrightTest('passa e nao guarda nada', (t) async {
      await t.page.setContent('<p>ok</p>');
    },
        options: PlaywrightTestOptions(
          artifactsPath: artefatos,
          trace: TraceMode.retainOnFailure,
          video: VideoMode.retainOnFailure,
        ));

    playwrightTest('passa e guarda por ser on', (t) async {
      await t.page.setContent('<p>ok</p>');
    },
        options: PlaywrightTestOptions(
          artifactsPath: artefatos,
          trace: TraceMode.on,
          screenshot: ScreenshotMode.on,
        ));

    playwrightTest('expect que falha continua falha', (t) async {
      await t.page.setContent('<p>ok</p>');
      expect(1, 2); // linha do expect: artifacts_test.dart confere o stack
    },
        options: PlaywrightTestOptions(
          artifactsPath: artefatos,
          trace: TraceMode.retainOnFailure,
        ));

    playwrightTest('falha sem screenshot quando off', (t) async {
      throw StateError('outra falha proposital');
    },
        options: PlaywrightTestOptions(
          artifactsPath: artefatos,
          screenshot: ScreenshotMode.off,
        ));
  });
}
