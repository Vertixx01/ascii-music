import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models.dart';
import 'loudness.dart' show parseGain;
import 'online.dart' show playlistDir;
import 'paths.dart';

const audioExtensions = ['mp3', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav'];
const _folderCovers = ['cover.jpg', 'cover.png', 'folder.jpg', 'front.jpg', 'cover.jpeg'];
const _maxFolderDepth = 5;
const appVersion = '1.0.0';

bool isAudio(String path) => audioExtensions.contains(p.extension(path).toLowerCase().replaceFirst('.', ''));

/// Compares names the way a person reads them: "track 2" before "track 10".
int naturalCompare(String a, String b) {
  final chunk = RegExp(r'(\d+)|(\D+)');
  final x = chunk.allMatches(a.toLowerCase()).toList();
  final y = chunk.allMatches(b.toLowerCase()).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final m = x[i][0]!;
    final n = y[i][0]!;
    final mi = int.tryParse(m);
    final ni = int.tryParse(n);
    final order = mi != null && ni != null ? mi.compareTo(ni) : m.compareTo(n);
    if (order != 0) return order;
  }
  return x.length.compareTo(y.length);
}

// ---------- folders the user chose: where music is played from, where fetched tracks go ----------

Future<File> _foldersFile() async => File(p.join(await appDataDir(), 'folders.json'));

Future<Folders> readFolders() async {
  var saved = <String, dynamic>{};
  try {
    final raw = jsonDecode(await (await _foldersFile()).readAsString());
    if (raw is Map<String, dynamic>) saved = raw;
  } catch (_) {
    // Nothing chosen yet.
  }
  String text(Object? value) => value is String ? value : '';
  final download = text(saved['download']);
  var music = text(saved['music']);
  if (music.isEmpty && isMobile) {
    // A phone has one obvious place for music: the shared Music folder (the app's own, on iOS).
    final standard = await musicDir();
    if (await Directory(standard).exists()) music = standard;
  }
  return Folders(music: music, download: download.isNotEmpty ? download : p.join(await musicDir(), 'ascii-music'));
}

Future<Folders> writeFolder(String which, String chosen) async {
  final folders = await readFolders();
  final next = which == 'music' ? Folders(music: chosen, download: folders.download) : Folders(music: folders.music, download: chosen);
  final file = await _foldersFile();
  await file.parent.create(recursive: true);
  await file.writeAsString(jsonEncode({'music': next.music, 'download': next.download}));
  return next;
}

/// Collects audio files under `dir`, subfolders included, in natural name order.
Future<void> _walk(String dir, int depth, List<String> out) async {
  final entries = await Directory(dir).list(followLinks: false).toList();
  entries.sort((a, b) => naturalCompare(p.basename(a.path), p.basename(b.path)));
  for (final entry in entries) {
    if (entry is Directory) {
      if (depth < _maxFolderDepth) {
        try {
          await _walk(entry.path, depth + 1, out);
        } catch (_) {
          // Unreadable folder: skip it.
        }
      }
    } else if (isAudio(entry.path)) {
      out.add(entry.path);
    }
  }
}

/// Keeps audio files, replaces folders with the audio files inside them.
Future<List<String>> expandPaths(Iterable<String> paths) async {
  final out = <String>[];
  for (final path in paths) {
    try {
      final type = await FileSystemEntity.type(path);
      if (type == FileSystemEntityType.directory) {
        await _walk(path, 1, out);
      } else if (type == FileSystemEntityType.file && isAudio(path)) {
        out.add(path);
      }
    } catch (_) {
      // Unreadable or missing path: skip it.
    }
  }
  return out;
}

// ---------- tags ----------

class _Tags {
  String? title;
  String artist = '';
  String albumArtist = '';
  String album = '';
  double duration = 0;
  int no = 0;
  String? lyrics;
  String? coverMime;
  Uint8List? cover;

  /// ReplayGain from the tags, in dB.
  double? trackGain;
  double? albumGain;

