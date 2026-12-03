// `install-deps`: a tabela do nativeDeps.ts do upstream e a leitura do
// `apt-get install -s`. Sem instalar nada.
import 'package:playwright_core/src/registry/dependencies.dart';
import 'package:playwright_core/src/registry/native_deps.dart';
import 'package:test/test.dart';

void main() {
  group('dependencyGroupsFor', () {
    test('sem navegador sao todos, e tools vem sempre', () {
      expect(dependencyGroupsFor(const []),
          {'tools', 'chromium', 'firefox', 'webkit'});
    });

    test('o headless shell e do grupo do chromium; ffmpeg so traz tools', () {
      expect(dependencyGroupsFor(['chromium-headless-shell']),
          {'tools', 'chromium'});
      expect(dependencyGroupsFor(['ffmpeg']), {'tools'});
    });

    test('navegador desconhecido e erro', () {
      expect(() => dependencyGroupsFor(['opera']), throwsA(anything));
    });
  });

  group('linuxDependencyPackages', () {
    test('as distribuicoes do upstream tem as quatro listas', () {
      for (final build in [
        'ubuntu22.04',
        'ubuntu24.04',
        'ubuntu26.04',
        'debian12',
        'debian13'
      ]) {
        final info = linuxNativeDeps[build]!;
        for (final group in ['tools', 'chromium', 'firefox', 'webkit']) {
          expect(info[group], isNotEmpty, reason: '$build $group');
        }
      }
    });

    test('junta os grupos sem repetir', () {
      final packages = linuxDependencyPackages(
          'ubuntu24.04', {'tools', 'chromium', 'firefox', 'webkit'})!;
      expect(packages.toSet().length, packages.length);
      expect(packages, contains('xvfb'));
      expect(packages, contains('libnss3'));
    });

    test('distribuicao sem lista', () {
      expect(linuxDependencyPackages(null, {'tools'}), isNull);
      expect(linuxDependencyPackages('fedora41', {'tools'}), isNull);
    });
  });

  test('missingPackagesFromAptSimulation le as linhas Inst', () {
    const output = '''
Reading package lists...
Building dependency tree...
The following NEW packages will be installed:
  libfoo1 xvfb
Inst libfoo1 (1.0-1 Ubuntu:24.04/noble [arm64])
Inst xvfb (2:21.1.12-1ubuntu1 Ubuntu:24.04/noble [arm64])
Conf libfoo1 (1.0-1 Ubuntu:24.04/noble [arm64])
''';
    expect(missingPackagesFromAptSimulation(output), ['libfoo1', 'xvfb']);
  });
}
