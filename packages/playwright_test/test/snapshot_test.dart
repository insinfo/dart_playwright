import 'dart:io';
import 'dart:typed_data';

import 'package:playwright_test/src/image.dart' as img;
import 'package:playwright_test/playwright_test.dart';

/// Um PNG [width]x[height] de uma cor, com [dots] pixels trocados.
Uint8List _png(int width, int height,
    {List<int> color = const [255, 255, 255],
    List<(int, int)> dots = const [],
    List<int> dotColor = const [0, 0, 0]}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(color[0], color[1], color[2], 255));
  for (final (x, y) in dots) {
    image.setPixelRgba(x, y, dotColor[0], dotColor[1], dotColor[2], 255);
  }
  return img.encodePng(image);
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pw-snapshot-');
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
  });

  SnapshotAssertionFailure failureOf(void Function() body) {
    try {
      body();
    } on SnapshotAssertionFailure catch (failure) {
      return failure;
    }
    fail('esperava uma SnapshotAssertionFailure e a assertion passou');
  }

  group('comparador de imagens', () {
    final png = getComparator('image/png');
    const defaults = ImageComparatorOptions();

    test('imagens iguais batem', () {
      expect(png(_png(10, 10), _png(10, 10), defaults), isNull);
    });

    test('conta os pixels diferentes, com a razao do upstream', () {
      final result =
          png(_png(10, 10, dots: [(2, 2), (7, 7)]), _png(10, 10), defaults)!;
      expect(result.errorMessage,
          '2 pixels (ratio 0.02 of all image pixels) are different.');
      expect(img.decodePng(result.diff!)!.width, 10);
    });

    test('maxDiffPixels e maxDiffPixelRatio toleram a diferenca', () {
      final actual = _png(10, 10, dots: [(2, 2), (7, 7)]);
      expect(
          png(actual, _png(10, 10),
              const ImageComparatorOptions(maxDiffPixels: 2)),
          isNull);
      expect(
          png(actual, _png(10, 10),
              const ImageComparatorOptions(maxDiffPixelRatio: 0.02)),
          isNull);
      expect(
          png(actual, _png(10, 10),
              const ImageComparatorOptions(maxDiffPixelRatio: 0.01)),
          isNotNull);
    });

    test('o threshold decide o que e cor diferente', () {
      final actual = _png(4, 4, color: [250, 250, 250]);
      final expected = _png(4, 4, color: [255, 255, 255]);
      expect(png(actual, expected, defaults), isNull);
      expect(png(actual, expected, const ImageComparatorOptions(threshold: 0)),
          isNotNull);
    });

    test('tamanhos diferentes sao relatados', () {
      final result = png(_png(10, 12), _png(10, 10), defaults)!;
      expect(result.errorMessage,
          startsWith('Expected an image 10px by 10px, received 10px by 12px.'));
    });

    test('ssim-cie94 aceita o que o olho nao ve', () {
      final ssim = const ImageComparatorOptions(comparator: 'ssim-cie94');
      expect(png(_png(8, 8, color: [254, 255, 255]), _png(8, 8), ssim), isNull);
      expect(png(_png(8, 8, dots: [(3, 3)]), _png(8, 8), ssim), isNotNull);
    });

    test('um comparador desconhecido e erro', () {
      expect(
          () => png(_png(2, 2), _png(2, 2),
              const ImageComparatorOptions(comparator: 'nope')),
          throwsArgumentError);
    });

    test('texto e comparado linha a linha', () {
      final text = getComparator('text/plain');
      expect(text('a\nb\n', 'a\nb\n'.codeUnits, defaults), isNull);
      final result = text('a\nB\nc', 'a\nb\nc'.codeUnits, defaults)!;
      expect(result.errorMessage, contains('-b'));
      expect(result.errorMessage, contains('+B'));
    });
  });

  group('toMatchSnapshot', () {
    test('bate com a imagem de referencia', () {
      final golden = '${dir.path}/golden.png';
      File(golden).writeAsBytesSync(_png(5, 5));
      expectSnapshot(_png(5, 5)).toMatchSnapshot(golden);
      expectSnapshot(_png(5, 5, dots: [(1, 1)])).not.toMatchSnapshot(golden);
    });

    test('na diferenca escreve actual, expected e diff', () {
      final golden = '${dir.path}/golden.png';
      File(golden).writeAsBytesSync(_png(5, 5));
      final out = '${dir.path}/out';
      final failure = failureOf(() => expectSnapshot(_png(5, 5, dots: [(1, 1)]))
          .toMatchSnapshot(golden, outputDir: out));
      expect(failure.message, contains('Screenshot comparison failed:'));
      expect(failure.message, contains('1 pixels (ratio 0.04'));
      expect(File('$out/golden-actual.png').existsSync(), true);
      expect(File('$out/golden-expected.png').existsSync(), true);
      expect(File('$out/golden-diff.png').existsSync(), true);
      expect(failure.attachments.keys,
          containsAll(['actual', 'expected', 'diff']));
    });

    test('sem a referencia, escreve e falha (o padrao do upstream)', () {
      final golden = '${dir.path}/novo/golden.png';
      final failure = failureOf(() => expectSnapshot(_png(3, 3))
          .toMatchSnapshot(golden, outputDir: '${dir.path}/out'));
      expect(failure.message,
          "A snapshot doesn't exist at $golden, writing actual.");
      expect(File(golden).existsSync(), true);
      // Na proxima vez ela existe e bate.
      expectSnapshot(_png(3, 3)).toMatchSnapshot(golden);
    });

    test('com none nao escreve; com missing escreve e passa', () {
      final golden = '${dir.path}/golden.png';
      final failure = failureOf(() => expectSnapshot(_png(3, 3))
          .toMatchSnapshot(golden,
              outputDir: '${dir.path}/out',
              updateSnapshots: UpdateSnapshots.none));
      expect(failure.message, "A snapshot doesn't exist at $golden.");
      expect(File(golden).existsSync(), false);

      expectSnapshot(_png(3, 3)).toMatchSnapshot(golden,
          outputDir: '${dir.path}/out',
          updateSnapshots: UpdateSnapshots.missing);
      expect(File(golden).existsSync(), true);
    });

    test('changed reescreve a referencia que nao bate', () {
      final golden = '${dir.path}/golden.png';
      File(golden).writeAsBytesSync(_png(3, 3));
      final actual = _png(3, 3, dots: [(0, 0)]);
      expectSnapshot(actual)
          .toMatchSnapshot(golden, updateSnapshots: UpdateSnapshots.changed);
      expect(File(golden).readAsBytesSync(), actual);
    });

    test('texto e bytes', () {
      final txt = '${dir.path}/a.txt';
      File(txt).writeAsStringSync('ola\n');
      expectSnapshot('ola\n').toMatchSnapshot(txt);
      expect(
          failureOf(() => expectSnapshot('tchau\n')
              .toMatchSnapshot(txt, outputDir: '${dir.path}/out')).message,
          contains('+tchau'));
      final bin = '${dir.path}/a.bin';
      File(bin).writeAsBytesSync([1, 2, 3]);
      expectSnapshot([1, 2, 3]).toMatchSnapshot(bin);
      expect(
          failureOf(() => expectSnapshot([1, 2, 4])
              .toMatchSnapshot(bin, outputDir: '${dir.path}/out')).message,
          contains('Buffers differ'));
    });

    test('opcoes invalidas', () {
      expect(
          () => expectSnapshot(_png(1, 1))
              .toMatchSnapshot('${dir.path}/x.png', maxDiffPixels: -1),
          throwsArgumentError);
      expect(
          () => expectSnapshot(_png(1, 1))
              .toMatchSnapshot('${dir.path}/x.png', maxDiffPixelRatio: 2),
          throwsArgumentError);
    });
  });

  playwrightGroup('toHaveScreenshot', () {
    const options = PlaywrightTestOptions(
        artifactsPath: null, browsers: ['chromium', 'firefox', 'webkit']);

    playwrightTest('gera a referencia estavel e depois compara com ela',
        (t) async {
      await t.page.setViewportSize(200, 100);
      await t.page.setContent('<div id=box style="width:50px;height:30px;'
          'background:green"></div>');
      final box = t.page.locator('#box');
      final golden = '${dir.path}/box.png';
      final out = '${dir.path}/out';

      // Sem referencia: escreve uma estavel e falha, como o upstream.
      final missing = await _asyncFailureOf(
          () => expectLocator(box).toHaveScreenshot(golden, outputDir: out));
      expect(missing.message, contains("A snapshot doesn't exist at $golden"));
      final written = img.decodePng(File(golden).readAsBytesSync())!;
      expect([written.width, written.height], [50, 30]);

      await expectLocator(box).toHaveScreenshot(golden, outputDir: out);
      await expectPage(t.page).not.toHaveScreenshot(golden, outputDir: out);

      await box.evaluate("e => e.style.background = 'red'");
      final different = await _asyncFailureOf(() =>
          expectLocator(box, timeout: const Duration(seconds: 2))
              .toHaveScreenshot(golden, outputDir: out));
      expect(different.message, contains('toHaveScreenshot(expected) failed'));
      expect(different.message, contains('pixels (ratio 1.00'));
      expect(File('$out/box-diff.png').existsSync(), true);
    }, options: options);
  });
}

Future<SnapshotAssertionFailure> _asyncFailureOf(
    Future<void> Function() body) async {
  try {
    await body();
  } on SnapshotAssertionFailure catch (failure) {
    return failure;
  }
  fail('esperava uma SnapshotAssertionFailure e a assertion passou');
}