  void replayGain(Map<String, String> fields) {
    for (final MapEntry(:key, :value) in fields.entries) {
      final name = key.toUpperCase();
      if (name == 'REPLAYGAIN_TRACK_GAIN') trackGain = parseGain(value);
      if (name == 'REPLAYGAIN_ALBUM_GAIN') albumGain = parseGain(value);
    }
  }
}

/// Reads the tags of one file. Runs on a background isolate.
_Tags _readTags(String file, bool withCover) {
  final tags = _Tags();
  try {
    final all = readAllMetadata(File(file), getImage: withCover);
    if (all is Mp3Metadata) {
      // ID3 keeps the track's artist in TPE1 and the album's in TPE2.
      tags.title = all.songName;
      tags.artist = all.leadPerformer ?? all.originalArtist ?? all.bandOrOrchestra ?? '';
      tags.albumArtist = all.bandOrOrchestra ?? tags.artist;
      tags.album = all.album ?? '';
      tags.duration = (all.duration?.inMilliseconds ?? 0) / 1000;
      tags.no = all.trackNumber ?? 0;
      tags.lyrics = all.lyric;
      _pickCover(tags, all.pictures);
      tags.replayGain(all.customMetadata);
    } else {
      if (all is VorbisMetadata) tags.replayGain(all.unknowns);
      if (all is ApeMetadata) tags.replayGain(all.unknowns);
      final meta = readMetadata(File(file), getImage: withCover);
      tags.title = meta.title;
      tags.artist = meta.artist ?? (meta.performers.isNotEmpty ? meta.performers.first : '');
      tags.albumArtist = meta.albumArtist ?? tags.artist;
      tags.album = meta.album ?? '';
      tags.duration = (meta.duration?.inMilliseconds ?? 0) / 1000;
      tags.no = meta.trackNumber ?? 0;
      tags.lyrics = meta.lyrics;
      _pickCover(tags, meta.pictures);
    }
  } catch (_) {
    // Untagged or unparseable file: the filename is still a usable title.
  }
  return tags;
}

void _pickCover(_Tags tags, List<Picture> pictures) {
  if (pictures.isEmpty) return;
  final front = pictures.where((picture) => picture.pictureType == PictureType.coverFront).firstOrNull ?? pictures.first;
  if (front.bytes.isEmpty) return;
  tags.cover = front.bytes;
  tags.coverMime = front.mimetype;
}

/// Embedded lyrics as LRC text when they carry timing, otherwise as plain text.
String? _embeddedLrc(String? text) {
  if (text == null || text.trim().isEmpty) return null;
  return text;
}

Future<Cover?> _folderCover(String file) async {
  final dir = p.dirname(file);
  for (final name in _folderCovers) {
    try {
      final bytes = await File(p.join(dir, name)).readAsBytes();
      return Cover(name.endsWith('.png') ? 'image/png' : 'image/jpeg', bytes);
    } catch (_) {
      // Try the next name.
    }
  }
  return null;
}

Future<TrackInfo> readTrack(String file) async {
  final info = TrackInfo(path: file, title: stem(file));
  final tags = await Isolate.run(() => _readTags(file, true));
  if (tags.title != null && tags.title!.trim().isNotEmpty) info.title = tags.title!;
  info.artist = tags.artist;
  info.album = tags.album;
  info.duration = tags.duration;
  if (tags.cover != null) info.cover = Cover(tags.coverMime ?? 'image/jpeg', tags.cover!);
  info.lrc = _embeddedLrc(tags.lyrics);
  info.trackGain = tags.trackGain;
  info.albumGain = tags.albumGain;
  info.cover ??= await _folderCover(file);

  // Lyrics sit next to the track, or in a "lyrics" folder beside it (where fetched tracks keep theirs).
  final name = stem(file);
  Future<String?> beside(String extension) async {
    for (final folder in [p.dirname(file), p.join(p.dirname(file), 'lyrics')]) {
      try {
        return await File(p.join(folder, '$name$extension')).readAsString();
      } catch (_) {
        // Not in this folder.
      }
    }
    return null;
  }

  info.lrc = await beside('.lrc') ?? info.lrc;
  info.ttml = await beside('.ttml') ?? info.ttml;
  return info;
}

// ---------- lyrics from LRCLIB ----------

final _lyricsMisses = <String>{};

