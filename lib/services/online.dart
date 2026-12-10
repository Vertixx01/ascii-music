/*
 * Online search and fetch, built into the player.
 *
 *   typed text      -> YouTube Music song search (title, artists, album, length, square cover)
 *   Spotify link    -> the public page's embedded data (no account or key), then the closest
 *                      YouTube Music song by title, length, artists and album
 *   fetch           -> yt-dlp for the audio, ffmpeg to write tags and cover, timed lyrics as .lrc
 *                      (computers); on phones, YouTube's Opus audio repackaged with its tags and
 *                      cover as an .opus file, in Dart (no programs to install)
 *
 * Computers need yt-dlp and ffmpeg: on the PATH, or the copies the app installs for itself (see tools.dart).
 */
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models.dart';
import 'files.dart' show fileSafe;
import 'paths.dart';
import 'tools.dart';
import 'webm_opus.dart';

const _desktopUa = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36';
const _mobileUa = 'Mozilla/5.0 (Linux; Android 14) Mobile';
const _androidMusic = {'clientName': 'ANDROID_MUSIC', 'clientVersion': '7.21.50', 'hl': 'en'};
const _androidMusicUa = 'com.google.android.apps.youtube.music/7.21.50 (Linux; U; Android 14) gzip';

/// Search filter: songs only.
const _songsFilter = 'EgWKAQIIAWoMEAMQBBAJEA4QChAF';
const _maxList = 200;

/// Reads a path through untyped JSON: string keys for maps, ints for lists. Null when anything is missing.
dynamic dig(dynamic value, List<Object> path) {
  var at = value;
  for (final key in path) {
    if (key is String && at is Map) {
      at = at[key];
    } else if (key is int && at is List) {
      final index = key < 0 ? at.length + key : key;
      at = index >= 0 && index < at.length ? at[index] : null;
    } else {
      return null;
    }
    if (at == null) return null;
  }
  return at;
}

List<dynamic> _list(dynamic value) => value is List ? value : const [];
String _str(dynamic value) => value == null ? '' : '$value';

Future<T> _guard<T>(Future<T> Function() work) async {
  try {
    return await work();
  } on TimeoutException {
    throw const FriendlyError('That took too long and was stopped. Check the connection and try again.', code: 'TIMEOUT');
  } on SocketException {
    throw const FriendlyError('Could not reach the service. Check the connection.');
  } on http.ClientException {
    throw const FriendlyError('Could not reach the service. Check the connection.');
  }
}

// ---------- YouTube Music ----------

Future<dynamic> _ytMusic(String endpoint, Map<String, Object> body, {bool android = false}) async {
  final now = DateTime.now().toUtc();
  final stamp = '${now.year}${'${now.month}'.padLeft(2, '0')}${'${now.day}'.padLeft(2, '0')}';
  final client = android ? _androidMusic : {'clientName': 'WEB_REMIX', 'clientVersion': '1.$stamp.01.00', 'hl': 'en'};
  final response = await http
      .post(
        Uri.parse('https://music.youtube.com/youtubei/v1/$endpoint?prettyPrint=false'),
        headers: {
          'User-Agent': android ? _androidMusicUa : _desktopUa,
          'Content-Type': 'application/json',
          'Origin': 'https://music.youtube.com',
          // Skips the consent interstitial some regions get instead of an answer.
          'Cookie': 'SOCS=CAI',
        },
        body: jsonEncode({
          'context': {'client': client},
          ...body,
        }),
      )
      .timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) throw FriendlyError('YouTube Music answered ${response.statusCode}.');
  return jsonDecode(utf8.decode(response.bodyBytes));
}

double _clockSeconds(String text) => text.split(':').fold<double>(0, (total, part) => total * 60 + (double.tryParse(part) ?? 0));

final _videoIdPattern = RegExp(r'^[\w-]{11}$');

