/*
 * yt-dlp and ffmpeg: found on the PATH, or installed by the app into its own folder.
 * They run on Windows, macOS and Linux; phones and tablets cannot run them.
 */
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import 'paths.dart';

enum ToolName { ytDlp, ffmpeg }

extension on ToolName {
  String get command => this == ToolName.ytDlp ? 'yt-dlp' : 'ffmpeg';
}

const _unsupported = 'yt-dlp and ffmpeg run on Windows, macOS and Linux, so this is not available on this device.';

/// Runs a program without a shell, so nothing in the arguments is interpreted. Fails with its last line.
/// Returns what the program printed: stdout, or stderr with [errors] (ffmpeg reports there).
Future<String> run(String program, List<String> args, Duration timeout, {void Function(IOSink stdin)? feed, bool errors = false}) async {
  final process = await Process.start(program, args, runInShell: false);
  final out = StringBuffer();
  final err = StringBuffer();
  final outDone = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(out.write).asFuture<void>();
  final errDone = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(err.write).asFuture<void>();
  if (feed != null) feed(process.stdin);
  var timedOut = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    // The program may have started others underneath it: on Windows the whole tree has to be ended.
    if (Platform.isWindows) {
      Process.run('taskkill', ['/pid', '${process.pid}', '/T', '/F']);
    } else {
      process.kill();
    }
  });
  final code = await process.exitCode;
  timer.cancel();
  await Future.wait([outDone, errDone]).catchError((_) => <void>[]);
  if (timedOut) throw const FriendlyError('That took too long and was stopped. Check the connection and try again.', code: 'TIMEOUT');
  if (code != 0) {
    final lines = '$out\n$err'.split(RegExp(r'\r?\n')).map((line) => line.trim()).where((line) => line.isNotEmpty).toList();
    final last = lines.isEmpty ? '$program failed ($code).' : lines.last;
    throw FriendlyError(last.length > 200 ? last.substring(0, 200) : last);
  }
  return errors ? err.toString() : out.toString();
}

bool _isMissing(Object error) => error is ProcessException && (error.errorCode == 2 || error.errorCode == 0 && error.message.contains('No such file'));

Future<String> _toolsDir() async => p.join(await appDataDir(), 'tools');
String _exe(String name) => Platform.isWindows ? '$name.exe' : name;

/// Where the app keeps its own copy of a tool.
Future<String> ownCopy(ToolName name) async => p.join(await _toolsDir(), _exe(name.command));

/// Where a tool can be run from: its name on the PATH, the app's own copy, or an Echolite install (which ships both).
final _found = <ToolName, String>{};

Future<String?> toolPath(ToolName name) async {
  // Android: yt-dlp runs inside the app once online mode is set up; there is no ffmpeg.
  if (Platform.isAndroid) return name == ToolName.ytDlp && await _phoneOn() ? 'built in' : null;
  if (!isDesktop) return null;
  final known = _found[name];
  if (known != null) return known;
  final found = await _lookUp(name);
  if (found != null) _found[name] = found;
  return found;
}

Future<String?> _lookUp(ToolName name) async {
  try {
    await Process.run(name.command, [name == ToolName.ffmpeg ? '-version' : '--version']).timeout(const Duration(seconds: 15));
    return name.command;
  } catch (_) {
    // Not on the PATH.
  }
  final own = await ownCopy(name);
  if (await exists(own)) return own;
  if (Platform.isWindows) {
    final env = Platform.environment;
    for (final folder in [env['ProgramFiles'], if (env['LOCALAPPDATA'] != null) p.join(env['LOCALAPPDATA']!, 'Programs')]) {
      if (folder == null) continue;
      final bundled = p.join(folder, 'Echolite', '${name.command}.exe');
      if (await exists(bundled)) return bundled;
    }
  }
  return null;
}

/// Runs yt-dlp or ffmpeg from wherever it is found.
Future<String> tool(ToolName name, List<String> args, Duration timeout, {void Function(IOSink stdin)? feed, bool errors = false}) async {
  if (Platform.isAndroid && name == ToolName.ytDlp) {
    if (!await _phoneOn()) throw const FriendlyError('Online mode is not set up yet.', code: 'MISSING');
    return _phoneRun(args, timeout);
  }
  if (!isDesktop) throw const FriendlyError(_unsupported, code: 'UNSUPPORTED');
  final program = await toolPath(name);
  if (program == null) throw FriendlyError('${name.command} was not found.', code: 'MISSING');
  var full = args;
  if (name == ToolName.ytDlp) {
    // yt-dlp looks for ffmpeg on the PATH; the app's copy (or Echolite's) is not there, so point at it.
    final ffmpeg = await toolPath(ToolName.ffmpeg);
    if (ffmpeg != null && ffmpeg != 'ffmpeg') full = ['--ffmpeg-location', p.dirname(ffmpeg), ...full];
    // Config files in the user's folders could add options (an --exec, say): use only what is passed here.
    full = ['--ignore-config', ...full];
  }
  try {
    return await run(program, full, timeout, feed: feed, errors: errors);
  } on ProcessException catch (error) {
    if (_isMissing(error)) throw FriendlyError('${name.command} was not found.', code: 'MISSING');
    rethrow;
  }
}

