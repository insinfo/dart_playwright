import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright_protocol/playwright_protocol.dart';

import '../../registry/registry.dart';
import '../../transport/browser_pipe_launcher.dart';
import '../../transport/slow_mo_transport.dart';
import '../../transport/transport.dart';
import '../launch_options.dart';
import 'ff_browser.dart';
import 'ff_connection.dart';

class FirefoxBrowserType {
  final BrowserRegistry _registry;
  FirefoxBrowserType(this._registry);

  String get name => 'firefox';

  /// The command line Firefox is started with, mirroring upstream's
  /// `defaultArgs`.
  List<String> defaultArgs(CoreLaunchOptions options, String userDataDir) {
    for (final arg in options.args) {
      if (arg.startsWith('-profile') || arg.startsWith('--profile')) {
        throw ArgumentError.value(arg, 'args',
            'Pass userDataDir to launchPersistentContext instead of -profile');
      }
      if (arg.startsWith('-juggler')) {
        throw ArgumentError.value(
            arg, 'args', 'Playwright manages the Juggler pipe itself');
      }
    }

    final defaults = <String>[
      '-no-remote',
      if (options.headless)
        '-headless'
      else ...[
        '-wait-for-browser',
        // -foreground is macOS-only; elsewhere it only produces a warning.
        if (Platform.isMacOS) '-foreground',
      ],
    ];

    final args = options.assembleArgs(defaults);
    args.addAll(['-profile', userDataDir]);
    args.add('-juggler-pipe');
    // A persistent context opens a window; a plain launch stays silent and
    // creates its contexts over the protocol.
    args.add(options.isPersistent ? 'about:blank' : '-silent');
    return args;
  }

  /// Writes `user.js` into the profile so Firefox picks up the caller's
  /// `about:config` preferences.
  ///
  /// The proxy does not go here: Juggler sets it over the protocol with
  /// `Browser.setBrowserProxy`, which is what upstream does and what makes
  /// a per-context override possible at all.
  void prepareUserDataDir(CoreLaunchOptions options, String userDataDir) {
    final prefs = options.firefoxUserPrefs;
    if (prefs == null || prefs.isEmpty) return;
    final buffer = StringBuffer();
    prefs.forEach((key, value) {
      buffer.writeln('user_pref(${jsonEncode(key)}, ${jsonEncode(value)});');
    });
    File(p.join(userDataDir, 'user.js')).writeAsStringSync(buffer.toString());
  }

  /// The environment Firefox is started with, mirroring upstream's
  /// `amendEnvironment` plus one macOS-only addition.
  ///
  /// On macOS, before it even looks at `-profile`, Firefox's profile service
  /// creates `~/Library/Application Support/Firefox` to hold `profiles.ini`.
  /// Recent macOS releases refuse that directory to anything but the real,
  /// Mozilla-signed Firefox (`mkdir` fails with EPERM, sandbox or not), so the
  /// Playwright build gives up, opens the native "Profile Missing" dialog
  /// and, in headless mode, spins forever on a dialog nobody can see: the
  /// Juggler pipe never comes up and the launch times out.
  ///
  /// `MOZ_APP_DATA` moves that root elsewhere. With `-profile` on the command
  /// line Firefox does not even write to it, so one shared directory under
  /// the system temp suffices. A value the caller set is left alone.
  Map<String, String>? amendEnvironment(Map<String, String>? env,
      {bool? isMacOS}) {
    if (!(isMacOS ?? Platform.isMacOS)) return env;
    // Process.start merges [env] into the parent environment, so a value
    // inherited from there counts as the caller's too.
    if ((env?['MOZ_APP_DATA'] ?? Platform.environment['MOZ_APP_DATA']) !=
        null) {
      return env;
    }
    final appData = Directory(
        p.join(Directory.systemTemp.path, 'playwright_firefox_appdata'));
    appData.createSync(recursive: true);
    return {...?env, 'MOZ_APP_DATA': appData.path};
  }

  Future<FfBrowser> launch(
      {CoreLaunchOptions options = const CoreLaunchOptions()}) async {
    options.validateFor(name);
    final executablePath =
        options.resolveExecutable(name, _registry.executablePath);
    final profile = options.resolveUserDataDir(name);
    prepareUserDataDir(options, profile.dir);
    final launchArgs = defaultArgs(options, profile.dir);

    ConnectionTransport transport = await launchBrowserWithInspectorPipe(
      executablePath,
      launchArgs,
      environment: amendEnvironment(options.processEnvironment),
      handleSIGINT: options.handleSIGINT,
      handleSIGTERM: options.handleSIGTERM,
      handleSIGHUP: options.handleSIGHUP,
    );
    if (options.slowMo != null) {
      transport = SlowMoTransport(transport, options.slowMo!);
    }

    try {
      final connection = FfConnection(transport);
      final ffBrowser = FfBrowser(connection);
      ffBrowser.launchDownloadsPath = options.downloadsPath;
      ffBrowser.tracesDir = options.tracesDir;
      ffBrowser.tempUserDataDir =
          profile.temporary.isEmpty ? null : profile.temporary.first;
      final init = ffBrowser.init(
          persistentContext: options.isPersistent,
          contextOptions: options.persistentContextOptions,
          proxy: options.proxy);
      await (options.timeout == Duration.zero
          ? init
          : init.timeout(options.timeout,
              onTimeout: () => throw PlaywrightException(
                  'Timed out after ${options.timeout.inMilliseconds}ms waiting '
                  'for Firefox to start.')));
      return ffBrowser;
    } catch (e) {
      await transport.close();
      for (final dir in profile.temporary) {
        try {
          Directory(dir).deleteSync(recursive: true);
        } catch (_) {}
      }
      rethrow;
    }
  }
}
