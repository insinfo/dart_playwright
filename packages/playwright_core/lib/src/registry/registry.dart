// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/playwright-core/src/server/registry/index.ts (executable and
// download path mappings, CDN mirror list)

import 'dart:convert';
import 'dart:io';
import 'package:playwright_isomorphic/path.dart' as path;
import 'package:playwright_protocol/playwright_protocol.dart';

import 'browser_descriptor.dart';
import 'browser_fetcher.dart';
import 'browsers_json.dart';
import 'host_platform.dart';

/// Central registry for managing browser binaries.
/// Handles resolution, caching, and downloading of official Playwright browsers.
class BrowserRegistry {
  late final String _cacheDir;
  late final List<BrowserDescriptor> _browsers;

  /// CDN mirrors for downloading binaries.
  static const cdnMirrors = [
    'https://cdn.playwright.dev/dbazure/download/playwright',
    'https://playwright.download.prss.microsoft.com/dbazure/download/playwright',
    'https://cdn.playwright.dev',
  ];

  BrowserRegistry() {
    _cacheDir = _resolveCacheDir();
    _browsers = _loadBrowsersJson();
  }

  List<BrowserDescriptor> get browsers => _browsers;

  String _resolveCacheDir() {
    final envPath = Platform.environment['PLAYWRIGHT_BROWSERS_PATH'];
    if (envPath != null && envPath.isNotEmpty) return envPath;

    if (Platform.isWindows) {
      final appData = Platform.environment['LOCALAPPDATA'] ??
          path.join(Platform.environment['USERPROFILE']!, 'AppData', 'Local');
      return path.join(appData, 'ms-playwright');
    } else if (Platform.isMacOS) {
      return path.join(
          Platform.environment['HOME']!, 'Library', 'Caches', 'ms-playwright');
    } else {
      final xdgCache = Platform.environment['XDG_CACHE_HOME'] ??
          path.join(Platform.environment['HOME']!, '.cache');
      return path.join(xdgCache, 'ms-playwright');
    }
  }

  List<BrowserDescriptor> _loadBrowsersJson() {
    final json = jsonDecode(browsersJsonString) as Map<String, dynamic>;
    final browsersList = json['browsers'] as List<dynamic>;
    return browsersList
        .map((b) => BrowserDescriptor.fromJson(b as Map<String, dynamic>))
        .toList();
  }

  BrowserDescriptor? getDescriptor(String name) {
    for (final b in _browsers) {
      if (b.name == name) return b;
    }
    return null;
  }

  /// Check if a browser is installed.
  bool isInstalled(String browserName) {
    final execPath = executablePath(browserName);
    return execPath != null && File(execPath).existsSync();
  }

  /// Caminho do ffmpeg, ou um erro que diz como instala-lo.
  ///
  /// O upstream trata o ffmpeg como um executavel a parte justamente por causa
  /// desta mensagem: sem ela o gravador de video falha com "arquivo nao
  /// encontrado" e ninguem descobre que faltou `playwright install ffmpeg`.
  String ffmpegExecutablePathOrDie() {
    final execPath = executablePath('ffmpeg');
    if (execPath == null) {
      throw PlaywrightException(
          'ffmpeg is not supported on ${HostPlatform.detect()}');
    }
    if (!File(execPath).existsSync()) {
      throw PlaywrightException('Video rendering requires ffmpeg binary.\n'
          'Please run the following command to download it:\n'
          '    dart run playwright install ffmpeg');
    }
    return execPath;
  }

  /// Get the executable path for a browser.
  String? executablePath(String browserName) {
    final descriptor = getDescriptor(browserName);
    if (descriptor == null) return null;

    final platform = HostPlatform.detect();
    final pathSegments = _executablePaths[browserName]?[platform];
    if (pathSegments == null) return null;

    final browserDir = _browserDirectory(browserName, _revisionOf(descriptor));
    return path.joinAll([browserDir, ...pathSegments]);
  }

  /// The revision of [descriptor] this machine installs: the WebKit of
  /// macOS 14 stays on an older one, which the CDN still has a build of.
  String _revisionOf(BrowserDescriptor descriptor) =>
      descriptor.effectiveRevision(HostPlatform.detectDetailed());

  String _browserDirectory(String browserName, String revision) {
    return path.join(_cacheDir, '$browserName-$revision');
  }

