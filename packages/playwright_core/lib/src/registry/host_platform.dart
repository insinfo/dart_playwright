import 'dart:io';

/// Utility to detect the host platform for downloading browser binaries.
///
/// Returns platform identifiers that match Playwright's CDN URLs.
class HostPlatform {
  /// Get the basic platform identifier for download (e.g., win-x64, mac-arm64, linux-x64).
  static String detect() {
    if (Platform.isWindows) return 'win-x64';
    if (Platform.isMacOS) {
      final arch = _detectArch();
      return arch == 'arm64' ? 'mac-arm64' : 'mac-x64';
    }
    if (Platform.isLinux) {
      final arch = _detectArch();
      return arch == 'arm64' ? 'linux-arm64' : 'linux-x64';
    }
    return '<unknown>';
  }

  /// Get the detailed platform identifier including OS version for Linux/macOS.
  static String detectDetailed() {
    if (Platform.isWindows) return 'win64';
    if (Platform.isMacOS) {
      final version = _macOSVersion();
      final arch = _detectArch();
      final suffix = arch == 'arm64' ? '-arm64' : '';
      return 'mac$version$suffix';
    }
    if (Platform.isLinux) {
      final distro = _linuxDistro();
      final arch = _detectArch();
      final suffix = arch == 'arm64' ? '-arm64' : '-x64';
      return '$distro$suffix';
    }
    return '<unknown>';
  }

  static String _detectArch() {
    if (Platform.isMacOS || Platform.isLinux) {
      try {
        final result = Process.runSync('uname', ['-m']);
        final arch = (result.stdout as String).trim();
        if (arch == 'aarch64' || arch == 'arm64') return 'arm64';
      } catch (_) {
        // Fallback to x64 if uname fails
      }
    }
    return 'x64'; // Playwright only ships x64 for Windows
  }

  /// Versao maior do macOS (14, 15, 26...), ou 15 se nao puder ser lida.
  static int macMajorVersion() => int.parse(_macOSVersion());

  static String _macOSVersion() {
    try {
      final result = Process.runSync('sw_vers', ['-productVersion']);
      final version = (result.stdout as String).trim();
      final major = int.parse(version.split('.').first);
      return '$major';
    } catch (_) {
      return '15'; // Default fallback
    }
  }

  static String _linuxDistro() {
    try {
      final osRelease = File('/etc/os-release').readAsStringSync();
      return linuxBuildFor(osRelease) ?? 'ubuntu24.04';
    } catch (_) {
      return 'ubuntu24.04';
    }
  }

  /// A distribuicao cujo build do Firefox e do WebKit serve a este Linux
  /// (`ubuntu22.04`, `ubuntu24.04`, `debian12`...), ou `null` quando o
  /// upstream nao tem build para ela.
  static String? linuxBuild() {
    try {
      return linuxBuildFor(File('/etc/os-release').readAsStringSync());
    } catch (_) {
      return 'ubuntu24.04';
    }
  }

  /// [linuxBuild] a partir do conteudo de `/etc/os-release`, com as regras
  /// do `calculatePlatform` do upstream: derivados do Ubuntu com as mesmas
  /// versoes, o Mint pela sua propria numeracao, o Debian 12 e 13 (e o
  /// testing, sem versao), e o Ubuntu 24.04 para o resto.
  static String? linuxBuildFor(String osRelease) {
    String? id;
    String? versionId;
    for (final line in osRelease.split('\n')) {
      if (line.startsWith('ID=')) id = _unquote(line.substring(3));
      if (line.startsWith('VERSION_ID=')) {
        versionId = _unquote(line.substring(11));
      }
    }
    final major = int.tryParse((versionId ?? '').split('.').first);
    if (const ['ubuntu', 'pop', 'neon', 'tuxedo'].contains(id) &&
        major != null) {
      if (major < 22) return null;
      if (major < 24) return 'ubuntu22.04';
      if (major < 26) return 'ubuntu24.04';
      if (major < 28) return 'ubuntu26.04';
      return null;
    }
    if (id == 'linuxmint' && major != null) {
      if (major <= 20) return null;
      if (major == 21) return 'ubuntu22.04';
      return 'ubuntu24.04';
    }
    if (id == 'debian' || id == 'raspbian') {
      if (versionId == '11') return null;
      if (versionId == '12') return 'debian12';
      if (versionId == '13' || (versionId ?? '').isEmpty) return 'debian13';
    }
    return 'ubuntu24.04';
  }

  static String _unquote(String value) => value.trim().replaceAll('"', '');
}