/// One row of a song search: "title" and "artists • album • length".
OnlineTrack? _parseSong(dynamic row) {
  final item = dig(row, ['musicResponsiveListItemRenderer']);
  final videoId = dig(item, ['playlistItemData', 'videoId']);
  if (videoId is! String || !_videoIdPattern.hasMatch(videoId)) return null;
  List<dynamic> column(int n) => _list(dig(item, ['flexColumns', n, 'musicResponsiveListItemFlexColumnRenderer', 'text', 'runs']));
  String pageType(dynamic run) => _str(dig(run, [
        'navigationEndpoint',
        'browseEndpoint',
        'browseEndpointContextSupportedConfigs',
        'browseEndpointContextMusicConfig',
        'pageType',
      ]));

  // The details are groups separated by bullets; the first group is the artists.
  final groups = <List<dynamic>>[[]];
  for (final detail in column(1)) {
    if (_str(dig(detail, ['text'])).trim() == '•') {
      groups.add([]);
    } else {
      groups.last.add(detail);
    }
  }
  final linked = groups.first.where((detail) => pageType(detail).endsWith('ARTIST')).toList();
  final artists = (linked.isNotEmpty ? linked : groups.first.where((detail) => !RegExp(r'^\s*(,|&)\s*$').hasMatch(_str(dig(detail, ['text'])))))
      .map((detail) => _str(dig(detail, ['text'])))
      .toList();
  final details = groups.skip(1).expand((group) => group).toList();
  final album = details.where((detail) => pageType(detail).endsWith('ALBUM')).map((detail) => _str(dig(detail, ['text']))).firstOrNull ?? '';
  final length = details.map((detail) => _str(dig(detail, ['text']))).where((text) => RegExp(r'^(\d+:)?\d+:\d\d$').hasMatch(text)).firstOrNull ?? '';
  final thumb = _str(dig(item, ['thumbnail', 'musicThumbnailRenderer', 'thumbnail', 'thumbnails', -1, 'url']));

  return OnlineTrack(
    url: 'https://music.youtube.com/watch?v=$videoId',
    title: _str(dig(column(0), [0, 'text'])).isEmpty ? 'Untitled' : _str(dig(column(0), [0, 'text'])),
    artist: artists.join(', '),
    album: album,
    duration: length.isEmpty ? 0 : _clockSeconds(length),
    // Ask for a cover large enough to turn into art.
    cover: thumb.replaceFirst(RegExp(r'=w\d+-h\d+[^/]*$'), '=w544-h544-l90-rj'),
    videoId: videoId,
  );
}

Future<List<OnlineTrack>> _searchSongs(String query) async {
  final answer = await _ytMusic('search', {'query': query, 'params': _songsFilter});
  final sections = _list(dig(answer, ['contents', 'tabbedSearchResultsRenderer', 'tabs', 0, 'tabRenderer', 'content', 'sectionListRenderer', 'contents']));
  final rows = sections.expand((section) => _list(dig(section, ['musicShelfRenderer', 'contents'])));
  return rows.map(_parseSong).whereType<OnlineTrack>().toList();
}

String _lrcStamp(double milliseconds) {
  final minutes = (milliseconds / 60000).floor();
  final seconds = (milliseconds % 60000) / 1000;
  return '[${'$minutes'.padLeft(2, '0')}:${seconds.toStringAsFixed(2).padLeft(5, '0')}]';
}

/// Timed lyrics as LRC text, plain text when the service has no timing, or null. Saved for the player to read.
Future<String?> _lyricsFor(String videoId) async {
  final watch = await _ytMusic('next', {'videoId': videoId, 'enablePersistentPlaylistPanel': true, 'isAudioOnly': true});
  final tabs = _list(dig(watch, ['contents', 'singleColumnMusicWatchNextResultsRenderer', 'tabbedRenderer', 'watchNextTabbedResultsRenderer', 'tabs']));
  final browseId = tabs
      .map((tab) => dig(tab, ['tabRenderer', 'endpoint', 'browseEndpoint', 'browseId']))
      .whereType<String>()
      .where((id) => id.startsWith('MPLY'))
      .firstOrNull;
  if (browseId == null) return null;

  // The mobile client is the one that gets timing.
  final timed = await _ytMusic('browse', {'browseId': browseId}, android: true).catchError((_) => null);
  final lines = _list(dig(timed, [
    'contents',
    'elementRenderer',
    'newElement',
    'type',
    'componentType',
    'model',
    'timedLyricsModel',
    'lyricsData',
    'timedLyricsData',
  ]));
  if (lines.isNotEmpty) {
    final cues = [
      for (final line in lines)
        (at: double.tryParse(_str(dig(line, ['cueRange', 'startTimeMilliseconds']))) ?? double.nan, text: _str(dig(line, ['lyricLine']))),
    ];
    // Some tracks come back as "timed" lines that all start at zero: treat those as plain text.
    final usable = cues.every((cue) => cue.at.isFinite) && cues.map((cue) => cue.at).toSet().length > cues.length / 2;
    if (!usable) return cues.map((cue) => cue.text).join('\n');
    return cues.map((cue) => '${_lrcStamp(cue.at)}${cue.text}').join('\n');
  }

  final plain = await _ytMusic('browse', {'browseId': browseId}).catchError((_) => null);
  final text = dig(plain, ['contents', 'sectionListRenderer', 'contents', 0, 'musicDescriptionShelfRenderer', 'description', 'runs', 0, 'text']);
  return text is String && text.trim().isNotEmpty ? text : null;
}

