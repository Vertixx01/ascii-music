import 'dart:typed_data';

class Cover {
  const Cover(this.mime, this.bytes);
  final String mime;
  final Uint8List bytes;
}

class TrackInfo {
  TrackInfo({required this.path, required this.title});

  final String path;
  String title;
  String artist = '';
  String album = '';

  /// Seconds; 0 when unknown.
  double duration = 0;
  Cover? cover;

  /// ReplayGain from the tags, in dB; null when untagged.
  double? trackGain;
  double? albumGain;

  /// Lyrics from a sidecar .lrc file or embedded tags: LRC when timed, otherwise plain text.
  String? lrc;

  /// Word-timed lyrics from a sidecar .ttml file. Preferred over [lrc] when present.
  String? ttml;
}

/// A track in the queue, or in a saved playlist.
class QueueItem {
  QueueItem({required this.path, required this.title, this.artist = '', this.duration = 0});

  final String path;
  String title;
  String artist;
  double duration;

  QueueItem copy() => QueueItem(path: path, title: title, artist: artist, duration: duration);

  Map<String, Object> toJson() => {'path': path, 'title': title, 'artist': artist, 'duration': duration};

  static QueueItem? fromJson(Object? raw) {
    if (raw is! Map || raw['path'] is! String) return null;
    final path = raw['path'] as String;
    return QueueItem(
      path: path,
      title: raw['title'] is String ? raw['title'] as String : path,
      artist: raw['artist'] is String ? raw['artist'] as String : '',
      duration: raw['duration'] is num ? (raw['duration'] as num).toDouble() : 0,
    );
  }
}

/// A track found online, before it has been fetched.
class OnlineTrack {
  const OnlineTrack({
    required this.url,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.cover,
    required this.videoId,
  });

  /// Where the track was found: a Spotify or YouTube link.
  final String url;
  final String title;

  /// Artists, joined with ", ".
  final String artist;
  final String album;
  final double duration;

  /// Square cover image to embed, or '' to keep the video's thumbnail.
  final String cover;

  /// The YouTube video to take the audio from; '' for a Spotify track that still has to be matched.
  final String videoId;
}

/// A Spotify album or playlist: its name and tracks.
class OnlineList {
  const OnlineList(this.name, this.tracks);
  final String name;
  final List<OnlineTrack> tracks;
}

/// Folders the user has chosen.
class Folders {
  const Folders({required this.music, required this.download});

  /// Loaded into the queue at startup; '' when none is set.
  final String music;

  /// Where fetched tracks are saved.
  final String download;
}

/// A track in the music folder, as the library lists it: tags only, no cover.
class LibraryTrack {
  LibraryTrack({
    required this.path,
    required this.title,
    this.artist = '',
    this.albumArtist = '',
    this.album = '',
    this.duration = 0,
    this.no = 0,
    this.mtime = 0,
  });

  final String path;
  String title;
  String artist;

  /// The album's artist when tagged, otherwise the track's.
  String albumArtist;
  String album;
  double duration;

  /// Track number on the album; 0 when untagged.
  int no;

  /// The file's modified time when its tags were read.
  int mtime;

  Map<String, Object> toJson() => {
        'title': title,
        'artist': artist,
        'albumArtist': albumArtist,
        'album': album,
        'duration': duration,
        'no': no,
        'mtime': mtime,
      };

  static LibraryTrack? fromJson(String path, Object? raw) {
    if (raw is! Map || raw['title'] is! String) return null;
    String text(String key) => raw[key] is String ? raw[key] as String : '';
    return LibraryTrack(
      path: path,
      title: raw['title'] as String,
      artist: text('artist'),
      albumArtist: text('albumArtist'),
      album: text('album'),
      duration: raw['duration'] is num ? (raw['duration'] as num).toDouble() : 0,
      no: raw['no'] is num ? (raw['no'] as num).toInt() : 0,
      mtime: raw['mtime'] is num ? (raw['mtime'] as num).toInt() : 0,
    );
  }
}

class ImportedPlaylist {
  const ImportedPlaylist(this.name, this.entries);
  final String name;
  final List<QueueItem> entries;
}

/// Whether the programs that online fetch and clip export rely on were found.
class Tools {
  const Tools({required this.ytDlp, required this.ffmpeg});
  final bool ytDlp;
  final bool ffmpeg;
}

enum UpdatePhase { idle, checking, none, available, error, unavailable }

/// Where an update check stands.
class UpdateState {
  const UpdateState({this.phase = UpdatePhase.idle, this.version = '', this.url = '', this.note = ''});

  final UpdatePhase phase;

  /// The newer version, once one is known.
  final String version;

  /// The release page to get it from.
  final String url;

  /// Why it failed or cannot work; '' otherwise.
  final String note;
}

/// An error whose message is fit to show as it is.
class FriendlyError implements Exception {
  const FriendlyError(this.message, {this.code = ''});
  final String message;

  /// 'MISSING' when a program was not found, 'TIMEOUT' when it took too long.
  final String code;

  @override
  String toString() => message;
}

String errorText(Object error) {
  if (error is FriendlyError) return error.message;
  final text = error.toString();
  return text.replaceFirst(RegExp(r'^(Exception|FileSystemException|HttpException|SocketException|FormatException): ?'), '');
}
