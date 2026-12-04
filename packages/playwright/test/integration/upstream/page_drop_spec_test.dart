// Porte de tests/page/page-drop.spec.ts.
//
// O porte nao tem `Locator.drop({ files, data })`: todos os testes ficam
// pulados. Cada corpo monta a zona de drop do upstream e guarda a chamada
// original num comentario, para virar o teste de verdade quando a API
// existir.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noDrop = 'API: Locator.drop({files, data}) nao existe';

Future<void> _setupDropzone(Page page) async {
  await page.setContent('''
    <style>#dropzone { width: 300px; height: 200px; border: 2px dashed #888; }</style>
    <div id="dropzone"></div>
    <script>
      window.__dropInfo = null;
      const zone = document.getElementById('dropzone');
      zone.addEventListener('dragenter', e => e.preventDefault());
      zone.addEventListener('dragover', e => e.preventDefault());
      zone.addEventListener('drop', async e => {
        e.preventDefault();
        const files = [];
        for (const file of e.dataTransfer.files)
          files.push({ name: file.name, type: file.type, size: file.size, text: await file.text() });
        const data = {};
        for (const t of e.dataTransfer.types) {
          if (t !== 'Files')
            data[t] = e.dataTransfer.getData(t);
        }
        window.__dropInfo = { files, data };
      });
    </script>
  ''');
}

// ignore: unused_element
Future<dynamic> _getDropInfo(Page page) async =>
    jsonValue(await page.waitForFunction('() => window.__dropInfo'));

void main() {
  pageSpecs('page-drop.spec.ts', (t) {
    Page page() => t.page;

    test('should drop a file payload', () async {
      await _setupDropzone(page());
      // await page.locator('#dropzone').drop({
      //   files: { name: 'note.txt', mimeType: 'text/plain', buffer: Buffer.from('hello') },
      // });
      // expect(await getDropInfo(page)).toEqual({
      //   files: [{ name: 'note.txt', type: 'text/plain', size: 5, text: 'hello' }],
      //   data: {},
      // });
    }, skip: _noDrop);

    test('should drop multiple file payloads', () async {
      await _setupDropzone(page());
      // await page.locator('#dropzone').drop({ files: [
      //   { name: 'a.txt', mimeType: 'text/plain', buffer: Buffer.from('AAA') },
      //   { name: 'b.txt', mimeType: 'text/plain', buffer: Buffer.from('BB') },
      // ] });
      // expect(info.files.map(f => [f.name, f.text]))
      //     .toEqual([['a.txt', 'AAA'], ['b.txt', 'BB']]);
    }, skip: _noDrop);

    test('should drop a file by local path', () async {
      await _setupDropzone(page());
      // await fs.promises.writeFile(filePath, 'path-content');
      // await page.locator('#dropzone').drop({ files: filePath });
      // expect(info.files).toHaveLength(1);
      // expect(info.files[0].name).toBe('hello.txt');
      // expect(info.files[0].text).toBe('path-content');
    }, skip: _noDrop);

    test('should drop clipboard-like data', () async {
      await _setupDropzone(page());
      // await page.locator('#dropzone').drop({ data: {
      //   'text/plain': 'hello world',
      //   'text/uri-list': 'https://example.com',
      // } });
      // expect(info.files).toEqual([]);
      // expect(info.data['text/plain']).toBe('hello world');
      // expect(info.data['text/uri-list']).toBe('https://example.com');
    }, skip: _noDrop);

    test('should drop files and data together', () async {
      await _setupDropzone(page());
      // await page.locator('#dropzone').drop({
      //   files: { name: 'mix.txt', mimeType: 'text/plain', buffer: Buffer.from('mix') },
      //   data: { 'text/plain': 'label' },
      // });
      // expect(info.files[0].text).toBe('mix');
      // expect(info.data['text/plain']).toBe('label');
    }, skip: _noDrop);

    test('should throw when target does not accept drop', () async {
      // Dropzone without preventDefault on dragover.
      await page().setContent('''
        <div id="dropzone" style="width: 200px; height: 100px;"></div>
      ''');
      // await expect(page.locator('#dropzone').drop({
      //   data: { 'text/plain': 'nope' },
      // })).rejects.toThrow(/drop target did not accept the drop/i);
    }, skip: _noDrop);

    test('should throw when neither files nor data provided', () async {
      await _setupDropzone(page());
      // await expect(page.locator('#dropzone').drop({}))
      //     .rejects.toThrow(/At least one of "files" or "data"/);
    }, skip: _noDrop);
  });
}
