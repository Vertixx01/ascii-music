import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'models.dart';

/// What the app remembers about listening to one file.
class TrackStats {
  TrackStats({this.title = '', this.artist = ''});

  String title;
  String artist;
  int plays = 0;
  int skips = 0;

  /// Length in seconds, when known.
  double seconds = 0;

  /// Milliseconds since the epoch; 0 for never.
  int lastPlayed = 0;

  /// Plays per month, keyed "2026-12", for the monthly recap.
  final Map<String, int> months = {};

  Map<String, Object> toJson() => {
        'title': title,
        'artist': artist,
        'plays': plays,
        'skips': skips,
        if (seconds > 0) 'seconds': seconds,
        'last': lastPlayed,
        if (months.isNotEmpty) 'months': months,
      };

  static TrackStats fromJson(Map raw) {
    int number(Object? value) => value is num ? value.toInt() : 0;
    final stats = TrackStats(title: raw['title'] is String ? raw['title'] as String : '', artist: raw['artist'] is String ? raw['artist'] as String : '')
      ..plays = number(raw['plays'])
      ..skips = number(raw['skips'])
      ..seconds = raw['seconds'] is num ? (raw['seconds'] as num).toDouble() : 0
      ..lastPlayed = number(raw['last']);
    final months = raw['months'];
    if (months is Map) {
      months.forEach((key, value) {
        if (key is String && value is num) stats.months[key] = value.toInt();
      });
    }
    return stats;
  }
}

String monthKey(DateTime when) => '${when.year}-${when.month.toString().padLeft(2, '0')}';

/// A play counts once half the track, or four minutes of it, has been heard.
double secondsToCount(double duration) => duration > 0 ? math.min(duration / 2, 240) : 240;

/// Play counts, skips and last-played times per file, kept in stats.json.
class PlayStats {
  PlayStats(this.file);

  final File file;
  final Map<String, TrackStats> tracks = {};

  Future<void> load() async {
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is Map) {
        raw.forEach((key, value) {
          if (key is String && value is Map) tracks[key] = TrackStats.fromJson(value);
        });
      }
    } catch (_) {
      // No history yet.
    }
  }

  Future<void>? _saving;
  bool _again = false;

  /// Writes the file; calls that come in while a write is under way are folded into one more.
  Future<void> save() async {
    if (_saving != null) {
      _again = true;
      return _saving;
    }
    _saving = () async {
      do {
        _again = false;
        try {
          await file.parent.create(recursive: true);
          final temp = File('${file.path}.part');
          await temp.writeAsString(jsonEncode({for (final e in tracks.entries) e.key: e.value.toJson()}));
          await temp.rename(file.path);
        } catch (_) {
          // Kept in memory; written with the next play.
        }
      } while (_again);
    }();
    await _saving;
    _saving = null;
  }

  TrackStats _for(QueueItem item) {
    final stats = tracks.putIfAbsent(item.path, TrackStats.new);
    if (item.title.isNotEmpty) stats.title = item.title;
    if (item.artist.isNotEmpty) stats.artist = item.artist;
    if (item.duration > 0) stats.seconds = item.duration;
    return stats;
  }

  void played(QueueItem item, [DateTime? at]) {
    final when = at ?? DateTime.now();
    final stats = _for(item)
      ..plays += 1
      ..lastPlayed = when.millisecondsSinceEpoch;
    stats.months.update(monthKey(when), (n) => n + 1, ifAbsent: () => 1);
  }

  void skipped(QueueItem item) => _for(item).skips += 1;

  int playsOf(String path) => tracks[path]?.plays ?? 0;
}

/// The lists the playlists panel builds from listening history, newest knowledge first.
class SmartList {
  const SmartList(this.name, this.tracks);
  final String name;
  final List<LibraryTrack> tracks;
}

List<SmartList> smartLists(List<LibraryTrack> library, PlayStats stats, {DateTime? now, int limit = 50}) {
  final today = now ?? DateTime.now();
  final ago = today.subtract(const Duration(days: 90)).millisecondsSinceEpoch;
  TrackStats? of(LibraryTrack track) => stats.tracks[track.path];

  final most = [for (final t in library) if ((of(t)?.plays ?? 0) > 0) t]
    ..sort((a, b) => of(b)!.plays.compareTo(of(a)!.plays));
  final recent = [...library]..sort((a, b) => b.mtime.compareTo(a.mtime));
  final never = [for (final t in library) if ((of(t)?.plays ?? 0) == 0) t];
  final forgotten = [for (final t in library) if ((of(t)?.plays ?? 0) > 0 && of(t)!.lastPlayed < ago) t]
    ..sort((a, b) => of(a)!.lastPlayed.compareTo(of(b)!.lastPlayed));

  return [
    SmartList('most played', most.take(limit).toList()),
    SmartList('recently added', recent.take(limit).toList()),
    SmartList('never played', never.take(limit).toList()),
    SmartList('not heard in a while', forgotten.take(limit).toList()),
  ];
}

/// One month of listening, for the recap card.
class Recap {
  const Recap(this.month, this.plays, this.minutes, this.top, this.topArtist);
  final String month;
  final int plays;
  final int minutes;

  /// The most played tracks, most first: (path, title, artist, plays).
  final List<(String, String, String, int)> top;
  final String topArtist;
}

/// The recap for [month] ("2026-12"); null when nothing was played then.
Recap? recapFor(PlayStats stats, String month) {
  final rows = <(String, String, String, int)>[];
  final artists = <String, int>{};
  var plays = 0;
  var seconds = 0.0;
  stats.tracks.forEach((path, track) {
    final n = track.months[month] ?? 0;
    if (n == 0) return;
    plays += n;
    seconds += n * track.seconds;
    rows.add((path, track.title, track.artist, n));
    if (track.artist.isNotEmpty) artists.update(track.artist, (v) => v + n, ifAbsent: () => n);
  });
  if (plays == 0) return null;
  rows.sort((a, b) => b.$4 != a.$4 ? b.$4.compareTo(a.$4) : a.$2.compareTo(b.$2));
  final topArtist = artists.isEmpty ? '' : (artists.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  return Recap(month, plays, (seconds / 60).round(), rows.take(5).toList(), topArtist);
}