/// Whether yt-dlp or ffmpeg can be run here.
Future<bool> hasTool(ToolName name) async => await toolPath(name) != null;

Future<Tools> checkTools() async {
  final found = await Future.wait([hasTool(ToolName.ytDlp), hasTool(ToolName.ffmpeg)]);
  return Tools(ytDlp: found[0], ffmpeg: found[1]);
}

const _ytDlpRelease = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download';
const _ffmpegRelease = 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest';

/// The official builds for this system: yt-dlp's own, and the ffmpeg builds the yt-dlp project publishes.
({String ytDlp, String? ffmpeg})? _builds() {
  final arm = Platform.version.contains('arm64') || Platform.version.contains('aarch64');
  if (Platform.isWindows) return (ytDlp: 'yt-dlp.exe', ffmpeg: 'ffmpeg-master-latest-win64-gpl.zip');
  if (Platform.isLinux) {
    return arm
        ? (ytDlp: 'yt-dlp_linux_aarch64', ffmpeg: 'ffmpeg-master-latest-linuxarm64-gpl.tar.xz')
        : (ytDlp: 'yt-dlp_linux', ffmpeg: 'ffmpeg-master-latest-linux64-gpl.tar.xz');
  }
  // No ffmpeg build is published for macOS there: it has to come from the system (for example Homebrew).
  if (Platform.isMacOS) return (ytDlp: 'yt-dlp_macos', ffmpeg: null);
  return null;
}

/// Downloads a release file, checks it against the release's published SHA-256 list, and resolves to its path.
Future<String> _download(String release, String file, String sums, String folder, void Function(String) report) async {
  final client = http.Client();
  try {
    final listed = await client.get(Uri.parse('$release/$sums')).timeout(const Duration(seconds: 30));
    if (listed.statusCode != 200) throw FriendlyError('Could not read the checksums for $file.');
    String? wanted;
    for (final line in listed.body.split(RegExp(r'\r?\n'))) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length >= 2 && parts[1].replaceFirst(RegExp(r'^\*'), '') == file) {
        wanted = parts[0].toLowerCase();
        break;
      }
    }
    if (wanted == null) throw FriendlyError("$file is not in its release's checksum list.");

    final response = await client.send(http.Request('GET', Uri.parse('$release/$file'))).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) throw FriendlyError('Could not download $file (${response.statusCode}).');
    final total = response.contentLength ?? 0;
    int megabytes(int bytes) => (bytes / 1048576).round();
    final target = p.join(folder, file);
    final out = File(target).openWrite();
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    var done = 0;
    var shown = -1;
    try {
      await for (final chunk in response.stream.timeout(const Duration(seconds: 60))) {
        hash.add(chunk);
        out.add(chunk);
        done += chunk.length;
        if (megabytes(done) != shown) {
          shown = megabytes(done);
          report('Downloading $file: $shown${total > 0 ? ' of ${megabytes(total)}' : ''} MB');
        }
      }
    } finally {
      await out.close();
    }
    hash.close();
    if (digest.value.toString() != wanted) {
      await File(target).delete().catchError((_) => File(target));
      throw FriendlyError('$file did not match its published checksum, so it was not installed.');
    }
    return target;
  } on TimeoutException {
    throw const FriendlyError('That took too long and was stopped. Check the connection and try again.', code: 'TIMEOUT');
  } on SocketException {
    throw const FriendlyError('Could not reach the service. Check the connection.');
  } finally {
    client.close();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

Future<String?> _findFile(Directory folder, String name) async {
  await for (final entry in folder.list(recursive: true, followLinks: false)) {
    if (entry is File && p.basename(entry.path) == name) return entry.path;
  }
  return null;
}

Future<void>? _installing;

/// Puts yt-dlp and ffmpeg into the app's own folder when they are not already on this computer.
/// With [update], also replaces the app's own yt-dlp with the newest release.
Future<void> installTools(void Function(String) report, {bool update = false}) {
  return _installing ??= () async {
    try {
      if (Platform.isAndroid) return await _phoneSetUp(report, update: update);
      if (!isDesktop) throw const FriendlyError(_unsupported, code: 'UNSUPPORTED');
      _found.clear();
      final builds = _builds();
      if (builds == null) {
        throw const FriendlyError('There are no ready-made yt-dlp and ffmpeg builds for this system. Install them yourself and put them on the PATH.');
      }
      await Directory(await _toolsDir()).create(recursive: true);
      final temp = await Directory(await tempDir()).createTemp('ascii-music-tools-');
      try {
        final ownYtDlp = await ownCopy(ToolName.ytDlp);
        if (!await hasTool(ToolName.ytDlp) || (update && await exists(ownYtDlp))) {
          final file = await _download(_ytDlpRelease, builds.ytDlp, 'SHA2-256SUMS', temp.path, report);
          await File(file).copy(ownYtDlp);
          if (!Platform.isWindows) await Process.run('chmod', ['755', ownYtDlp]);
        }
        if (!await hasTool(ToolName.ffmpeg)) {
          if (builds.ffmpeg == null) {
            throw const FriendlyError('yt-dlp is installed. ffmpeg has no ready-made build for macOS here: install it with "brew install ffmpeg".');
          }
          final archive = await _download(_ffmpegRelease, builds.ffmpeg!, 'checksums.sha256', temp.path, report);
          report('Unpacking ffmpeg…');
          // Windows ships a tar that reads zip files; a tar found on the PATH might not.
          final tar = Platform.isWindows ? p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'System32', 'tar.exe') : 'tar';
          final unpacked = await Directory(p.join(temp.path, 'ffmpeg')).create();
          await run(tar, ['-xf', archive, '-C', unpacked.path], const Duration(minutes: 5));
          final found = await _findFile(unpacked, _exe('ffmpeg'));
          if (found == null) throw const FriendlyError('The ffmpeg download did not contain ffmpeg.');
          final own = await ownCopy(ToolName.ffmpeg);
          await File(found).copy(own);
          if (!Platform.isWindows) await Process.run('chmod', ['755', own]);
        }
        report('');
      } finally {
        await temp.delete(recursive: true).catchError((_) => temp);
      }
    } finally {
      _found.clear();
      _installing = null;
    }
  }();
}

