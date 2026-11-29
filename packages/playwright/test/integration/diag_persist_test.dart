import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'test_server.dart';

void main() {
  final engines =
      (Platform.environment['DIAG_ENGINES'] ?? 'chromium,firefox,webkit')
          .split(',');
  final n = int.parse(Platform.environment['DIAG_N'] ?? '10');
  test('diag persist', () async {
    final server = await TestServer.start();
    final pw = await Playwright.create();
    for (final engine in engines) {
      final type = engine == 'firefox'
          ? pw.firefox
          : engine == 'webkit'
              ? pw.webkit
              : pw.chromium;
      var failures = 0;
      for (var i = 0; i < n; i++) {
        final profile = Directory.systemTemp.createTempSync('pw_diag_$engine');
        List<String> logArgs(int run) => engine == 'chromium'
            ? [
                '--enable-logging',
                '--v=0',
                '--log-file=${profile.path}_run$run.log',
              ]
            : const [];
        final sw = Stopwatch()..start();
        String stage = 'launch1';
        final opened = <BrowserContext>[];
        try {
          final first = await type.launchPersistentContext(profile.path,
              headless: true, args: logArgs(1));
          opened.add(first);
          final tLaunch1 = sw.elapsedMilliseconds;
          stage = 'run1';
          final page = await first.newPage();
          await page.goto(server.url('/hello'));
          await page
              .evaluate("() => localStorage.setItem('survivor', 'still here')");
          await page.evaluate("() => localStorage.getItem('survivor')");
          final tRun1 = sw.elapsedMilliseconds;
          stage = 'close1';
          await first.close();
          final tClose1 = sw.elapsedMilliseconds;
          stage = 'launch2 (close1 ended at ${tClose1}ms)';
          final second = await type.launchPersistentContext(profile.path,
              headless: true, args: logArgs(2));
          opened.add(second);
          final tLaunch2 = sw.elapsedMilliseconds;
          stage = 'run2';
          final page2 = await second.newPage();
          await page2.goto(server.url('/hello'));
          final value =
              await page2.evaluate("() => localStorage.getItem('survivor')");
          stage = 'close2';
          await second.close();
          final tClose2 = sw.elapsedMilliseconds;
          final ok = value == 'still here';
          if (!ok) failures++;
          print('$engine #$i ${ok ? 'ok' : 'VALUE=$value'} '
              'launch1=$tLaunch1 run1=${tRun1 - tLaunch1} '
              'close1=${tClose1 - tRun1} launch2=${tLaunch2 - tClose1} '
              'rest=${tClose2 - tLaunch2}');
        } catch (e, st) {
          failures++;
          print('$engine #$i FAIL at $stage after ${sw.elapsedMilliseconds}ms: '
              '$e\n$st');
          if (Platform.isWindows) {
            final ps = await Process.run('powershell', [
              '-NoProfile',
              '-Command',
              'Get-CimInstance Win32_Process | Where-Object { \$_.CommandLine '
                  "-like '*${p.basename(profile.path)}*' } | ForEach-Object { "
                  "'{0} parent={1} {2} {3}' -f \$_.ProcessId, "
                  '\$_.ParentProcessId, \$_.CreationDate, '
                  '\$_.CommandLine.Substring(0, '
                  '[Math]::Min(140, \$_.CommandLine.Length)) }',
            ]);
            print('--- processes on the profile now:\n'
                '${ps.stdout}${ps.stderr}');
          }
          for (final run in [1, 2]) {
            final log = File('${profile.path}_run$run.log');
            if (!log.existsSync()) continue;
            final lines = log.readAsLinesSync();
            print('--- run$run log (last 30 of ${lines.length}):');
            for (final l
                in lines.skip(lines.length > 30 ? lines.length - 30 : 0)) {
              print('   $l');
            }
          }
        } finally {
          // A failed iteration must not leave its browser running: leaked
          // browsers load the machine and fail the iterations after them.
          for (final context in opened) {
            if (!context.isClosed()) await context.close().catchError((_) {});
          }
        }
      }
      print('RESULT $engine failures=$failures/$n');
    }
    await server.stop();
  }, timeout: Timeout(Duration(minutes: 30)));
}
