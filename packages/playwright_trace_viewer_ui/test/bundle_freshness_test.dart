// Part of the Dart port of the Playwright trace viewer UI.

/// O bundle versionado em `lib/assets` e o que o pacote publicado serve, e
/// ele so muda quando alguem roda `tool/build_ui.dart`. Este teste recalcula
/// o carimbo das fontes e compara com o que o build gravou: um bundle velho
/// reprova aqui, em vez de ir para o pub com uma interface que nao bate com o
/// codigo.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:playwright_trace_viewer_ui/src/server/viewer_assets.dart';
import 'package:test/test.dart';

Future<String> _packageRoot() async {
  final uri = await Isolate.resolvePackageUri(
      Uri.parse('package:playwright_trace_viewer_ui/'));
  return File.fromUri(uri!.resolve('..')).path;
}

void main() {
  test('o bundle de lib/assets foi gerado a partir das fontes atuais',
      () async {
    final root = await _packageRoot();
    final stamp = File('$root/lib/assets/$kStampFile');
    expect(stamp.existsSync(), isTrue, reason: 'lib/assets nao tem carimbo');
    expect(stamp.readAsStringSync().trim(), await viewerSourceStamp(root),
        reason: 'lib/assets esta desatualizado: rode '
            '`dart run tool/build_ui.dart` dentro de '
            'packages/playwright_trace_viewer_ui');
  });

  test('o bundle publicado oferece copiar a requisicao', () async {
    // O que o painel de detalhes da rede escreve nos botoes: se o bundle
    // nao tem estes textos, o pacote publicado nao tem o recurso.
    final root = await _packageRoot();
    final js = File('$root/lib/assets/main.dart.js').readAsStringSync();
    for (final label in [
      'Copy as cURL',
      'Copy as Fetch',
      'Copy as Playwright',
    ]) {
      expect(js, contains(label));
    }
    final css = File('$root/lib/assets/viewer.css').readAsStringSync();
    expect(css, contains('.copy-request-dropdown-menu'));
  });
}
