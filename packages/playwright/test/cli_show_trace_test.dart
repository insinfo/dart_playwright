import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

/// `dart run playwright show-trace`, o `npx playwright show-trace` do
/// upstream: o CLI entrega o trace ao `show_trace` do
/// playwright_trace_viewer_ui, que no workspace esta no package config.
void main() {
  late String pacote;

  setUpAll(() async {
    final lib = await Isolate.resolvePackageUri(
        Uri.parse('package:playwright/playwright.dart'));
    pacote = Directory.fromUri(lib!.resolve('../')).path;
  });

  Future<ProcessResult> cli(List<String> args) => Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/playwright.dart', ...args],
        workingDirectory: pacote,
      );

  test('show-trace aparece na ajuda', () async {
    final resultado = await cli(['--help']);
    expect(resultado.stdout, contains('show-trace'));
  });

  test('show-trace entrega o trace ao viewer', () async {
    // So o show_trace do viewer responde assim (e com o codigo 66): o CLI
    // achou o pacote e passou o caminho adiante.
    final resultado = await cli(['show-trace', 'nao-existe/trace.zip']);
    expect(resultado.stderr, contains('No such trace: nao-existe/trace.zip'));
    expect(resultado.exitCode, 66);
  });

  test('show-trace sem o trace e erro de uso', () async {
    final resultado = await cli(['show-trace']);
    expect(resultado.stderr, contains('Missing the trace to open.'));
    expect(resultado.exitCode, isNot(0));
  });
}