// ---------- Spotify: the public page carries the data ----------

final _spotifyLink = RegExp(r'/(track|album|playlist)/([A-Za-z0-9]{10,40})');
final _spotifyTrackUri = RegExp(r'^spotify:track:([A-Za-z0-9]+)$');

Future<dynamic> _spotifyPage(String kind, String id) async {
  final response = await http.get(
    Uri.parse('https://open.spotify.com/$kind/$id'),
    headers: {'User-Agent': _mobileUa, 'Accept': '*/*', 'Referer': 'https://open.spotify.com'},
  ).timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) {
    throw FriendlyError(response.statusCode == 404 ? 'Spotify has nothing at that link.' : 'Spotify answered ${response.statusCode}.');
  }
  final state = RegExp(r'<script[^>]*id="initialState"[^>]*>([^<]+)<').firstMatch(utf8.decode(response.bodyBytes))?[1];
  if (state == null) throw const FriendlyError('Spotify did not include the track data in its page. It may be private.');
  final items = dig(jsonDecode(utf8.decode(base64.decode(base64.normalize(state.trim())))), ['entities', 'items']);
  return items is Map && items.isNotEmpty ? items.values.first : null;
}

String largestImage(dynamic sources) {
  if (sources is! List || sources.isEmpty) return '';
  final sorted = [...sources]..sort((a, b) => ((dig(b, ['width']) as num?) ?? 0).compareTo((dig(a, ['width']) as num?) ?? 0));
  return _str(dig(sorted.first, ['url']));
}

/// A track as it appears on a track page, in an album's list, or in a playlist's.
OnlineTrack? parseSpotifyTrack(dynamic track, [String albumName = '', String albumCover = '']) {
  final rawUri = _str(dig(track, ['uri']) ?? dig(track, ['_uri']));
  final rawId = _str(dig(track, ['id']));
  final id = _spotifyTrackUri.firstMatch(rawUri)?[1] ?? (RegExp(r'^[A-Za-z0-9]{10,40}$').hasMatch(rawId) ? rawId : null);
  final name = dig(track, ['name']);
  if (id == null || name == null || _str(name).isEmpty) return null;
  final rawArtists = dig(track, ['artists']);
  final people = [
    ..._list(dig(track, ['firstArtist', 'items'])),
    ..._list(dig(track, ['otherArtists', 'items'])),
    ..._list(dig(track, ['artists', 'items'])),
    if (rawArtists is List) ...rawArtists,
  ];
  final artists = <String>{
    for (final person in people) _str(dig(person, ['profile', 'name']) ?? dig(person, ['name'])),
  }..remove('');
  final milliseconds = (dig(track, ['duration', 'totalMilliseconds']) ?? dig(track, ['trackDuration', 'totalMilliseconds']));
  final albumOfTrack = dig(track, ['albumOfTrack', 'name']);
  final cover = largestImage(dig(track, ['albumOfTrack', 'coverArt', 'sources']));
  return OnlineTrack(
    url: 'https://open.spotify.com/track/$id',
    title: _str(name),
    artist: artists.join(', '),
    album: albumOfTrack == null ? albumName : _str(albumOfTrack),
    duration: milliseconds is num ? (milliseconds / 1000).roundToDouble() : 0,
    cover: cover.isNotEmpty ? cover : albumCover,
    videoId: '',
  );
}

