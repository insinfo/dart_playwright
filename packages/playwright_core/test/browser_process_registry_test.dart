import 'dart:io';

import 'package:playwright_core/src/transport/browser_process_registry.dart';
import 'package:test/test.dart';

void main() {
  group('BrowserProcessRegistry', () {
    tearDown(() {
      for (final pid in BrowserProcessRegistry.livePids.toList()) {
        BrowserProcessRegistry.unregister(pid);
      }
    });

    // Uma assinatura de ProcessSignal.watch viva segura a VM do Dart: um
    // programa que fechou todos os navegadores nunca terminava.
    test('solta os sinais quando o ultimo navegador sai', () {
      BrowserProcessRegistry.register(-101, () {});
      BrowserProcessRegistry.register(-102, () {});
      expect(BrowserProcessRegistry.watchedSignals,
          contains(ProcessSignal.sigint));

      BrowserProcessRegistry.unregister(-101);
      expect(BrowserProcessRegistry.watchedSignals, isNotEmpty,
          reason: 'ainda ha um navegador vivo');

      BrowserProcessRegistry.unregister(-102);
      expect(BrowserProcessRegistry.watchedSignals, isEmpty);
    });

    test('killAll tambem solta os sinais', () {
      var mortos = 0;
      BrowserProcessRegistry.register(-103, () => mortos++);
      BrowserProcessRegistry.killAll();
      expect(mortos, 1);
      expect(BrowserProcessRegistry.watchedSignals, isEmpty);
    });

    test('volta a assinar num lancamento seguinte', () {
      BrowserProcessRegistry.register(-104, () {});
      BrowserProcessRegistry.unregister(-104);
      BrowserProcessRegistry.register(-105, () {});
      expect(BrowserProcessRegistry.watchedSignals,
          contains(ProcessSignal.sigint));
    });
  });
}
