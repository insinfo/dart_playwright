// O WebKit do macOS 14 fica na r2251, a ultima que o CDN tem para ele, como
// o `revisionOverrides` do browsers.json do upstream. Sem rede: so a escolha
// da revisao e do zip.
import 'package:playwright_core/src/registry/registry.dart';
import 'package:test/test.dart';

void main() {
  final webkit = BrowserRegistry().getDescriptor('webkit')!;

  group('revisao do WebKit por plataforma', () {
    test('macOS 14 fica na 2251', () {
      expect(webkit.effectiveRevision('mac14'), '2251');
      expect(webkit.effectiveRevision('mac14-arm64'), '2251');
    });

    test('macOS 15 e 26, Linux e Windows ficam na revisao principal', () {
      for (final platform in [
        'mac15',
        'mac15-arm64',
        'mac26-arm64',
        'ubuntu24.04-x64',
        'win64',
      ]) {
        expect(webkit.effectiveRevision(platform), webkit.revision,
            reason: platform);
      }
      expect(webkit.revision, isNot('2251'));
    });
  });

  group('macWebKitDownloadPath', () {
    test('o zip segue a versao do sistema e a arquitetura', () {
      expect(macWebKitDownloadPath('2251', 14, true),
          'builds/webkit/2251/webkit-mac-14-arm64.zip');
      expect(macWebKitDownloadPath('2251', 14, false),
          'builds/webkit/2251/webkit-mac-14.zip');
      expect(macWebKitDownloadPath('2364', 15, true),
          'builds/webkit/2364/webkit-mac-15-arm64.zip');
      expect(macWebKitDownloadPath('2364', 27, true),
          'builds/webkit/2364/webkit-mac-26-arm64.zip');
    });
  });
}