/// The playlist's page carries only its first 30 tracks; the embeddable player's page lists them
/// all (by title, artists and length, without album or cover).
Future<List<OnlineTrack>> _spotifyEmbedTracks(String id) async {
  final response = await http.get(Uri.parse('https://open.spotify.com/embed/playlist/$id'), headers: {'User-Agent': _desktopUa}).timeout(const Duration(seconds: 20));
  final data = RegExp(r'<script id="__NEXT_DATA__"[^>]*>([^<]+)<').firstMatch(utf8.decode(response.bodyBytes))?[1];
  final rows = _list(dig(data == null ? null : jsonDecode(data), ['props', 'pageProps', 'state', 'data', 'entity', 'trackList']));
  final tracks = <OnlineTrack>[];
  for (final row in rows) {
    final trackId = _spotifyTrackUri.firstMatch(_str(dig(row, ['uri'])))?[1];
    final title = dig(row, ['title']);
    if (trackId == null || title == null) continue;
    final artist = _str(dig(row, ['subtitle'])).replaceAll(' ', ' ').split(RegExp(r',\s*')).where((part) => part.isNotEmpty).join(', ');
    final duration = dig(row, ['duration']);
    tracks.add(OnlineTrack(
      url: 'https://open.spotify.com/track/$trackId',
      title: _str(title),
      artist: artist,
      album: '',
      duration: duration is num ? (duration / 1000).roundToDouble() : 0,
      cover: '',
      videoId: '',
    ));
  }
  return tracks;
}

Future<OnlineList> _spotifyList(Uri link) async {
  final match = _spotifyLink.firstMatch(link.path);
  if (match == null) throw const FriendlyError('Paste a Spotify track, album or playlist link.');
  final kind = match[1]!;
  final id = match[2]!;
  final page = await _spotifyPage(kind, id);
  if (page == null) return const OnlineList('', []);
  final pageName = _str(dig(page, ['name']));
  final name = pageName.length > 60 ? pageName.substring(0, 60) : pageName;
  if (kind == 'track') return OnlineList(name, [parseSpotifyTrack(page)].whereType<OnlineTrack>().toList());
  final rows = kind == 'album'
      ? _list(dig(page, ['tracksV2', 'items'])).map((row) => dig(row, ['track']))
      : _list(dig(page, ['content', 'items'])).map((row) => dig(row, ['itemV2', 'data']));
  final cover = kind == 'album' ? largestImage(dig(page, ['coverArt', 'sources'])) : '';
  final tracks = rows.map((row) => parseSpotifyTrack(row, kind == 'album' ? pageName : '', cover)).whereType<OnlineTrack>().toList();
  final total = dig(page, ['content', 'totalCount']);
  if (kind == 'playlist' && total is num && total > tracks.length) {
    final known = tracks.map((track) => track.url).toSet();
    final more = await _spotifyEmbedTracks(id);
    for (final track in more) {
      if (!known.contains(track.url)) tracks.add(track);
    }
  }
  return OnlineList(name, tracks.take(_maxList).toList());
}

/// A Spotify album or playlist link as a named list of tracks, to be saved as a playlist.
Future<OnlineList> listOnline(String query) => _guard(() async {
      final text = query.trim();
      final link = _parseLink(text.length > 300 ? text.substring(0, 300) : text);
      if (link == null || link.host != 'open.spotify.com' || !RegExp(r'/(album|playlist)/').hasMatch(link.path)) {
        throw const FriendlyError('Paste a public Spotify playlist or album link.');
      }
      return _spotifyList(link);
    });

// ---------- matching a Spotify track to a YouTube Music song ----------

/// Seconds a candidate's length may differ before it is a different recording.
const _lengthTolerance = 15;

/// Words that mark a different version: both titles must agree on each.
const _versionWords = ['live', 'remix', 'instrumental', 'acoustic', 'karaoke', 'cover', 'sped up', 'slowed', 'reverb', 'demo', 'nightcore', '8d'];