Future<String> _lyricsCacheDir() async => p.join(await appDataDir(), 'lyrics');

/// Lyrics from LRCLIB (synced when it has them, otherwise plain), cached in the app's
/// data folder so each track is looked up once. Sends title, artist, album and duration.
Future<String?> fetchLyrics({required String path, required String title, required String artist, String album = '', double duration = 0}) async {
  if (title.isEmpty || artist.isEmpty) return null;
  final dir = await _lyricsCacheDir();
  final cached = File(p.join(dir, '${sha1.convert(utf8.encode(path))}.lrc'));
  try {
    return await cached.readAsString();
  } catch (_) {
    // Not cached yet.
  }
  if (_lyricsMisses.contains(path)) return null;

  final params = {
    'track_name': title,
    'artist_name': artist,
    if (album.isNotEmpty) 'album_name': album,
    if (duration > 0) 'duration': '${duration.round()}',
  };
  try {
    final response = await http
        .get(Uri.https('lrclib.net', '/api/get', params), headers: {'User-Agent': 'ascii-music/$appVersion'})
        .timeout(const Duration(seconds: 8));
    final body = response.statusCode == 200 ? jsonDecode(utf8.decode(response.bodyBytes)) : null;
    final found = [body is Map ? body['syncedLyrics'] : null, body is Map ? body['plainLyrics'] : null]
        .whereType<String>()
        .where((text) => text.isNotEmpty)
        .firstOrNull;
    if (found != null) {
      await Directory(dir).create(recursive: true);
      await cached.writeAsString(found);
      return found;
    }
    if (response.statusCode == 404 || response.statusCode == 200) _lyricsMisses.add(path);
  } catch (_) {
    // Offline or timed out: try again next time the track plays.
  }
  return null;
}

Future<void> clearLyricsCache() async {
  _lyricsMisses.clear();
  final dir = Directory(await _lyricsCacheDir());
  if (await dir.exists()) await dir.delete(recursive: true);
}

// ---------- library: the tags of everything in the music folder ----------

Future<File> _libraryFile() async => File(p.join(await appDataDir(), 'library.json'));

List<Map<String, Object>> _readLibraryTags(List<String> files) => [
      for (final file in files)
        () {
          final tags = _readTags(file, false);
          return <String, Object>{
            'title': tags.title?.trim().isNotEmpty == true ? tags.title! : stem(file),
            'artist': tags.artist,
            'albumArtist': tags.albumArtist.isNotEmpty ? tags.albumArtist : tags.artist,
            'album': tags.album,
            'duration': tags.duration,
            'no': tags.no,
          };
        }(),
    ];

/// Tags of every track in the music folder. Cached on disk, so only new or changed files are read.
Future<List<LibraryTrack>> scanLibrary() async {
  final music = (await readFolders()).music;
  if (music.isEmpty) return [];
  final files = <String>[];
  try {
    await _walk(music, 1, files);
  } catch (_) {
    // Missing folder: an empty library.
  }

  var cache = <String, dynamic>{};
  final cacheFile = await _libraryFile();
  try {
    final raw = jsonDecode(await cacheFile.readAsString());
    if (raw is Map<String, dynamic>) cache = raw;
  } catch (_) {
    // First scan.
  }

  final tracks = List<LibraryTrack?>.filled(files.length, null);
  final unread = <int>[];
  var changed = cache.length != files.length;
  for (var n = 0; n < files.length; n++) {
    final file = files[n];
    int mtime;
    try {
      mtime = (await File(file).lastModified()).millisecondsSinceEpoch;
    } catch (_) {
      mtime = 0;
    }
    final known = LibraryTrack.fromJson(file, cache[file]);
    if (known != null && known.mtime == mtime) {
      tracks[n] = known;
    } else {
      tracks[n] = LibraryTrack(path: file, title: stem(file), mtime: mtime);
      unread.add(n);
    }
  }

  if (unread.isNotEmpty) {
    changed = true;
    // A few batches at a time keeps a first scan of a large folder from stalling the disk.
    const batch = 64;
    for (var start = 0; start < unread.length; start += batch) {
      final slice = unread.sublist(start, (start + batch).clamp(0, unread.length));
      final paths = [for (final n in slice) files[n]];
      final read = await Isolate.run(() => _readLibraryTags(paths));
      for (var k = 0; k < slice.length; k++) {
        final track = tracks[slice[k]]!;
        final tags = read[k];
        track
          ..title = tags['title'] as String
          ..artist = tags['artist'] as String
          ..albumArtist = tags['albumArtist'] as String
          ..album = tags['album'] as String
          ..duration = tags['duration'] as double
          ..no = tags['no'] as int;
      }
    }
  }

  final list = tracks.whereType<LibraryTrack>().toList();
  if (changed) {
    try {
      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsString(jsonEncode({for (final track in list) track.path: track.toJson()}));
    } catch (_) {
      // The cache is only a speed-up.
    }
  }
  return list;
}

