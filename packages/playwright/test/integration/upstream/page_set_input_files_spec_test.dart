// Porte de tests/page/page-set-input-files.spec.ts.
//
// O porte tem `Page.setInputFiles(sel, paths)` e `Locator.setInputFiles`,
// mas nao `ElementHandle.setInputFiles` nem arquivos em memoria (buffer);
// os testes que dependem deles ficam pulados.
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noHandle = 'API ausente: ElementHandle.setInputFiles';
const _noBuffer = 'API ausente: setInputFiles com arquivo em memoria (buffer)';

void main() {
  pageSpecs('page-set-input-files.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();

    for (final name in [
      'should upload the file',
      'should upload a folder',
      'should upload a folder and throw for multiple directories',
      'should throw if a directory and files are passed',
      'should throw when uploading a folder in a normal file upload input',
      'should throw when uploading a file in a directory upload input',
      'should upload a file after popup',
      'should upload large file',
      'should throw an error if the file does not exist',
      'should upload large file with relative path',
      'should upload the file with spaces in name',
    ]) {
      test(name, () {}, skip: _noHandle);
    }

    test('should work @smoke', () async {
      await page().setContent('<input type=file>');
      await page()
          .setInputFiles('input', [t.server.asset('file-to-upload.txt')]);
      expect(
          await main().evalOnSelector('input', '(input) => input.files.length'),
          1);
      expect(
          await main()
              .evalOnSelector('input', '(input) => input.files[0].name'),
          'file-to-upload.txt');
    });

    test('should set from memory', () {}, skip: _noBuffer);

    test('should work with CSP', () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.set('Content-Security-Policy', 'default-src "none"');
        await t.server.serveFile(req.raw);
      });
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<input type=file>');
      await page()
          .setInputFiles('input', [t.server.asset('file-to-upload.txt')]);
      expect(
          await main().evalOnSelector('input', '(input) => input.files.length'),
          1);
      expect(
          await main()
              .evalOnSelector('input', '(input) => input.files[0].name'),
          'file-to-upload.txt');
    });

    test('should detect mime type', () {},
        skip: 'Sem equivalente: o servidor de teste do porte nao interpreta '
            'multipart/form-data (formidable)');
    test('should not trim big uploaded files', () {},
        skip: 'Sem equivalente: o servidor de teste do porte nao interpreta '
            'multipart/form-data (formidable)');
    test('should emit input and change events', () {}, skip: _noHandle);
    test('input event.composed should be true and cross shadow dom boundary',
        () {},
        skip: _noBuffer);

    test('input should trigger events when files changed second time',
        () async {
      await page().setContent('<input type=file multiple=true/>');
      final input = page().locator('input');
      final events = await input.evaluateHandle('''(e) => {
    const events = [];
    e.addEventListener('input', () => events.push('input'));
    e.addEventListener('change', () => events.push('change'));
    return events;
  }''');
      await input.setInputFiles([t.server.asset('file-to-upload.txt')]);
      expect(
          await input.evaluate('(e) => e.files[0].name'), 'file-to-upload.txt');
      expect(await events.evaluate('(e) => e'), ['input', 'change']);
      await events.evaluate('(e) => e.length = 0');
      await input.setInputFiles([t.server.asset('pptr.png')]);
      expect(await input.evaluate('(e) => e.files[0].name'), 'pptr.png');
      expect(await events.evaluate('(e) => e'), ['input', 'change']);
    });

    test('should preserve lastModified timestamp', () async {
      await page().setContent('<input type=file multiple=true/>');
      final input = page().locator('input');
      const files = ['file-to-upload.txt', 'file-to-upload-2.txt'];
      await input.setInputFiles([for (final f in files) t.server.asset(f)]);
      expect(
          await input.evaluate('(e) => [...e.files].map(f => f.name)'), files);
      final timestamps = (await input
              .evaluate('(e) => [...e.files].map(f => f.lastModified)') as List)
          .cast<num>();
      final expected = [
        for (final f in files)
          File(t.server.asset(f)).statSync().modified.millisecondsSinceEpoch
      ];
      for (var i = 0; i < timestamps.length; i++) {
        expect((timestamps[i] - expected[i]).abs(), lessThanOrEqualTo(1000),
            reason: 'expected: $expected; actual: $timestamps');
      }
    });
  });
}