  /// Caminho do zip deste executavel no CDN, relativo ao mirror, ou `null` se
  /// a plataforma atual nao tem build.
  ///
  /// Separado do [install] para poder ser conferido sem baixar nada: uma
  /// entrada faltando na tabela so aparece, de outro modo, no meio de um
  /// `playwright install`.
  String? downloadUrl(String browserName) {
    final descriptor = getDescriptor(browserName);
    if (descriptor == null) return null;
    final platform = HostPlatform.detect();
    var downloadPath = _downloadPaths[browserName]?[platform];
    if (platform.startsWith('linux-') &&
        _linuxBuilds.containsKey(browserName)) {
      downloadPath = linuxDownloadPath(
          browserName, HostPlatform.linuxBuild(), platform == 'linux-arm64');
    }
    if (browserName == 'webkit' && platform.startsWith('mac-')) {
      return macWebKitDownloadPath(_revisionOf(descriptor),
          HostPlatform.macMajorVersion(), platform == 'mac-arm64');
    }
    if (downloadPath != null) {
      return downloadPath.replaceFirst('%s', _revisionOf(descriptor));
    }
    // Chromium e o headless shell vem do Chrome for Testing (CfT).
    final suffix = _cftSuffixes[browserName]?[platform];
    if (suffix != null && descriptor.browserVersion != null) {
      return 'builds/cft/${descriptor.browserVersion}/$suffix';
    }
    return null;
  }

  /// Install a specific browser.
  Future<void> install(String browserName,
      {void Function(double progress)? onProgress}) async {
    final descriptor = getDescriptor(browserName);
    if (descriptor == null) {
      throw PlaywrightException('Unknown browser: $browserName');
    }

    if (isInstalled(browserName)) {
      return; // Already installed
    }

    final platform = HostPlatform.detect();
    final revision = _revisionOf(descriptor);
    final url = downloadUrl(browserName);

    if (url == null) {
      throw PlaywrightException('$browserName is not available for $platform');
    }

    final browserDir = _browserDirectory(browserName, revision);

    await BrowserFetcher.downloadAndExtract(
      url: url,
      destinationDir: browserDir,
      onProgress: onProgress,
    );

    // Make binaries executable on Unix systems
    if (!Platform.isWindows) {
      final execPath = executablePath(browserName);
      if (execPath != null) {
        await Process.run('chmod', ['+x', execPath]);
      }
    }
  }

  /// Install all default browsers.
  Future<void> installAll(
      {void Function(String browser, double progress)? onProgress}) async {
    for (final browser in _browsers) {
      if (browser.installByDefault) {
        await install(browser.name, onProgress: (p) {
          onProgress?.call(browser.name, p);
        });
      }
    }
  }
}

// === Path Mappings (Extracted from TS official implementation) ===

const _executablePaths = <String, Map<String, List<String>?>>{
  'chromium': {
    'win-x64': ['chrome-win64', 'chrome.exe'],
    'mac-x64': [
      'chrome-mac-x64',
      'Google Chrome for Testing.app',
      'Contents',
      'MacOS',
      'Google Chrome for Testing'
    ],
    'mac-arm64': [
      'chrome-mac-arm64',
      'Google Chrome for Testing.app',
      'Contents',
      'MacOS',
      'Google Chrome for Testing'
    ],
    'linux-x64': ['chrome-linux64', 'chrome'],
    'linux-arm64': ['chrome-linux-arm64', 'chrome'],
  },
  'chromium-headless-shell': {
    'win-x64': ['chrome-headless-shell-win64', 'chrome-headless-shell.exe'],
    'mac-x64': ['chrome-headless-shell-mac-x64', 'chrome-headless-shell'],
    'mac-arm64': ['chrome-headless-shell-mac-arm64', 'chrome-headless-shell'],
    'linux-x64': ['chrome-headless-shell-linux64', 'chrome-headless-shell'],
    'linux-arm64': [
      'chrome-headless-shell-linux-arm64',
      'chrome-headless-shell'
    ],
  },
  'firefox': {
    'win-x64': ['firefox', 'firefox.exe'],
    'mac-x64': ['firefox', 'Nightly.app', 'Contents', 'MacOS', 'firefox'],
    'mac-arm64': ['firefox', 'Nightly.app', 'Contents', 'MacOS', 'firefox'],
    'linux-x64': ['firefox', 'firefox'],
    'linux-arm64': ['firefox', 'firefox'],
  },
  'webkit': {
    'win-x64': ['Playwright.exe'],
    'mac-x64': ['pw_run.sh'],
    'mac-arm64': ['pw_run.sh'],
    'linux-x64': ['pw_run.sh'],
    'linux-arm64': ['pw_run.sh'],
  },
  'ffmpeg': {
    'win-x64': ['ffmpeg-win64.exe'],
    'mac-x64': ['ffmpeg-mac'],
    'mac-arm64': ['ffmpeg-mac'],
    'linux-x64': ['ffmpeg-linux'],
    'linux-arm64': ['ffmpeg-linux'],
  },
};