/// Lower case, featured-artist credits and punctuation removed, so the same song titled two ways compares equal.
String _plain(String text) => text
    .toLowerCase()
    // "(feat. X)", "[with X]", "- feat. X" and a trailing "feat. X"; a bare "with" stays, it is usually part of the title.
    .replaceAll(RegExp(r'[(\[{-]\s*(feat|ft|featuring|with)\b\.?[^)\]}]*[)\]}]?'), ' ')
    .replaceAll(RegExp(r'\b(feat|ft|featuring)\b\..*$'), ' ')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// 1 for identical strings down to 0 for nothing in common (edit distance over length).
double _similarity(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  final x = a.runes.toList();
  final y = b.runes.toList();
  var previous = List<int>.generate(y.length + 1, (n) => n);
  for (var i = 1; i <= x.length; i++) {
    final row = List<int>.filled(y.length + 1, 0)..[0] = i;
    for (var j = 1; j <= y.length; j++) {
      row[j] = math.min(math.min(previous[j] + 1, row[j - 1] + 1), previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1));
    }
    previous = row;
  }
  return 1 - previous[y.length] / math.max(x.length, y.length);
}

/// How well `candidate` matches `wanted`; 0 or less means it is not the same recording.
double _score(OnlineTrack wanted, OnlineTrack candidate) {
  final gap = (wanted.duration - candidate.duration).abs();
  if (wanted.duration > 0 && candidate.duration > 0 && gap > _lengthTolerance) return -1;
  final wantedTitle = wanted.title.toLowerCase();
  final candidateTitle = candidate.title.toLowerCase();
  bool hasWord(String title, String word) => RegExp('\\b$word\\b').hasMatch(title);
  if (_versionWords.any((word) => hasWord(wantedTitle, word) != hasWord(candidateTitle, word))) return 0;

  final title = _similarity(_plain(wanted.title), _plain(candidate.title));
  final time = wanted.duration > 0 && candidate.duration > 0 ? 1 - gap / _lengthTolerance : 0.5;
  if (title < 0.5 && time < 0.75) return 0;

  // Each wanted artist takes its closest remaining counterpart; extra or missing names cost.
  final wantedArtists = wanted.artist.split(', ').map(_plain).where((name) => name.isNotEmpty).toList();
  final left = candidate.artist.split(', ').map(_plain).where((name) => name.isNotEmpty).toList();
  final pairs = math.max(wantedArtists.length, left.length);
  var artists = 0.0;
  for (final name in wantedArtists) {
    if (left.isEmpty) break;
    final scores = left.map((other) => _similarity(name, other)).toList();
    final best = scores.indexOf(scores.reduce(math.max));
    artists += scores[best];
    left.removeAt(best);
  }
  final album = candidate.album.isNotEmpty ? _similarity(_plain(wanted.album), _plain(candidate.album)) * 0.6 : 0.0;
  return title + time + (artists / (pairs == 0 ? 1 : pairs)) * 1.5 + album;
}

Future<OnlineTrack> _matchOnYouTube(OnlineTrack wanted) async {
  final lead = wanted.artist.split(', ').first;
  final found = <String>{};
  OnlineTrack? best;
  var bestScore = 0.0;
  for (final query in ['$lead ${wanted.title}', '${wanted.title} $lead ${wanted.album}']) {
    for (final song in await _searchSongs(query.trim())) {
      if (!found.add(song.videoId)) continue;
      final points = _score(wanted, song);
      if (points > bestScore) {
        best = song;
        bestScore = points;
      }
    }
    // A strong match on the first query needs no second opinion.
    if (bestScore >= 3) break;
  }
  if (best == null || bestScore < 1.8) throw FriendlyError('No confident match for "${wanted.title}" on YouTube Music.');
  return best;
}

// ---------- search ----------

const _youtubeHosts = ['www.youtube.com', 'music.youtube.com', 'youtube.com', 'm.youtube.com', 'youtu.be'];

Uri? _parseLink(String text) {
  final url = Uri.tryParse(text);
  if (url == null || url.scheme != 'https') return null;
  return url.host == 'open.spotify.com' || _youtubeHosts.contains(url.host) ? url : null;
}

