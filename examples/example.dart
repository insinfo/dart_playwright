// Exemplo minimo: dart run examples/example.dart
//
// A pagina e servida por este proprio processo, entao o exemplo roda sem
// internet e nao depende de um site de terceiros continuar igual.
import 'dart:io';

import 'package:playwright/playwright.dart';

const _pagina = '''
<!doctype html>
<title>Playwright Dart</title>
<h1>Ola do Dart</h1>
<p id="msg"></p>
<script>document.getElementById('msg').textContent = 'gerado por JavaScript';</script>
''';

Future<void> main() async {
  // 0. Um servidor local com a pagina do exemplo
  final servidor = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  servidor.listen((request) {
    request.response
      ..headers.contentType = ContentType.html
      ..write(_pagina)
      ..close();
  });

  print('Iniciando Playwright Dart...');

  // 1. Inicializa o Playwright
  final playwright = await Playwright.create();

  // 2. Lanca o Chromium localmente em modo headless
  print('Iniciando o Chromium...');
  final browser = await playwright.chromium.launch(headless: true);

  try {
    // 3. Cria um novo contexto (sessao isolada) e uma nova aba
    final context = await browser.newContext();
    final page = await context.newPage();

    // 4. Navega para a pagina
    await page.goto('http://localhost:${servidor.port}/');

    // 5. Extrai o titulo
    print('Titulo da pagina: ${await page.title()}');

    // 6. Le o <h1> com um locator, que espera o elemento aparecer
    print('Texto do H1: ${await page.locator('h1').textContent()}');

    // 7. Executa JavaScript na pagina
    final msg =
        await page.evaluate("() => document.getElementById('msg').textContent");
    print('Texto gerado na pagina: $msg');
  } finally {
    print('Fechando navegador...');
    await browser.close();
    await servidor.close(force: true);
  }
}
