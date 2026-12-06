import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:playwright_isomorphic/zip.dart';
import 'package:test/test.dart';

/// `trace`, `video` e `screenshot` de PlaywrightTestOptions (o
/// `use: { trace: 'retain-on-failure', ... }` do upstream), vistos de fora:
/// a suite de verdade roda num processo filho, porque so um teste que falhou
/// de verdade mostra o que fica guardado na falha.
void main() {
  test('trace, video e screenshot ficam conforme o modo e o resultado',
      () async {
    final lib = await Isolate.resolvePackageUri(
        Uri.parse('package:playwright_test/playwright_test.dart'));
    final pacote = Directory.fromUri(lib!.resolve('../'));
    final filho = '${pacote.path}test/child/artifacts_child.dart';
    final artefatos = Directory.systemTemp.createTempSync('pw-dart-artefatos-');
    addTearDown(() => artefatos.delete(recursive: true));

    final json = '${artefatos.path}${Platform.pathSeparator}relatorio.json';
    final resultado = await Process.run(
      Platform.resolvedExecutable,
      [
        'test',
        filho,
        '--concurrency=1',
        '-r',
        'expanded',
        '--no-color',
        '--file-reporter',
        'json:$json',
      ],
      workingDirectory: pacote.path,
      environment: {'PW_DART_ARTEFATOS': artefatos.path},
    );
    final saida = '${resultado.stdout}\n${resultado.stderr}';
    expect(saida, contains('+2 -3'), reason: saida);

    File arquivo(String teste, String nome) =>
        File('${artefatos.path}${Platform.pathSeparator}$teste-chromium'
            '${Platform.pathSeparator}$nome');

    // Falhou com retainOnFailure: trace e video guardados, e a mensagem
    // da falha diz onde estao.
    final trace = arquivo('falha-e-guarda-tudo', 'trace.zip');
    expect(trace.existsSync(), isTrue, reason: saida);
    final eventos = utf8
        .decode(ZipDecoder()
            .decodeBytes(trace.readAsBytesSync())
            .findFile('trace.trace')!
            .content)
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .map((l) => jsonDecode(l) as Map<String, dynamic>);
    expect(eventos.map((e) => e['method']), contains('mouseClick'));
    expect(eventos.where((e) => e['type'] == 'frame-snapshot'), isNotEmpty);
    final video = arquivo('falha-e-guarda-tudo', 'video.webm');
    expect(video.existsSync() && video.lengthSync() > 0, isTrue, reason: saida);
    expect(saida, contains('Trace: ${trace.path}'));
    expect(saida, contains('Video: ${video.path}'));
    expect(saida, contains('Screenshot of the failure:'));

    // Passou com retainOnFailure: nada fica.
    expect(
        Directory('${artefatos.path}${Platform.pathSeparator}'
                'passa-e-nao-guarda-nada-chromium')
            .existsSync(),
        isFalse);

    // on guarda mesmo passando, e o screenshot on tambem.
    expect(
        arquivo('passa-e-guarda-por-ser-on', 'trace.zip').existsSync(), isTrue);
    expect(
        File('${artefatos.path}${Platform.pathSeparator}'
                'passa-e-guarda-por-ser-on-chromium.png')
            .existsSync(),
        isTrue);

    // screenshot off: a falha nao fotografa.
    expect(
        File('${artefatos.path}${Platform.pathSeparator}'
                'falha-sem-screenshot-quando-off-chromium.png')
            .existsSync(),
        isFalse);
    expect(saida, contains('outra falha proposital'));
    // Outro erro sai com o proprio texto, sem um `Bad state:` a mais.
    expect(saida, isNot(contains('Bad state: Bad state:')));

    // Um expect que falha com artefatos continua TestFailure (falha, nao
    // erro) e o stack ainda aponta a linha do teste, nao o fixtures.dart.
    final linhas = File(filho).readAsLinesSync();
    final linhaDoExpect =
        linhas.indexWhere((l) => l.contains('expect(1, 2);')) + 1;
    final eventos2 = File(json)
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty)
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();
    final id = eventos2.firstWhere((e) =>
        e['type'] == 'testStart' &&
        (e['test']['name'] as String)
            .endsWith('expect que falha continua falha'))['test']['id'];
    final erro =
        eventos2.firstWhere((e) => e['type'] == 'error' && e['testID'] == id);
    expect(erro['isFailure'], isTrue, reason: '$erro');
    expect(erro['error'], startsWith('Expected: <2>'), reason: '$erro');
    expect(erro['error'], contains('Screenshot of the failure:'));
    expect(erro['error'], contains('Trace: '));
    expect(erro['stackTrace'], contains('artifacts_child.dart $linhaDoExpect'),
        reason: '$erro');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