String? _youtubeId(Uri url) {
  final id = url.host == 'youtu.be' ? (url.path.length > 1 ? url.path.substring(1) : '') : (url.queryParameters['v'] ?? '');
  return _videoIdPattern.hasMatch(id) ? id : null;
}

/// A pasted YouTube link: yt-dlp describes the video.
Future<List<OnlineTrack>> _youtubeVideo(String videoId) async {
  final url = 'https://www.youtube.com/watch?v=$videoId';
  final info = jsonDecode(await tool(ToolName.ytDlp, ['--dump-single-json', '--no-playlist', '--no-warnings', url], const Duration(seconds: 40)));
  String first(List<String> keys) {
    for (final key in keys) {
      final value = dig(info, [key]);
      if (value != null && _str(value).isNotEmpty) return _str(value);
    }
    return '';
  }

  final duration = dig(info, ['duration']);
  return [
    OnlineTrack(
      url: url,
      title: first(['track', 'title']).isEmpty ? 'Untitled' : first(['track', 'title']),
      artist: first(['artist', 'channel', 'uploader']).replaceFirst(RegExp(r' - Topic$'), ''),
      album: first(['album']),
      duration: duration is num ? duration.toDouble() : 0,
      // No square cover for a plain video: its thumbnail is embedded at fetch time instead.
      cover: '',
      videoId: videoId,
    ),
  ];
}

/// Typed text searches YouTube Music for songs; a Spotify track, album or playlist link lists
/// its tracks; a YouTube link gives that video.
Future<List<OnlineTrack>> searchOnline(String query) => _guard(() async {
      final text = query.trim();
      if (text.isEmpty || text.length > 300) throw const FriendlyError('Type a song and artist, or paste a Spotify or YouTube link.');
      final link = _parseLink(text);
      if (link == null) return (await _searchSongs(text)).take(20).toList();
      if (link.host == 'open.spotify.com') return (await _spotifyList(link)).tracks;
      final videoId = _youtubeId(link);
      if (videoId == null) throw const FriendlyError('That YouTube link is not a single track. Paste a watch link.');
      return _youtubeVideo(videoId);
    });

// ---------- fetch ----------

final _coverHosts = RegExp(r'(^|\.)(scdn\.co|spotifycdn\.com|googleusercontent\.com|ytimg\.com)$');

/// The folder a playlist's tracks go in, inside the download folder.
String playlistDir(String dir, String name) => p.join(dir, fileSafe(name, 'playlist', replacement: ''));

/// Serializes concurrent downloads aiming at the same local file path (e.g., duplicate tracks).
final _targetLocks = <String, Future<String>>{};

Future<String> _withTargetLock(String target, Future<String> Function() work) {
  final active = _targetLocks[target];
  if (active != null) return active;
  // A block body: `remove` returns this same future, and `whenComplete` would wait on it, forever.
  final run = work().whenComplete(() {
    _targetLocks.remove(target);
  });
  _targetLocks[target] = run;
  return run;
}

Future<String?> _saveCover(String url, String folder) async {
  if (url.isEmpty) return null;
  final parsed = Uri.tryParse(url);
  if (parsed == null || parsed.scheme != 'https' || !_coverHosts.hasMatch(parsed.host)) return null;
  try {
    final response = await http.get(parsed, headers: {'User-Agent': _desktopUa}).timeout(const Duration(seconds: 20));
    final bytes = response.bodyBytes;
    if (response.statusCode != 200 || bytes.isEmpty || bytes.length > 12 * 1024 * 1024) return null;
    final file = p.join(folder, 'cover.jpg');
    await File(file).writeAsBytes(bytes);
    return file;
  } catch (_) {
    return null;
  }
}