const _downloadPaths = <String, Map<String, String?>>{
  'firefox': {
    'win-x64': 'builds/firefox/%s/firefox-win64.zip',
    'mac-x64': 'builds/firefox/%s/firefox-mac.zip',
    'mac-arm64': 'builds/firefox/%s/firefox-mac-arm64.zip',
  },
  // The macOS builds depend on the system version: `macWebKitDownloadPath`.
  'webkit': {
    'win-x64': 'builds/webkit/%s/webkit-win64.zip',
  },
  'ffmpeg': {
    'win-x64': 'builds/ffmpeg/%s/ffmpeg-win64.zip',
    'mac-x64': 'builds/ffmpeg/%s/ffmpeg-mac.zip',
    'mac-arm64': 'builds/ffmpeg/%s/ffmpeg-mac-arm64.zip',
    'linux-x64': 'builds/ffmpeg/%s/ffmpeg-linux.zip',
    'linux-arm64': 'builds/ffmpeg/%s/ffmpeg-linux-arm64.zip',
  },
};

/// O build Linux do Firefox e do WebKit e compilado por distribuicao, como
/// na tabela `DOWNLOAD_PATHS` do upstream: o do Ubuntu 22.04 roda num 24.04
/// contra bibliotecas que nao sao as dele.
const _linuxBuilds = <String, Map<String, String>>{
  'firefox': {
    'ubuntu22.04': 'ubuntu-22.04',
    'ubuntu24.04': 'ubuntu-24.04',
    'ubuntu26.04': 'ubuntu-24.04',
    'debian12': 'debian-12',
    'debian13': 'debian-13',
  },
  'webkit': {
    'ubuntu22.04': 'ubuntu-22.04',
    'ubuntu24.04': 'ubuntu-24.04',
    'ubuntu26.04': 'ubuntu-26.04',
    'debian12': 'debian-12',
    'debian13': 'debian-13',
  },
};

/// Caminho do zip de [browserName] para a distribuicao [linuxBuild] (como
/// `HostPlatform.linuxBuild` a devolve), ou `null` se ela nao tem build.
String? linuxDownloadPath(String browserName, String? linuxBuild, bool arm64) {
  final build = _linuxBuilds[browserName]?[linuxBuild];
  if (build == null) return null;
  return 'builds/$browserName/%s/$browserName-$build${arm64 ? '-arm64' : ''}.zip';
}

/// Os dois executaveis que vem do Chrome for Testing, por plataforma
/// (`cftUrl` do `registry/index.ts` do upstream).
const _cftSuffixes = <String, Map<String, String>>{
  'chromium': {
    'win-x64': 'win64/chrome-win64.zip',
    'mac-x64': 'mac-x64/chrome-mac-x64.zip',
    'mac-arm64': 'mac-arm64/chrome-mac-arm64.zip',
    'linux-x64': 'linux64/chrome-linux64.zip',
    'linux-arm64': 'linux-arm64/chrome-linux-arm64.zip',
  },
  'chromium-headless-shell': {
    'win-x64': 'win64/chrome-headless-shell-win64.zip',
    'mac-x64': 'mac-x64/chrome-headless-shell-mac-x64.zip',
    'mac-arm64': 'mac-arm64/chrome-headless-shell-mac-arm64.zip',
    'linux-x64': 'linux64/chrome-headless-shell-linux64.zip',
    'linux-arm64': 'linux-arm64/chrome-headless-shell-linux-arm64.zip',
  },
};

/// Caminho do zip do WebKit do macOS [macMajor], na revisao [revision].
String macWebKitDownloadPath(String revision, int macMajor, bool arm64) =>
    'builds/webkit/$revision/webkit-mac-${webkitMacBuild(macMajor)}'
    '${arm64 ? '-arm64' : ''}.zip';

/// O WebKit do macOS e compilado por versao do sistema: 14, 15 e 26. Uma
/// versao mais nova que a ultima conhecida usa a ultima, como o upstream faz
/// ao tratar `mac26` como teto.
String webkitMacBuild(int macMajor) {
  if (macMajor >= 26) return '26';
  if (macMajor >= 15) return '15';
  return '14';
}