// ---------- Android: yt-dlp runs inside the app (see OnlineEngine.kt) ----------

const _phone = MethodChannel('ascii_music/online');
int _phoneRuns = 0;

/// Online mode on a phone is off until it is set up; this file remembers that.
Future<File> _phoneMarker() async => File(p.join(await _toolsDir(), 'online_on'));
Future<bool> _phoneOn() async => (await _phoneMarker()).exists();

Future<void> _phoneSetUp(void Function(String) report, {bool update = false}) async {
  try {
    report('Unpacking the online engine…');
    await _phone.invokeMethod<String>('init').timeout(const Duration(minutes: 3));
    try {
      await _phoneUpdate(report);
    } catch (_) {
      // The copy inside the app still searches, but YouTube refuses many of its downloads:
      // only a requested update has to succeed; setting up goes on and a later one can retry.
      if (update) rethrow;
    }
    final marker = await _phoneMarker();
    await marker.parent.create(recursive: true);
    await marker.writeAsString('on');
    report('');
  } on PlatformException catch (error) {
    throw FriendlyError(_phoneError(error, 'Online mode could not be set up.'));
  } on TimeoutException {
    throw const FriendlyError('Setting up took too long. Check the connection and try again.', code: 'TIMEOUT');
  }
}

/// Puts the newest yt-dlp release into the engine. It comes from the release's direct download
/// link and is checked against the release's SHA-256 list, as on a computer. GitHub's API, which
/// the engine's own updater asks, turns away phones that share an address once it is busy:
/// that updater is only the fallback.
Future<void> _phoneUpdate(void Function(String) report) async {
  report('Downloading the latest yt-dlp…');
  final temp = await Directory(await tempDir()).createTemp('ascii-music-ytdlp-');
  try {
    final file = await _download(_ytDlpRelease, 'yt-dlp', 'SHA2-256SUMS', temp.path, report);
    await _phone.invokeMethod<String>('install', {'path': file}).timeout(const Duration(minutes: 1));
  } catch (_) {
    await _phone.invokeMethod<String>('update').timeout(const Duration(minutes: 3));
  } finally {
    await temp.delete(recursive: true).catchError((_) => temp);
  }
}

Future<String> _phoneRun(List<String> args, Duration timeout) async {
  final id = 'run${++_phoneRuns}';
  try {
    // Python starts slowly on a phone: allow twice the desktop time.
    final out = await _phone.invokeMethod<String>('run', {
      'args': ['--ignore-config', ...args],
      'id': id,
    }).timeout(timeout * 2);
    return out ?? '';
  } on TimeoutException {
    await _phone.invokeMethod('kill', {'id': id}).catchError((_) => null);
    rethrow;
  } on PlatformException catch (error) {
    throw FriendlyError(_phoneError(error, 'yt-dlp could not do that.'));
  }
}

/// The last "ERROR:" line yt-dlp printed, or a plain fallback.
String _phoneError(PlatformException error, String fallback) {
  final lines = const LineSplitter().convert(error.message ?? '').map((line) => line.trim()).where((line) => line.isNotEmpty).toList();
  final last = lines.lastWhere((line) => line.startsWith('ERROR:'), orElse: () => lines.isEmpty ? '' : lines.last);
  if (last.isEmpty) return fallback;
  final text = last.replaceFirst(RegExp(r'^ERROR:\s*(\[[^\]]+\]\s*)?'), '');
  return text.length > 200 ? '${text.substring(0, 200)}…' : text;
}
