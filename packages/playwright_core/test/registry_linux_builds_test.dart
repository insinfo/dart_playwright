import 'package:playwright_core/src/registry/host_platform.dart';
import 'package:playwright_core/src/registry/registry.dart';
import 'package:test/test.dart';

String _osRelease(String id, String? version) =>
    'NAME="x"\nID=$id\n${version == null ? '' : 'VERSION_ID="$version"\n'}';

void main() {
  group('HostPlatform.linuxBuildFor', () {
    // As regras do `calculatePlatform` do upstream (utils/hostPlatform.ts).
    final cases = <(String, String?), String?>{
      ('ubuntu', '20.04'): null,
      ('ubuntu', '22.04'): 'ubuntu22.04',
      ('ubuntu', '23.10'): 'ubuntu22.04',
      ('ubuntu', '24.04'): 'ubuntu24.04',
      ('ubuntu', '25.10'): 'ubuntu24.04',
      ('ubuntu', '26.04'): 'ubuntu26.04',
      ('pop', '24.04'): 'ubuntu24.04',
      ('linuxmint', '21.3'): 'ubuntu22.04',
      ('linuxmint', '22'): 'ubuntu24.04',
      ('debian', '11'): null,
      ('debian', '12'): 'debian12',
      ('debian', '13'): 'debian13',
      ('debian', null): 'debian13',
      ('fedora', '41'): 'ubuntu24.04',
    };
    cases.forEach((key, expected) {
      test('${key.$1} ${key.$2} -> $expected', () {
        expect(
            HostPlatform.linuxBuildFor(_osRelease(key.$1, key.$2)), expected);
      });
    });
  });

  group('linuxDownloadPath', () {
    test('WebKit por distribuicao e arquitetura', () {
      expect(linuxDownloadPath('webkit', 'ubuntu22.04', false),
          'builds/webkit/%s/webkit-ubuntu-22.04.zip');
      expect(linuxDownloadPath('webkit', 'ubuntu24.04', true),
          'builds/webkit/%s/webkit-ubuntu-24.04-arm64.zip');
      expect(linuxDownloadPath('webkit', 'debian13', false),
          'builds/webkit/%s/webkit-debian-13.zip');
    });

    test('o Firefox do Ubuntu 26.04 e o do 24.04, como no upstream', () {
      expect(linuxDownloadPath('firefox', 'ubuntu26.04', false),
          'builds/firefox/%s/firefox-ubuntu-24.04.zip');
    });

    test('distribuicao sem build', () {
      expect(linuxDownloadPath('webkit', null, false), isNull);
    });
  });
}