/// Fetches the track into the download folder (or a playlist's folder inside it) as a tagged MP3
/// with cover, plus `lyrics/<name>.lrc` when lyrics exist and are wanted. Resolves to the file.
Future<String> downloadOnline(OnlineTrack track, String root, {bool withLyrics = true, String folder = '', void Function(String)? progress}) => _guard(() async {
      final dir = folder.isNotEmpty ? playlistDir(root, folder) : root;
      await Directory(dir).create(recursive: true);
      final rawName = '${track.artist.isNotEmpty ? '${track.artist.split(', ').first} - ' : ''}${track.title}';
      final safe = fileSafe(rawName, '', maxLength: 150, replacement: '');
      final name = safe.isNotEmpty ? safe : (track.videoId.isNotEmpty ? track.videoId : 'track');
      // Computers save MP3 (yt-dlp and ffmpeg); phones save the Opus audio as it comes.
      final kind = isDesktop ? 'mp3' : 'opus';
      final target = p.join(dir, '$name.$kind');
      return _withTargetLock(target, () async {
        Directory? temp;
        try {
          // Already fetched on an earlier run: play that.
          if (await exists(target)) return target;
          // Fetched before outside this playlist: copy it in, with its lyrics, instead of fetching again.
          final earlier = p.join(root, '$name.$kind');
          if (dir != root && await exists(earlier)) {
            await File(earlier).copy(target);
            for (final ext in ['.lrc', '.ttml']) {
              final words = p.join(root, 'lyrics', '$name$ext');
              if (await exists(words)) {
                await Directory(p.join(dir, 'lyrics')).create(recursive: true);
                await File(words).copy(p.join(dir, 'lyrics', '$name$ext'));
              }
            }
            return target;
          }

        var videoId = track.videoId;
        var cover = track.cover;
        if (videoId.isEmpty) {
          final match = await _matchOnYouTube(track);
          videoId = match.videoId;
          if (cover.isEmpty) cover = match.cover;
        }

        temp = await Directory(await tempDir()).createTemp('ascii-music-');
        if (!isDesktop) {
          // Android keeps text files out of the Music folder: the lyrics travel inside the track.
          final lyrics = withLyrics ? await _lyricsFor(videoId).catchError((_) => null) : null;
          // Awaited here, so the temp folder is removed only once the fetch is done with it.
          return await _fetchOpus(videoId, track, cover, temp.path, target, progress, lyrics: lyrics);
        }
        await tool(
          ToolName.ytDlp,
          [
            '--no-playlist', '--no-warnings', '-f', 'bestaudio/best', '-x', '--audio-format', 'mp3', '--audio-quality', '0',
            // Without a cover of our own, keep the video's thumbnail.
            if (cover.isEmpty) ...['--embed-thumbnail', '--convert-thumbnails', 'jpg'],
            '-o', p.join(temp.path, 'audio.%(ext)s'),
            'https://music.youtube.com/watch?v=$videoId',
          ],
          const Duration(minutes: 10),
        );
        final audio = p.join(temp.path, 'audio.mp3');
        final tagged = p.join(temp.path, 'tagged.mp3');
        final picture = await _saveCover(cover, temp.path);
        final tags = ['-metadata', 'title=${track.title}', '-metadata', 'artist=${track.artist}', '-metadata', 'album=${track.album}'];
        final withCover = picture != null
            ? ['-i', picture, '-map', '0:a', '-map', '1:v', '-metadata:s:v', 'title=Album cover', '-metadata:s:v', 'comment=Cover (front)', '-disposition:v', 'attached_pic']
            : ['-map', '0'];
        try {
          await tool(ToolName.ffmpeg, ['-y', '-loglevel', 'error', '-i', audio, ...withCover, '-c', 'copy', '-id3v2_version', '3', ...tags, tagged], const Duration(minutes: 2));
        } on FriendlyError catch (error) {
          if (error.code == 'MISSING') rethrow;
          // An odd cover image should not cost the track: write the tags alone.
          await tool(ToolName.ffmpeg, ['-y', '-loglevel', 'error', '-i', audio, '-map', '0:a', '-c', 'copy', '-id3v2_version', '3', ...tags, tagged], const Duration(minutes: 2));
        }
        await File(tagged).copy(target);
        await _saveLyrics(withLyrics, videoId, dir, name);
          return target;
        } finally {
          await temp?.delete(recursive: true).catchError((_) => temp!);
        }
      });
    });

