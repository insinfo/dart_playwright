// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/playwright-core/src/server/registry/dependencies.ts
// (installDependenciesLinux, reportMissingDependenciesLinux,
// transformCommandsForRoot)

import 'dart:io';

import 'package:playwright_protocol/playwright_protocol.dart';

import 'host_platform.dart';
import 'native_deps.dart';

/// The dependency group of each installable browser, as upstream's
/// `_dependencyGroup`. `tools` (fonts and Xvfb) always comes along.
const Map<String, String> kDependencyGroups = {
  'chromium': 'chromium',
  'chromium-headless-shell': 'chromium',
  'firefox': 'firefox',
  'webkit': 'webkit',
};

/// The groups `install-deps` covers for [browsers], the browser names of the
/// command line; none means every browser, as upstream.
Set<String> dependencyGroupsFor(Iterable<String> browsers) {
  final names = browsers.isEmpty ? kDependencyGroups.keys : browsers;
  final groups = <String>{'tools'};
  for (final name in names) {
    final group = kDependencyGroups[name];
    if (group == null && name != 'ffmpeg') {
      throw PlaywrightException('Unknown browser: $name');
    }
    if (group != null) groups.add(group);
  }
  return groups;
}

/// The packages of [groups] for the Linux build [linuxBuild]
/// (`HostPlatform.linuxBuild`), without repeats, or null when upstream has no
/// list for it.
List<String>? linuxDependencyPackages(String? linuxBuild, Set<String> groups) {
  final info = linuxNativeDeps[linuxBuild];
  if (info == null) return null;
  final packages = <String>{};
  for (final group in groups) {
    packages.addAll(info[group] ?? const []);
  }
  return packages.toList();
}

/// The packages `apt-get install -s` says it would install, i.e. the ones
/// missing, from its output.
List<String> missingPackagesFromAptSimulation(String stdout) => [
      for (final line in stdout.split('\n'))
        if (RegExp(r'^Inst (\S+) ').firstMatch(line) case final match?)
          match.group(1)!,
    ];

/// Installs the system packages the browsers of [groups] need, with
/// `apt-get`, as `npx playwright install-deps` does.
///
/// With [dryRun] nothing is installed: `apt-get install -s` reports what is
/// missing, and the result is false when something is. Only Linux has
/// anything to install; elsewhere this does nothing.
Future<bool> installDependencies(Set<String> groups,
    {bool dryRun = false, void Function(String line)? log}) async {
  final void Function(String) say = log ?? stdout.writeln;
  if (!Platform.isLinux) {
    // Upstream installs a media pack on Windows for Chromium's codecs; the
    // browsers run without it, and macOS needs nothing at all.
    say('No system dependencies to install on ${Platform.operatingSystem}.');
    return true;
  }
  var build = HostPlatform.linuxBuild();
  if (build == null || !linuxNativeDeps.containsKey(build)) {
    say('BEWARE: your OS is not officially supported by Playwright; '
        'installing dependencies for ubuntu24.04 as a fallback.');
    build = 'ubuntu24.04';
  }
  final packages = linuxDependencyPackages(build, groups)!;
  if (dryRun) return _reportMissing(packages, say);

  say('Installing dependencies...');
  final commands = [
    'apt-get update',
    ['apt-get', 'install', '-y', '--no-install-recommends', ...packages]
        .join(' '),
  ];
  final root = await _commandForRoot(commands);
  if (root.elevated) say('Switching to root user to install dependencies...');
  final process = await Process.start(root.command, root.args,
      mode: ProcessStartMode.inheritStdio);
  final code = await process.exitCode;
  if (code != 0) {
    throw PlaywrightException('Installation process exited with code: $code');
  }
  return true;
}

Future<bool> _reportMissing(
    List<String> packages, void Function(String) say) async {
  final ProcessResult result;
  try {
    result = await Process.run(
        'apt-get', ['install', '-s', '--no-install-recommends', ...packages]);
  } on ProcessException catch (error) {
    throw PlaywrightException("Failed to run 'apt-get install -s' to "
        'simulate dependency install: ${error.message}');
  }
  if (result.exitCode != 0) {
    final output = '${result.stderr}'.isEmpty ? result.stdout : result.stderr;
    throw PlaywrightException(
        "'apt-get install -s' exited with code ${result.exitCode}:\n$output");
  }
  final missing = missingPackagesFromAptSimulation('${result.stdout}')..sort();
  if (missing.isEmpty) {
    say('All system dependencies are installed.');
    return true;
  }
  say('Missing system dependencies (${missing.length}):\n'
      '${missing.map((p) => '  $p').join('\n')}');
  return false;
}

/// dependencies.ts#transformCommandsForRoot: as root, a plain shell; else
/// `sudo` when there is one, and `su` as the last resort.
Future<({String command, List<String> args, bool elevated})> _commandForRoot(
    List<String> commands) async {
  final script = commands.join('&& ');
  final uid = await Process.run('id', ['-u']);
  if ('${uid.stdout}'.trim() == '0') {
    return (command: 'sh', args: ['-c', script], elevated: false);
  }
  final sudo = await Process.run('which', ['sudo']);
  if (sudo.exitCode == 0) {
    return (command: 'sudo', args: ['--', 'sh', '-c', script], elevated: true);
  }
  return (command: 'su', args: ['root', '-c', script], elevated: true);
}
