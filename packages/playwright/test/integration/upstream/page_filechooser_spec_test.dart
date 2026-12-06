// Porte de tests/page/page-filechooser.spec.ts.
//
// O `page.waitForEvent('filechooser')` do upstream e o `waitForFileChooser`;
// `page.on/once/prependListener/addListener('filechooser')` sao todos
// assinaturas do stream `onFileChooser` (o Dart nao distingue a ordem dos
// ouvintes). O `window.builtins.setTimeout` e o `setTimeout` da pagina. O
// `formidable` e o `parseMultipart` do servidor de teste.
import 'dart:async';
import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-filechooser.spec.ts', (t) {
    Page page() => t.page;

    // O `testInfo.outputPath` do upstream: um diretorio por teste.
    Directory? output;
    String outputPath(String name) {
      output ??= Directory.systemTemp.createTempSync('pw-filechooser-');
      return p.join(output!.path, name);
    }

    tearDown(() {
      output?.deleteSync(recursive: true);
      output = null;
    });

    test('should upload multiple large files', () async {
      const filesCount = 10;
      await page().goto('${t.server.PREFIX}/input/fileupload-multi.html');
      final uploadFile = outputPath('50MB_1.zip');
      final str = 'A' * 1024;
      final sink = File(uploadFile).openWrite();
      // 49 is close to the actual limit
      for (var i = 0; i < 49 * 1024; i++) {
        sink.write(str);
      }
      await sink.close();
      final input = page().locator('input[type="file"]');
      final uploadFiles = [uploadFile];
      for (var i = 2; i <= filesCount; i++) {
        final dstFile = outputPath('50MB_$i.zip');
        File(uploadFile).copySync(dstFile);
        uploadFiles.add(dstFile);
      }
      final fileChooserPromise = page().waitForFileChooser();
      await input.click();
      final fileChooser = await fileChooserPromise;
      await fileChooser.setFiles(uploadFiles);
      final filesLen = await page()
          .evaluate('document.getElementsByTagName("input")[0].files.length');
      expect(fileChooser.isMultiple(), true);
      expect(filesLen, filesCount);
      for (final path in uploadFiles) {
        await File(path).delete();
      }
    }, timeout: const Timeout.factor(3));

    test('should emit event once', () async {
      await page().setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        page().onFileChooser.first,
        page().click('input'),
      ]);
      expect(results[0], isNotNull);
    });

    test('should emit event via prepend', () async {
      await page().setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        page().onFileChooser.first,
        page().click('input'),
      ]);
      expect(results[0], isNotNull);
    });

    test('should emit event for iframe', () async {
      final frame = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await frame.setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        page().onFileChooser.first,
        frame.click('input'),
      ]);
      expect(results[0], isNotNull);
    });

    test('should emit event on/off', () async {
      await page().setContent('<input type=file>');
      final completer = Completer<FileChooser>();
      late StreamSubscription<FileChooser> sub;
      sub = page().onFileChooser.listen((chooser) {
        unawaited(sub.cancel());
        completer.complete(chooser);
      });
      final results = await Future.wait<Object?>([
        completer.future,
        page().click('input'),
      ]);
      expect(results[0], isNotNull);
    });

    test('should emit event addListener/removeListener', () async {
      await page().setContent('<input type=file>');
      final completer = Completer<FileChooser>();
      late StreamSubscription<FileChooser> sub;
      sub = page().onFileChooser.listen((chooser) {
        unawaited(sub.cancel());
        completer.complete(chooser);
      });
      final results = await Future.wait<Object?>([
        completer.future,
        page().click('input'),
      ]);
      expect(results[0], isNotNull);
    });

    test('should work when file input is attached to DOM', () async {
      await page().setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().click('input'),
      ]);
      expect(results[0], isNotNull);
    });

    test('should work when file input is not attached to DOM', () async {
      final results = await Future.wait<Object?>([
        page().waitForFileChooser().then((chooser) =>
            chooser.setFiles(t.server.asset('file-to-upload.txt'))),
        page().evaluate('''async () => {
          const el = document.createElement('input');
          el.type = 'file';
          el.click();
          await new Promise(x => el.oninput = x);
          const reader = new FileReader();
          const promise = new Promise(fulfill => reader.onload = fulfill);
          reader.readAsText(el.files[0]);
          return promise.then(() => reader.result);
        }'''),
      ]);
      expect(results[1], 'contents of the file');
    });

    test('should not throw when filechooser belongs to iframe', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final frame = page().mainFrame().childFrames()[0];
      await frame.setContent('''
        <div>Click me</div>
        <script>
          document.querySelector('div').addEventListener('click', () => {
            const input = document.createElement('input');
            input.type = 'file';
            input.click();
            window.parent.__done = true;
          });
        </script>
      ''');
      await Future.wait<Object?>([
        page().waitForFileChooser(),
        frame.click('div'),
      ]);
      await page().waitForFunction('() => window.__done');
    });

    test('should not throw when frame is detached immediately', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final frame = page().mainFrame().childFrames()[0];
      await frame.setContent('''
        <div>Click me</div>
        <script>
          document.querySelector('div').addEventListener('click', () => {
            const input = document.createElement('input');
            input.type = 'file';
            input.click();
            window.parent.__done = true;
            const iframe = window.parent.document.querySelector('iframe');
            iframe.remove();
          });
        </script>
      ''');
      // To ensure we handle file choosers.
      final sub = page().onFileChooser.listen((_) {});
      addTearDown(sub.cancel);
      await frame.click('div');
      await page().waitForFunction('() => window.__done');
    });

    test('should respect timeout', () async {
      final error = await errorOf(
          page().waitForFileChooser(timeout: const Duration(milliseconds: 1)));
      expect(error, isA<TimeoutException>());
    });

    test('should respect default timeout when there is no custom timeout',
        () async {
      page().setDefaultTimeout(const Duration(milliseconds: 1));
      final error = await errorOf(page().waitForFileChooser());
      expect(error, isA<TimeoutException>());
    });

    test('should prioritize exact timeout over default timeout', () async {
      page().setDefaultTimeout(Duration.zero);
      final error = await errorOf(
          page().waitForFileChooser(timeout: const Duration(milliseconds: 1)));
      expect(error, isA<TimeoutException>());
    });

    test('should work with no timeout', () async {
      final results = await Future.wait<Object?>([
        page().waitForFileChooser(timeout: Duration.zero),
        page().evaluate('''() => { setTimeout(() => {
          const el = document.createElement('input');
          el.type = 'file';
          el.click();
        }, 50); }'''),
      ]);
      expect(results[0], isNotNull);
    });

    test('should abort with signal', () async {
      // const controller = new AbortController();
      // const promise = page.waitForEvent('filechooser', { signal });
      // controller.abort('Aborted by user');
      // expect(error.name).toBe('AbortError');
      // expect(error.cause).toBe('Aborted by user');
    }, skip: 'API: waitForFileChooser nao aceita AbortSignal');

    test(
        'should return the same file chooser when there are many watchdogs simultaneously',
        () async {
      await page().setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().waitForFileChooser(),
        page().evalOnSelector('input', '(input) => input.click()'),
      ]);
      expect(identical(results[0], results[1]), true);
    });

    test('should accept single file', () async {
      await page().setContent(
          "<input type=file oninput='javascript:console.timeStamp()'>");
      final results = await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().click('input'),
      ]);
      final fileChooser = results[0] as FileChooser;
      expect(identical(fileChooser.page(), page()), true);
      expect(fileChooser.element(), isNotNull);
      await fileChooser.setFiles(t.server.asset('file-to-upload.txt'));
      expect(
          await page().evalOnSelector('input', '(input) => input.files.length'),
          1);
      expect(
          await page()
              .evalOnSelector('input', '(input) => input.files[0].name'),
          'file-to-upload.txt');
    });

    // @see https://github.com/microsoft/playwright/issues/4704
    test('should not trim big uploaded files', () async {
      Map<String, MultipartFile>? files;
      t.server.setRoute('/upload', (req, res) async {
        files = parseMultipart(req).files;
        await res.close();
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
      expect(files!['file']!.size, dataSize);
    });

    test('should be able to read selected file', () async {
      await page().setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        page().waitForFileChooser().then((fileChooser) =>
            fileChooser.setFiles(t.server.asset('file-to-upload.txt'))),
        page().evalOnSelector('input', '''async picker => {
          picker.click();
          await new Promise(x => picker.oninput = x);
          const reader = new FileReader();
          const promise = new Promise(fulfill => reader.onload = fulfill);
          reader.readAsText(picker.files[0]);
          return promise.then(() => reader.result);
        }'''),
      ]);
      expect(results[1], 'contents of the file');
    });

    test('should be able to reset selected files with empty file list',
        () async {
      await page().setContent('<input type=file>');
      final results1 = await Future.wait<Object?>([
        page().waitForFileChooser().then((fileChooser) =>
            fileChooser.setFiles(t.server.asset('file-to-upload.txt'))),
        page().evalOnSelector('input', '''async picker => {
          picker.click();
          await new Promise(x => picker.oninput = x);
          return picker.files.length;
        }'''),
      ]);
      expect(results1[1], 1);
      final results2 = await Future.wait<Object?>([
        page()
            .waitForFileChooser()
            .then((fileChooser) => fileChooser.setFiles(<String>[])),
        page().evalOnSelector('input', '''async picker => {
          picker.click();
          await new Promise(x => picker.oninput = x);
          return picker.files.length;
        }'''),
      ]);
      expect(results2[1], 0);
    });

    test('should work for single file pick', () async {
      await page().setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().click('input'),
      ]);
      expect((results[0] as FileChooser).isMultiple(), false);
    });

    test('should work for "multiple"', () async {
      await page().setContent('<input multiple type=file>');
      final results = await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().click('input'),
      ]);
      expect((results[0] as FileChooser).isMultiple(), true);
    });

    test('should work for "webkitdirectory"', () async {
      await page().setContent('<input multiple webkitdirectory type=file>');
      final results = await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().click('input'),
      ]);
      expect((results[0] as FileChooser).isMultiple(), true);
    });

    test('should emit event after navigation', () async {
      final logs = <String>[];
      final sub = page().onFileChooser.listen((_) => logs.add('filechooser'));
      addTearDown(sub.cancel);
      await page().goto('${t.server.PREFIX}/empty.html');
      await page().setContent('<input type=file>');
      await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().click('input'),
      ]);
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      await page().setContent('<input type=file>');
      await Future.wait<Object?>([
        page().waitForFileChooser(),
        page().click('input'),
      ]);
      expect(logs, ['filechooser', 'filechooser']);
    });

    test('should trigger listener added before navigation', () async {
      // Add listener before cross process navigation.
      final chooserPromise = page().onFileChooser.first;
      await page().goto('${t.server.PREFIX}/empty.html');
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      await page().setContent('<input type=file>');
      final results = await Future.wait<Object?>([
        chooserPromise,
        page().click('input'),
      ]);
      expect(results[0], isNotNull);
    });
  });
}