Future<void> _saveLyrics(bool wanted, String videoId, String dir, String name) async {
  final lyrics = wanted ? await _lyricsFor(videoId).catchError((_) => null) : null;
  if (lyrics == null) return;
  try {
    // Lyrics live in their own folder so the download folder stays a plain list of tracks.
    final lyricsDir = p.join(dir, 'lyrics');
    await Directory(lyricsDir).create(recursive: true);
    await File(p.join(lyricsDir, '$name.lrc')).writeAsString(lyrics);
  } catch (_) {
    // A phone may refuse a text file in its Music folder; the lyrics are found online again later.
  }
}

/// Phones: yt-dlp (inside the app) fetches YouTube's Opus audio as it is, since a phone has no
/// ffmpeg; it is then repackaged here as an Ogg Opus file with its tags and cover. Resolves to
/// the saved file: [target], or the same name as .m4a when YouTube offered no Opus.
Future<String> _fetchOpus(String videoId, OnlineTrack track, String cover, String temp, String target, void Function(String)? progress, {String? lyrics}) async {
  progress?.call('Downloading "${track.title}"…');
  // YouTube refuses some songs (HTTP 403, "page needs to be reloaded", no audio offered) to
  // one YouTube player and not another: the same download is tried as each in turn.
  // Opus is asked of the players that usually have it first, since only an Opus file can carry
  // the cover, tags and lyrics here; after that any player's AAC copy will do.
  const opus = 'bestaudio[acodec=opus]';
  const any = 'bestaudio[acodec=opus]/bestaudio[ext=m4a]/bestaudio';
  const attempts = [(null, opus), ('visionos', opus), (null, any), ('visionos', any), ('tv', any), ('web_safari', any), ('android_vr', any), ('ios', any)];
  FriendlyError? first;
  for (var i = 0; i < attempts.length; i++) {
    final (player, format) = attempts[i];
    try {
      await tool(ToolName.ytDlp, [
        '--no-playlist',
        '--no-warnings',
        // Smaller requests are refused less often than one for the whole file.
        '--http-chunk-size', '10M',
        if (player != null) ...['--extractor-args', 'youtube:player_client=$player'],
        '-f',
        format,
        '-o',
        p.join(temp, 'audio.%(ext)s'),
        'https://music.youtube.com/watch?v=$videoId',
      ], const Duration(minutes: 10));
      break;
    } on FriendlyError catch (error) {
      // A missing Opus copy is expected; any other failure's reason is the one worth showing.
      if (format != opus) first ??= error;
      if (i == attempts.length - 1) throw first ?? error;
      if (format != opus) progress?.call('YouTube refused that copy; trying another way…');
      // Drop what the refused attempt left half-written.
      await for (final entry in Directory(temp).list()) {
        if (entry is File) await entry.delete().catchError((_) => entry);
      }
    }
  }
  final audio = await Directory(temp).list().where((entry) => entry is File && p.basename(entry.path).startsWith('audio.')).cast<File>().toList().then((found) => found.firstOrNull);
  if (audio == null) throw const FriendlyError('yt-dlp finished without saving the audio.');
  if (p.extension(audio.path).toLowerCase() != '.webm') {
    // AAC in an .m4a: kept as it came (untagged); the player decodes it with the phone's own codecs.
    final m4a = p.setExtension(target, '.m4a');
    await audio.copy(m4a);
    return m4a;
  }
  progress?.call('Saving "${track.title}"…');
  final picture = await _saveCover(cover.isNotEmpty ? cover : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg', temp);
  final pictureBytes = picture == null ? null : await File(picture).readAsBytes();
  final webm = await audio.readAsBytes();
  final tags = {'title': track.title, 'artist': track.artist, 'album': track.album, 'lyrics': ?lyrics};
  try {
    // Repackaging a whole track takes a moment: off the thread that draws the screen.
    final ogg = await Isolate.run(() => webmToOggOpus(webm, tags: tags, cover: pictureBytes));
    // Built in the temp folder and copied in whole: Android refuses a ".part" file in Music.
    final built = p.join(temp, 'out.opus');
    await File(built).writeAsBytes(ogg, flush: true);
    await File(built).copy(target);
  } on FormatException catch (error) {
    throw FriendlyError('The audio YouTube sent could not be read (${error.message}).');
  }
  return target;
}
