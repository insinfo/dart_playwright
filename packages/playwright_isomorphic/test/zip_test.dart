@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:playwright_isomorphic/src/zip/inflate.dart';
import 'package:playwright_isomorphic/zip.dart';
import 'package:test/test.dart';

Uint8List _random(int length, int seed, {int alphabet = 256}) {
  final random = Random(seed);
  return Uint8List.fromList(
      List.generate(length, (_) => random.nextInt(alphabet)));
}

void main() {
  group('crc32', () {
    test('casa com os valores conhecidos', () {
      expect(crc32(utf8.encode('')), 0);
      expect(crc32(utf8.encode('123456789')), 0xCBF43926);
      expect(crc32(utf8.encode('The quick brown fox jumps over the lazy dog')),
          0x414FA339);
    });
  });

  group('inflate em Dart puro', () {
    // Each level and kind of data exercises another block type: level 0 is
    // stored blocks, short input gets fixed Huffman codes, the rest dynamic.
    final inputs = <String, Uint8List>{
      'vazio': Uint8List(0),
      'um byte': Uint8List.fromList([42]),
      'texto curto': Uint8List.fromList(utf8.encode('hello hello hello')),
      'aleatorio 100k': _random(100000, 1),
      'repetitivo 300k': _random(300000, 2, alphabet: 4),
      'json': Uint8List.fromList(utf8.encode(jsonEncode([
        for (var i = 0; i < 5000; i++)
          {'i': i, 'nome': 'item $i', 'ok': i.isEven}
      ]))),
    };
    for (final entry in inputs.entries) {
      for (final level in [0, 1, 6, 9]) {
        test('${entry.key}, nivel $level', () {
          final deflated = Uint8List.fromList(
              ZLibEncoder(raw: true, level: level).convert(entry.value));
          expect(inflateRaw(deflated), entry.value);
        });
      }
    }

    test('recusa dado truncado', () {
      final deflated = Uint8List.fromList(
          ZLibEncoder(raw: true).convert(_random(5000, 3, alphabet: 8)));
      expect(() => inflateRaw(Uint8List.sublistView(deflated, 0, 100)),
          throwsA(isA<FormatError>()));
    });
  });

  group('zip', () {
    test('ida e volta com arquivos e diretorio', () {
      final archive = Archive()
        ..add(ArchiveFile.string('trace.trace', 'linha 1\nlinha 2\n'))
        ..add(ArchiveFile.bytes('resources/a.bin', _random(70000, 4)))
        ..add(ArchiveFile.bytes('resources/b.txt', utf8.encode('b' * 10000)))
        ..add(ArchiveFile.directory('vazio'))
        ..add(ArchiveFile.string('acentuação/ç.txt', 'olá'));
      final bytes = ZipEncoder().encodeBytes(archive);
      final read = ZipDecoder().decodeBytes(bytes);
      expect(read.files.map((f) => f.name), [
        'trace.trace',
        'resources/a.bin',
        'resources/b.txt',
        'vazio/',
        'acentuação/ç.txt',
      ]);
      for (final file in archive.files) {
        final copy = read.findFile(file.name)!;
        expect(copy.isFile, file.isFile);
        expect(copy.content, file.content);
      }
      // Compressible data is deflated, the rest stored.
      expect(bytes.length, lessThan(70000 + 10000));
    });

    test('o zip gravado abre no unzip do sistema', () async {
      if (Platform.isWindows) return;
      final dir = await Directory.systemTemp.createTemp('pw-zip-');
      addTearDown(() => dir.delete(recursive: true));
      final archive = Archive()
        ..add(ArchiveFile.string('a/b.txt', 'conteudo'))
        ..add(ArchiveFile.bytes('c.bin', _random(20000, 5, alphabet: 16)));
      final path = '${dir.path}/out.zip';
      File(path).writeAsBytesSync(ZipEncoder().encodeBytes(archive));
      final result = await Process.run('unzip', ['-t', path]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect('${result.stdout}', contains('No errors detected'));
    });

    test('le o zip do utilitario zip, com diretorio, modo e symlink', () async {
      if (Platform.isWindows) return;
      final dir = await Directory.systemTemp.createTemp('pw-zip-');
      addTearDown(() => dir.delete(recursive: true));
      final src = Directory('${dir.path}/src')..createSync();
      Directory('${src.path}/sub').createSync();
      File('${src.path}/sub/texto.txt').writeAsStringSync('x' * 5000);
      final exe = File('${src.path}/run.sh')..writeAsStringSync('#!/bin/sh\n');
      await Process.run('chmod', ['755', exe.path]);
      Link('${src.path}/atalho').createSync('sub/texto.txt');
      final result = await Process.run(
          'zip', ['-r', '-y', '-q', '../out.zip', '.'],
          workingDirectory: src.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');

      final read = ZipDecoder()
          .decodeBytes(File('${dir.path}/out.zip').readAsBytesSync());
      final byName = {for (final f in read) f.name: f};
      expect(byName['sub/']!.isDirectory, isTrue);
      expect(utf8.decode(byName['sub/texto.txt']!.content), 'x' * 5000);
      expect(byName['run.sh']!.mode & 0x1FF, 0x1ED); // 0755
      final link = byName['atalho']!;
      expect(link.isFile, isTrue);
      expect(link.symbolicLink, 'sub/texto.txt');
    });

    test('recusa o que nao e zip', () {
      expect(() => ZipDecoder().decodeBytes(utf8.encode('nao sou um zip')),
          throwsA(isA<ZipException>()));
    });

    test('ZipWriter escreve por partes', () {
      final chunks = <Uint8List>[];
      final writer = ZipWriter(chunks.add)
        ..addFile('um.txt', utf8.encode('1'))
        ..addFile('dois.txt', utf8.encode('2'));
      writer.close();
      final bytes = Uint8List.fromList([for (final c in chunks) ...c]);
      final read = ZipDecoder().decodeBytes(bytes);
      expect(read.map((f) => utf8.decode(f.content)), ['1', '2']);
    });
  });
}
