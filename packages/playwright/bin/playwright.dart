import 'dart:io';
import 'dart:isolate';
import 'package:playwright_isomorphic/args.dart';
import 'package:playwright_isomorphic/command_runner.dart';
import 'package:playwright/src/recorder/codegen_command.dart';
import 'package:playwright_core/src/registry/dependencies.dart';
import 'package:playwright_core/src/registry/registry.dart';

Future<void> main(List<String> args) async {
  final runner = CommandRunner<void>(
    'playwright',
    'Playwright for Dart — Browser automation',
  )
    ..addCommand(InstallCommand())
    ..addCommand(InstallDepsCommand())
    ..addCommand(ListCommand())
    ..addCommand(CodegenCommand())
    ..addCommand(ShowTraceCommand());

  try {
    await runner.run(args);
  } catch (error) {
    stderr.writeln('Error: $error');
    exit(1);
  }
  // Exit explicitly: lingering keep-alive sockets or isolates must not keep
  // the CLI process alive after the command finished.
  exit(0);
}

/// `show-trace`, upstream's `npx playwright show-trace`. The viewer lives in
/// package:playwright_trace_viewer_ui, which this package does not depend on
/// (it would bring package:web to every project that only drives a
/// browser): the command runs the viewer's own `show_trace` with the
/// project's package config when the project has it, and otherwise says how
/// to add it.
class ShowTraceCommand extends Command<void> {
  @override
  String get name => 'show-trace';

  @override
  String get description => 'Open a trace.zip in the trace viewer '
      '(needs playwright_trace_viewer_ui in the dev_dependencies). '
      'Options: --port N, --host H, --no-open, --live';

  @override
  String get invocation => 'playwright show-trace <trace.zip> [options]';

  // The options are the viewer's; it parses them itself.
  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  Future<void> run() async {
    final args = argResults!.rest;
    if (args.isEmpty) usageException('Missing the trace to open.');
    final library = await Isolate.resolvePackageUri(Uri.parse(
        'package:playwright_trace_viewer_ui/playwright_trace_viewer_ui.dart'));
    final packageConfig = await Isolate.packageConfig;
    if (library == null || packageConfig == null) {
      stderr.writeln(
          'show-trace needs the playwright_trace_viewer_ui package. Add it '
          'to the dev dependencies of the project and run again:\n\n'
          '  dart pub add dev:playwright_trace_viewer_ui\n'
          '  dart run playwright show-trace ${args.join(' ')}');
      exit(1);
    }
    final script = library.resolve('../bin/show_trace.dart').toFilePath();
    final viewer = await Process.start(
      Platform.resolvedExecutable,
      ['--packages=${packageConfig.toFilePath()}', script, ...args],
      mode: ProcessStartMode.inheritStdio,
    );
    final code = await viewer.exitCode;
    if (code != 0) exit(code);
  }
}

class InstallCommand extends Command<void> {
  @override
  String get name => 'install';

  @override
  String get description => 'Install browser binaries';

  InstallCommand() {
    argParser.addFlag('with-deps',
        negatable: false,
        help: 'Also install the system packages the browsers need '
            '(Linux, with apt-get; see install-deps)');
  }

  @override
  Future<void> run() async {
    final registry = BrowserRegistry();
    final browsers = argResults!.rest;
    if (argResults!['with-deps'] == true) {
      await installDependencies(dependencyGroupsFor(browsers));
    }

    if (browsers.isEmpty) {
      await registry.installAll(onProgress: _progressPrinter());
      stdout.writeln();
    } else {
      final printer = _progressPrinter();
      for (final browser in browsers) {
        await registry.install(browser, onProgress: (progress) {
          printer(browser, progress);
        });
        stdout.writeln();
      }
    }
  }

  /// Progress callback throttled to whole-percent changes. On a terminal it
  /// rewrites one line with \r; without a TTY (CI logs) it prints one line
  /// per 10% so logs stay small.
  void Function(String, double) _progressPrinter() {
    var lastPercent = -1;
    var lastBrowser = '';
    return (browser, progress) {
      final percent = (progress * 100).floor();
      if (browser == lastBrowser && percent == lastPercent) return;
      final browserChanged = browser != lastBrowser;
      lastBrowser = browser;
      lastPercent = percent;
      if (stdout.hasTerminal) {
        stdout.write('\r$browser: $percent%     ');
      } else if (percent % 10 == 0 || browserChanged) {
        stdout.writeln('$browser: $percent%');
      }
    };
  }
}

/// `install-deps`: the system packages of the browsers, with `apt-get` on
/// Linux, as `npx playwright install-deps` does. Runs `sudo` when not root.
class InstallDepsCommand extends Command<void> {
  @override
  String get name => 'install-deps';

  @override
  String get description =>
      'Install the system packages the browsers need (Linux, with apt-get)';

  @override
  String get invocation => '${runner!.executableName} install-deps '
      '[chromium] [firefox] [webkit]';

  InstallDepsCommand() {
    argParser.addFlag('dry-run',
        negatable: false,
        help: 'Only list the missing packages; exits with 1 when any is');
  }

  @override
  Future<void> run() async {
    final ok = await installDependencies(dependencyGroupsFor(argResults!.rest),
        dryRun: argResults!['dry-run'] == true);
    if (!ok) exit(1);
  }
}

class ListCommand extends Command<void> {
  @override
  String get name => 'list';

  @override
  String get description => 'List installed browsers';

  @override
  void run() {
    final registry = BrowserRegistry();
    for (final browser in registry.browsers) {
      final installed = registry.isInstalled(browser.name);
      final status = installed ? '✅' : '❌';
      final version = browser.browserVersion ?? browser.revision;
      print('$status ${browser.title ?? browser.name} $version');
    }
  }
}
