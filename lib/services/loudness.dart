import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'paths.dart';
import 'tools.dart';

/// Loudness every track is brought to, in LUFS: what most streaming services play at.
const targetLufs = -14.0;

/// ReplayGain 2 tags aim at -18 LUFS; this moves them onto [targetLufs].
const replayGainOffset = targetLufs + 18;

/// The most a quiet track is lifted, in dB. More would clip its peaks.
const maxBoostDb = 4.0;

/// Reads "-6.54 dB" (or "+1.2", or "-6.54db") as a number of dB; null when it isn't one.
double? parseGain(String? text) {
  if (text == null) return null;
  final match = RegExp(r'^\s*([+-]?\d+(?:[.,]\d+)?)\s*(?:db)?\s*$', caseSensitive: false).firstMatch(text);
  return match == null ? null : double.tryParse(match.group(1)!.replaceAll(',', '.'));
}

/// The integrated loudness from the summary ffmpeg's ebur128 filter prints at the end.
double? parseEbur128(String log) {
  final summary = log.lastIndexOf('Integrated loudness:');
  if (summary < 0) return null;
  final match = RegExp(r'I:\s*([+-]?\d+(?:\.\d+)?)\s*LUFS').firstMatch(log.substring(summary));
  final value = match == null ? null : double.tryParse(match.group(1)!);
  // Silence measures as -70: nothing to level.
  return value == null || value <= -69 ? null : value;
}

/// dB to bring a track at [lufs] to the target, within limits.
double gainForLufs(double lufs) => (targetLufs - lufs).clamp(-20.0, maxBoostDb).toDouble();

/// dB from a ReplayGain tag value, moved to the target loudness.
double gainForReplayGain(double gain) => (gain + replayGainOffset).clamp(-20.0, maxBoostDb).toDouble();

double linear(double db) => math.pow(10, db / 20).toDouble();

/// Measured loudness per file, kept in loudness.json in the app's folder. A file is keyed by
/// its path, size and modified time, so an edited file is measured again.
class LoudnessCache {
  final Map<String, double> _lufs = {};
  bool _loaded = false;
  Future<void> _work = Future.value();
  final Set<String> _pending = {};

  Future<File> _file() async => File(p.join(await appDataDir(), 'loudness.json'));

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = jsonDecode(await (await _file()).readAsString());
      if (raw is Map) {
        raw.forEach((key, value) {
          if (key is String && value is num) _lufs[key] = value.toDouble();
        });
      }
    } catch (_) {
      // No cache yet.
    }
  }

  Future<String?> _key(String path) async {
    try {
      final stat = await File(path).stat();
      return '$path|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
    } catch (_) {
      return null;
    }
  }

  /// The loudness measured before, without measuring.
  Future<double?> known(String path) async {
    await _load();
    final key = await _key(path);
    return key == null ? null : _lufs[key];
  }

  /// Measures [path] with ffmpeg unless it is known; one file at a time. Null where ffmpeg is
  /// missing (phones) or the file can't be read.
  Future<double?> measure(String path) async {
    final cached = await known(path);
    if (cached != null) return cached;
    if (!isDesktop || !_pending.add(path)) return null;
    final done = Completer<double?>();
    _work = _work.then((_) async {
      try {
        if (!await hasTool(ToolName.ffmpeg)) {
          done.complete(null);
          return;
        }
        final log = await tool(
          ToolName.ffmpeg,
          ['-hide_banner', '-nostats', '-i', path, '-map', '0:a:0', '-af', 'ebur128=framelog=quiet', '-f', 'null', '-'],
          const Duration(minutes: 2),
          errors: true,
        );
        final lufs = parseEbur128(log);
        final key = await _key(path);
        if (lufs != null && key != null) {
          _lufs[key] = lufs;
          await _save();
        }
        done.complete(lufs);
      } catch (_) {
        done.complete(null);
      } finally {
        _pending.remove(path);
      }
    });
    return done.future;
  }

  Future<void> _save() async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(_lufs));
    } catch (_) {
      // Measured again next time.
    }
  }
}
