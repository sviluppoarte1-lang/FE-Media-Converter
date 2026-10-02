import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Detects bundled `scripts/python` (deb install or dev tree) and runs [setup_python_env.sh].
///
/// The venv itself lives in a per-user writable directory
/// (`~/.local/share/fe-media-converter/python-venv`), never under
/// `/usr/share/...` which is root-owned on deb installs. A legacy
/// root-created venv next to the scripts is still *used* when present
/// (read-only use is fine), but all new setups go to the user directory.
class PythonEnvSetupService {
  static const String prefsKeyCompleted = 'python_env_setup_completed';
  static const String prefsKeySkipped = 'python_env_setup_skipped';

  /// App root: `/usr/share/video-converter-pro` when installed from .deb, else walk up from executable.
  static String? getBundledAppRoot() {
    try {
      final executable = Platform.resolvedExecutable;
      final executableDir = path.dirname(executable);
      if (executableDir.contains('/usr/share/video-converter-pro')) {
        return '/usr/share/video-converter-pro';
      }
      var dir = executableDir;
      for (var i = 0; i < 12; i++) {
        final scriptsPath = path.join(dir, 'scripts', 'python');
        if (Directory(scriptsPath).existsSync()) return dir;
        final parent = path.dirname(dir);
        if (parent == dir) break;
        dir = parent;
      }
      if (Directory(path.join(Directory.current.path, 'scripts', 'python')).existsSync()) {
        return Directory.current.path;
      }
    } catch (_) {}
    return null;
  }

  static String? getPythonScriptsDirectory() {
    final root = getBundledAppRoot();
    if (root == null) return null;
    final p = path.join(root, 'scripts', 'python');
    return Directory(p).existsSync() ? p : null;
  }

  /// Writable per-user venv location. Respects XDG and snap user data dirs.
  static String getUserVenvDir() {
    final env = Platform.environment;
    final snapUserData = env['SNAP_USER_DATA'] ?? env['SNAP_USER_COMMON'];
    if (snapUserData != null && snapUserData.isNotEmpty) {
      return path.join(snapUserData, 'python-venv');
    }
    final xdgData = env['XDG_DATA_HOME'];
    if (xdgData != null && xdgData.isNotEmpty) {
      return path.join(xdgData, 'fe-media-converter', 'python-venv');
    }
    final home = env['HOME'] ?? env['USERPROFILE'];
    if (home != null && home.isNotEmpty) {
      return path.join(home, '.local', 'share', 'fe-media-converter', 'python-venv');
    }
    return path.join(Directory.systemTemp.path, 'fe-media-converter-python-venv');
  }

  static String get userVenvPython =>
      path.join(getUserVenvDir(), 'bin', 'python3');

  /// Legacy venv next to the bundled scripts (e.g. created as root under
  /// /usr/share on old installs). Usable when present, never created anew.
  static String? getLegacyVenvPython() {
    final dir = getPythonScriptsDirectory();
    if (dir == null) return null;
    final p = path.join(dir, 'venv', 'bin', 'python3');
    return File(p).existsSync() ? File(p).absolute.path : null;
  }

  /// Preferred interpreter: user venv first, then legacy bundled venv.
  static String resolveVenvPython() {
    final userPy = File(userVenvPython);
    if (userPy.existsSync()) return userPy.absolute.path;
    final legacy = getLegacyVenvPython();
    if (legacy != null) return legacy;
    return userVenvPython;
  }

  static bool isUserVenvReady() => File(userVenvPython).existsSync();

  static bool isVenvReady(String scriptsDir) {
    if (isUserVenvReady()) return true;
    final py = File(path.join(scriptsDir, 'venv', 'bin', 'python3'));
    return py.existsSync();
  }

  /// Linux + bundled scripts + no usable venv → show first-run dialog (unless skipped/done).
  static bool shouldOfferSetup() {
    if (!Platform.isLinux) return false;
    final dir = getPythonScriptsDirectory();
    if (dir == null) return false;
    final setup = File(path.join(dir, 'setup_python_env.sh'));
    if (!setup.existsSync()) return false;
    return !isVenvReady(dir);
  }

  /// True when the setup log points at the missing Debian/Ubuntu venv package.
  static bool logMentionsMissingVenvPackage(Iterable<String> lines) {
    return lines.any((l) =>
        l.contains('ensurepip') ||
        l.contains('python3-venv') ||
        l.contains('-venv package'));
  }

  /// True when the setup log points at a write-permission problem.
  static bool logMentionsPermission(Iterable<String> lines) {
    return lines.any((l) =>
        l.contains('Permission denied') ||
        l.contains('not writable') ||
        l.contains('cannot write to'));
  }

  /// Runs [setup_python_env.sh] with VENV_DIR pointed at the user directory;
  /// streams combined stdout/stderr as lines.
  static Future<int> runSetup({
    required void Function(String line) onLine,
  }) async {
    final dir = getPythonScriptsDirectory();
    if (dir == null) return -1;

    final venvDir = getUserVenvDir();
    try {
      await Directory(venvDir).create(recursive: true);
    } catch (e) {
      onLine('ERROR: cannot create $venvDir: $e');
      return 3;
    }

    final process = await Process.start(
      '/bin/bash',
      ['./setup_python_env.sh'],
      workingDirectory: dir,
      environment: {...Platform.environment, 'VENV_DIR': venvDir},
      runInShell: false,
    );

    void addStream(Stream<List<int>> stream) {
      stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.isNotEmpty) onLine(line);
      });
    }

    addStream(process.stdout);
    addStream(process.stderr);

    return process.exitCode;
  }
}
