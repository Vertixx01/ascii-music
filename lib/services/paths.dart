import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

final bool isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
final bool isMobile = Platform.isAndroid || Platform.isIOS;

/// Where the app keeps its own files: caches, the library index, installed tools.
Future<String> appDataDir() async => (await getApplicationSupportDirectory()).path;

Future<String> tempDir() async => (await getTemporaryDirectory()).path;

String get _home => Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';

String? _xdgDir(String name) {
  try {
    final result = Process.runSync('xdg-user-dir', [name]);
    final dir = (result.stdout as String).trim();
    if (result.exitCode == 0 && dir.isNotEmpty && dir != _home) return dir;
  } catch (_) {
    // Not a desktop with xdg-user-dirs.
  }
  return null;
}

Future<String> _userDir(String xdg, String name) async {
  if (Platform.isLinux) return _xdgDir(xdg) ?? p.join(_home, name);
  if (Platform.isWindows || Platform.isMacOS) return p.join(_home, name);
  if (Platform.isAndroid) {
    // Prefer app-scoped external storage so writes succeed under Android 11+ scoped storage.
    final ext = await getExternalStorageDirectory();
    if (ext != null) return p.join(ext.path, name);
  }
  return (await getApplicationDocumentsDirectory()).path;
}

Future<String> musicDir() => _userDir('MUSIC', 'Music');
Future<String> picturesDir() => _userDir('PICTURES', 'Pictures');
Future<String> videosDir() => _userDir('VIDEOS', Platform.isMacOS ? 'Movies' : 'Videos');

String baseName(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.isEmpty ? path : parts.last;
}

String stem(String path) => baseName(path).replaceFirst(RegExp(r'\.[^.]+$'), '');

Future<bool> exists(String path) => FileSystemEntity.type(path).then((type) => type != FileSystemEntityType.notFound);
