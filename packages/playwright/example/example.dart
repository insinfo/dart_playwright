// Run with:
//   dart run playwright install chromium
//   dart run example/example.dart
//
// The page is served from this process, so the example works offline and
// does not depend on a third-party site staying the same.
import 'dart:io';

import 'package:playwright/playwright.dart';

const _home = '''
<!doctype html>
<title>Playwright for Dart</title>
<h1>Hello from Dart</h1>
<label>Name <input name="name"></label>
<button onclick="document.querySelector('output').textContent =
  'Hi, ' + document.querySelector('input').value">Greet</button>
<output></output>
<a href="/about" target="_blank">About</a>
<script>console.log('page ready')</script>
''';

const _about = '<!doctype html><title>About</title><p>Opened in a popup.</p>';

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) {
    request.response
      ..headers.contentType = ContentType.html
      ..write(request.uri.path == '/about' ? _about : _home)
      ..close();
  });
  final url = 'http://localhost:${server.port}/';

  final playwright = await Playwright.create();
  final browser = await playwright.chromium.launch(headless: true);

  try {
    final context = await browser.newContext(
      viewport: (width: 1280, height: 720),
    );
    final page = await context.newPage();

    // Events are streams. A dialog nobody subscribes to is dismissed
    // automatically, so an unexpected alert() cannot hang the script.
    page.onConsole.listen((message) {
      print('console [${message.type()}] ${message.text()}');
    });
    page.onPageError.listen((error) {
      print('uncaught ${error.name}: ${error.message}');
    });

    await page.goto(url);
    print('title: ${await page.title()}');
    print('heading: ${await page.getByRole('heading').textContent()}');

    // Locators wait for the element to be actionable before acting.
    await page.getByLabel('Name').fill('Ada');
    await page.getByRole('button', name: 'Greet').click();
    print('output: ${await page.locator('output').textContent()}');

    // Start the wait before the action that triggers it, or the popup may
    // open before anybody is listening.
    final popup = page.waitForPopup(timeout: const Duration(seconds: 10));
    await page.getByRole('link', name: 'About').click();
    print('popup: ${await (await popup).title()}');
  } finally {
    await browser.close();
    await server.close(force: true);
  }
}