// ---------- playlists as .m3u ----------

final _reserved = RegExp(r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])$', caseSensitive: false);

String fileSafe(String text, String fallback, {int maxLength = 80, String replacement = '_'}) {
  final collapsed = text.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), replacement).replaceAll(RegExp(r'\s+'), ' ');
  final safe = collapsed.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  final cut = safe.length > maxLength ? safe.substring(0, maxLength).trimRight() : safe;
  if (cut.isEmpty) return fallback;
  // Windows keeps these names for devices; a file cannot have them, whatever the extension.
  return _reserved.hasMatch(cut) ? '${cut}_' : cut;
}

/// Reads the audio files an .m3u lists that still exist.
Future<ImportedPlaylist> readM3u(String file) async {
  final text = (await File(file).readAsString()).replaceFirst('﻿', '');
  final entries = <QueueItem>[];
  ({double duration, String artist, String title})? info;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    final extinf = RegExp(r'^#EXTINF:(-?\d+(?:\.\d+)?)[^,]*,(.*)$').firstMatch(line);
    if (extinf != null) {
      final parts = extinf[2]!.split(' - ');
      final described = parts.length > 1;
      info = (
        duration: (double.tryParse(extinf[1]!) ?? 0).clamp(0, double.infinity).toDouble(),
        artist: described ? parts.first : '',
        title: described ? parts.skip(1).join(' - ') : extinf[2]!,
      );
      continue;
    }
    if (line.isEmpty || line.startsWith('#')) continue;
    final described = info;
    info = null;
    // Streams and other links are not something this player opens.
    if (RegExp(r'^[a-z][a-z0-9+.-]+://', caseSensitive: false).hasMatch(line)) continue;
    // Paths in a playlist are relative to the playlist itself.
    final target = p.normalize(p.isAbsolute(line) ? line : p.join(p.dirname(file), line));
    if (!isAudio(target) || !await File(target).exists()) continue;
    entries.add(QueueItem(
      path: target,
      title: described != null && described.title.isNotEmpty ? described.title : stem(target),
      artist: described?.artist ?? '',
      duration: described?.duration ?? 0,
    ));
  }
  return ImportedPlaylist(stem(file), entries);
}

/// The playlist as .m3u text. Files inside `base` are listed relative to it, so the folder can be moved.
String m3uText(List<QueueItem> input, [String base = '']) {
  final lines = ['#EXTM3U'];
  for (final entry in input) {
    if (!isAudio(entry.path)) continue;
    final label = [entry.artist, entry.title].where((part) => part.isNotEmpty).join(' - ').replaceAll(RegExp(r'[\r\n]+'), ' ');
    final inside = base.isNotEmpty && p.dirname(entry.path) == base;
    lines
      ..add('#EXTINF:${entry.duration.round()},$label')
      ..add(inside ? p.basename(entry.path) : entry.path);
  }
  return '${lines.join('\n')}\n';
}

/// Writes `<name>.m3u` into the playlist's folder inside the download folder. Resolves to that folder.
Future<String> savePlaylistFile(String name, List<QueueItem> entries) async {
  final dir = playlistDir((await readFolders()).download, name);
  await Directory(dir).create(recursive: true);
  await File(p.join(dir, '${p.basename(dir)}.m3u')).writeAsString(m3uText(entries, dir));
  return dir;
}
