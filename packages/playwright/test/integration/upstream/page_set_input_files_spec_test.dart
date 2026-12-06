// Porte de tests/page/page-set-input-files.spec.ts.
//
// O upload lido no servidor (formidable no upstream) usa o `parseMultipart`
// do servidor de teste.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-set-input-files.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();

    // O `testInfo.outputDir` do upstream: um diretorio por teste.
    Directory? output;
    Directory outputDir() =>
        output ??= Directory.systemTemp.createTempSync('pw-upload-');
    tearDown(() {
      output?.deleteSync(recursive: true);
      output = null;
    });

    test('should upload the file', () async {
      await page().goto('${t.server.PREFIX}/input/fileupload.html');
      final input = (await page().querySelector('input'))!;
      await input.setInputFiles([t.server.asset('file-to-upload.txt')]);
      expect(
          await input.evaluate('(e) => e.files[0].name'), 'file-to-upload.txt');
      expect(await input.evaluate('''(e) => {
    const reader = new FileReader();
    const promise = new Promise(fulfill => reader.onload = fulfill);
    reader.readAsText(e.files[0]);
    return promise.then(() => reader.result);
  }'''), 'contents of the file');
    });

    test('should upload the file with spaces in name', () async {
      await page().goto('${t.server.PREFIX}/input/fileupload.html');
      final input = (await page().querySelector('input'))!;
      await input.setInputFiles([t.server.asset('file to upload.txt')]);
      expect(
          await input.evaluate('(e) => e.files[0].name'), 'file to upload.txt');
      expect(await input.evaluate('''(e) => {
    const reader = new FileReader();
    const promise = new Promise(fulfill => reader.onload = fulfill);
    reader.readAsText(e.files[0]);
    return promise.then(() => reader.result);
  }'''), 'contents of the file');
    });

    test('should upload a file after popup', () async {
      await page().goto('${t.server.PREFIX}/input/fileupload.html');
      final popupFuture = page().waitForPopup();
      await page().evaluate(
          '() => { window["__popup"] = window.open("about:blank"); }');
      await (await popupFuture).close();
      final input = (await page().querySelector('input'))!;
      await input.setInputFiles([t.server.asset('file-to-upload.txt')]);
      expect(
          await input.evaluate('(e) => e.files[0].name'), 'file-to-upload.txt');
    });

    test('should throw an error if the file does not exist', () async {
      await page().goto('${t.server.PREFIX}/input/fileupload.html');
      final input = (await page().querySelector('input'))!;
      final error =
          await errorOf(input.setInputFiles(['i actually do not exist.txt']));
      expect('$error', contains('i actually do not exist.txt'));
    });

    test('should upload a folder', () async {
      await page().goto('${t.server.PREFIX}/input/folderupload.html');
      final input = (await page().querySelector('input'))!;
      final dir = p.join(outputDir().path, 'file-upload-test');
      Directory(p.join(dir, 'sub-dir')).createSync(recursive: true);
      File(p.join(dir, 'file1.txt')).writeAsStringSync('file1 content');
      File(p.join(dir, 'file2')).writeAsStringSync('file2 content');
      File(p.join(dir, 'sub-dir', 'really.txt'))
          .writeAsStringSync('sub-dir file content');
      await input.setInputFiles(dir);
      final webkitRelativePaths = (await input.evaluate(
              '(e) => [...e.files].map(f => f.webkitRelativePath)') as List)
          .cast<String>();
      expect(webkitRelativePaths.toSet(), {
        'file-upload-test/sub-dir/really.txt',
        'file-upload-test/file1.txt',
        'file-upload-test/file2',
      });
      for (var i = 0; i < webkitRelativePaths.length; i++) {
        final content = await input.evaluate('''(e) => {
      const reader = new FileReader();
      const promise = new Promise(fulfill => reader.onload = fulfill);
      reader.readAsText(e.files[$i]);
      return promise.then(() => reader.result);
    }''');
        expect(content,
            File(p.join(dir, '..', webkitRelativePaths[i])).readAsStringSync());
      }
    });

    test('should upload a folder and throw for multiple directories', () async {
      await page().goto('${t.server.PREFIX}/input/folderupload.html');
      final input = (await page().querySelector('input'))!;
      final dir = p.join(outputDir().path, 'file-upload-test');
      Directory(p.join(dir, 'folder1')).createSync(recursive: true);
      File(p.join(dir, 'folder1', 'file1.txt'))
          .writeAsStringSync('file1 content');
      Directory(p.join(dir, 'folder2')).createSync(recursive: true);
      File(p.join(dir, 'folder2', 'file2.txt'))
          .writeAsStringSync('file2 content');
      final error = await errorOf(input
          .setInputFiles([p.join(dir, 'folder1'), p.join(dir, 'folder2')]));
      expect('$error', contains('Multiple directories are not supported'));
    });

    test('should throw if a directory and files are passed', () async {
      await page().goto('${t.server.PREFIX}/input/folderupload.html');
      final input = (await page().querySelector('input'))!;
      final dir = p.join(outputDir().path, 'file-upload-test');
      Directory(p.join(dir, 'folder1')).createSync(recursive: true);
      File(p.join(dir, 'folder1', 'file1.txt'))
          .writeAsStringSync('file1 content');
      final error = await errorOf(input.setInputFiles(
          [p.join(dir, 'folder1'), p.join(dir, 'folder1', 'file1.txt')]));
      expect('$error',
          contains('File paths must be all files or a single directory'));
    });

    test('should throw when uploading a folder in a normal file upload input',
        () async {
      await page().goto('${t.server.PREFIX}/input/fileupload.html');
      final input = (await page().querySelector('input'))!;
      final dir = p.join(outputDir().path, 'file-upload-test');
      Directory(dir).createSync(recursive: true);
      File(p.join(dir, 'file1.txt')).writeAsStringSync('file1 content');
      final error = await errorOf(input.setInputFiles(dir));
      expect(
          '$error',
          contains('File input does not support directories, pass individual '
              'files instead'));
    });

    test('should throw when uploading a file in a directory upload input',
        () async {
      await page().goto('${t.server.PREFIX}/input/folderupload.html');
      final input = (await page().querySelector('input'))!;
      final error = await errorOf(
          input.setInputFiles(t.server.asset('file to upload.txt')));
      expect(
          '$error',
          contains(
              '[webkitdirectory] input requires passing a path to a directory'));
    });

    Future<void> uploadLargeFile({required bool relative}) async {
      await page().goto('${t.server.PREFIX}/input/fileupload.html');
      // O testInfo.outputPath do upstream fica abaixo do diretorio atual, e
      // e isso que deixa o teste do caminho relativo existir: o TEMP do
      // sistema pode estar em outro drive (no runner do Windows, C: contra o
      // repositorio em D:), e entre drives nao ha caminho relativo. O
      // prefixo `.tmptest` esta no .gitignore.
      final dir = Directory.current.createTempSync('.tmptest-upload-');
      // No Windows o navegador segura o arquivo enviado enquanto a pagina
      // existe, e este tearDown roda antes do que fecha o contexto: fecha
      // primeiro (o do pageSpecs vira no-op) e tenta de novo enquanto o
      // arquivo ainda estiver preso.
      addTearDown(() async {
        await t.context.close().catchError((Object _) {});
        for (var attempt = 0; attempt < 10; attempt++) {
          try {
            dir.deleteSync(recursive: true);
            return;
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
        }
      });
      final uploadFile = p.join(dir.path, '200MB.zip');
      final str = 'A' * (4 * 1024);
      final sink = File(uploadFile).openWrite();
      for (var i = 0; i < 50 * 1024; i++) {
        sink.write(str);
      }
      await sink.close();
      final input = page().locator('input[type="file"]');
      final events = await input.evaluateHandle('''(e) => {
    const events = [];
    e.addEventListener('input', () => events.push('input'));
    e.addEventListener('change', () => events.push('change'));
    return events;
  }''');
      var path = uploadFile;
      if (relative) {
        path = p.relative(uploadFile);
        expect(p.isAbsolute(path), false);
      }
      await input.setInputFiles([path]);
      expect(await input.evaluate('(e) => e.files[0].name'), '200MB.zip');
      expect(await events.evaluate('(e) => e'), ['input', 'change']);
      final serverFile = Completer<MultipartFile>();
      t.server.setRoute('/upload', (req, res) {
        serverFile.complete(parseMultipart(req).files['file1']);
        return res.close();
      });
      final results = await Future.wait<Object?>([
        serverFile.future,
        page().click('input[type=submit]'),
      ]);
      final file1 = results[0] as MultipartFile;
      expect(file1.originalFilename, '200MB.zip');
      expect(file1.size, 200 * 1024 * 1024);
    }

    test('should upload large file', () => uploadLargeFile(relative: false),
        timeout: const Timeout.factor(3));
    test('should upload large file with relative path',
        () => uploadLargeFile(relative: true),
        timeout: const Timeout.factor(3));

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

    test('should set from memory', () async {
      await page().setContent('<input type=file>');
      await page().setInputFiles('input', (
        name: 'test.txt',
        mimeType: 'text/plain',
        buffer: utf8.encode('this is a test'),
      ));
      expect(
          await main().evalOnSelector('input', '(input) => input.files.length'),
          1);
      expect(
          await main()
              .evalOnSelector('input', '(input) => input.files[0].name'),
          'test.txt');
    });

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

    test('should detect mime type', () async {
      late Map<String, MultipartFile> files;
      t.server.setRoute('/upload', (req, res) {
        files = parseMultipart(req).files;
        return res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
    <form action="/upload" method="post" enctype="multipart/form-data" >
      <input type="file" name="file1">
      <input type="file" name="file2">
      <input type="submit" value="Submit">
    </form>''');
      await (await page().querySelector('input[name=file1]'))!
          .setInputFiles([t.server.asset('file-to-upload.txt')]);
      await (await page().querySelector('input[name=file2]'))!
          .setInputFiles([t.server.asset('pptr.png')]);
      await Future.wait<Object?>([
        page().click('input[type=submit]'),
        t.server.waitForRequest('/upload'),
      ]);
      final file1 = files['file1']!;
      final file2 = files['file2']!;
      expect(file1.originalFilename, 'file-to-upload.txt');
      expect(file1.mimetype, 'text/plain');
      expect(file1.bytes,
          File(t.server.asset('file-to-upload.txt')).readAsBytesSync());
      expect(file2.originalFilename, 'pptr.png');
      expect(file2.mimetype, 'image/png');
      expect(file2.bytes, File(t.server.asset('pptr.png')).readAsBytesSync());
    });

    // @see https://github.com/microsoft/playwright/issues/4704
    test('should not trim big uploaded files', () async {
      late Map<String, MultipartFile> files;
      t.server.setRoute('/upload', (req, res) {
        files = parseMultipart(req).files;
        return res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);

      const dataSize = 1 << 20;
      await Future.wait<Object?>([
        page().evaluate('''async size => {
      const body = new FormData();
      body.set('file', new Blob([new Uint8Array(size)]));
      await fetch('/upload', { method: 'POST', body });
    }''', arg: dataSize),
        t.server.waitForRequest('/upload'),
      ]);
      expect(files['file']!.size, dataSize);
    });

    test('should emit input and change events', () async {
      final events = <dynamic>[];
      await page()
          .exposeFunction('eventHandled', (args) => events.add(args[0]));
      await page().setContent('''
  <input id=input type=file></input>
  <script>
    input.addEventListener('input', e => eventHandled({ type: e.type }));
    input.addEventListener('change', e => eventHandled({ type: e.type }));
  </script>''');
      await (await page().querySelector('input'))!
          .setInputFiles([t.server.asset('file-to-upload.txt')]);
      await expectPoll(() async => events.length, 2);
      expect((events[0] as Map)['type'], 'input');
      expect((events[1] as Map)['type'], 'change');
    });
    test('input event.composed should be true and cross shadow dom boundary',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''<body><script>
  const div = document.createElement('div');
  const shadowRoot = div.attachShadow({mode: 'open'});
  shadowRoot.innerHTML = '<input type=file></input>';
  document.body.appendChild(div);
</script></body>''');
      await page().locator('body').evaluate('''(select) => {
    window.firedBodyEvents = [];
    for (const event of ['input', 'change']) {
      select.addEventListener(event, e => {
        window.firedBodyEvents.push(e.type + ':' + e.composed);
      }, false);
    }
  }''');
      await page().locator('input').evaluate('''(select) => {
    window.firedEvents = [];
    for (const event of ['input', 'change']) {
      select.addEventListener(event, e => {
        window.firedEvents.push(e.type + ':' + e.composed);
      }, false);
    }
  }''');
      await page().locator('input').setInputFiles((
        name: 'test.txt',
        mimeType: 'text/plain',
        buffer: utf8.encode('this is a test'),
      ));
      expect(await page().evaluate('() => window["firedEvents"]'),
          ['input:true', 'change:false']);
      expect(await page().evaluate('() => window["firedBodyEvents"]'),
          ['input:true']);
    });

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
