import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// One listen, as both services take it.
class Listen {
  const Listen({required this.artist, required this.title, this.album = '', this.duration = 0, required this.at});
  final String artist;
  final String title;
  final String album;

  /// Seconds; 0 when unknown.
  final double duration;

  /// When the track started, in seconds since the epoch.
  final int at;

  Map<String, Object> toJson() => {'artist': artist, 'title': title, 'album': album, 'duration': duration, 'at': at};

  static Listen? fromJson(Object? raw) {
    if (raw is! Map || raw['artist'] is! String || raw['title'] is! String || raw['at'] is! num) return null;
    return Listen(
      artist: raw['artist'] as String,
      title: raw['title'] as String,
      album: raw['album'] is String ? raw['album'] as String : '',
      duration: raw['duration'] is num ? (raw['duration'] as num).toDouble() : 0,
      at: (raw['at'] as num).toInt(),
    );
  }
}

// ---------- ListenBrainz ----------

const _listenBrainz = 'https://api.listenbrainz.org/1';

Map<String, Object> listenBrainzBody(String type, List<Listen> listens) => {
      'listen_type': type,
      'payload': [
        for (final listen in listens)
          {
            if (type != 'playing_now') 'listened_at': listen.at,
            'track_metadata': {
              'artist_name': listen.artist,
              'track_name': listen.title,
              if (listen.album.isNotEmpty) 'release_name': listen.album,
              'additional_info': {
                'media_player': 'ascii-music',
                'submission_client': 'ascii-music',
                if (listen.duration > 0) 'duration_ms': (listen.duration * 1000).round(),
              },
            },
          },
      ],
    };

Future<void> _listenBrainzSubmit(String token, String type, List<Listen> listens) async {
  final response = await http
      .post(Uri.parse('$_listenBrainz/submit-listens'),
          headers: {'Authorization': 'Token $token', 'Content-Type': 'application/json'}, body: jsonEncode(listenBrainzBody(type, listens)))
      .timeout(const Duration(seconds: 15));
  if (response.statusCode == 401) throw const ScrobbleRefused('ListenBrainz did not accept the token.');
  if (response.statusCode != 200) throw HttpException('ListenBrainz answered ${response.statusCode}');
}

/// Checks a ListenBrainz token; the user name it belongs to, or null.
Future<String?> listenBrainzUser(String token) async {
  final response = await http.get(Uri.parse('$_listenBrainz/validate-token'), headers: {'Authorization': 'Token $token'}).timeout(const Duration(seconds: 15));
  if (response.statusCode != 200) return null;
  final body = jsonDecode(response.body);
  return body is Map && body['valid'] == true ? body['user_name'] as String? : null;
}

// ---------- Last.fm ----------

const _lastFm = 'https://ws.audioscrobbler.com/2.0/';

/// Last.fm's signature: every parameter but `format`, sorted by name, name and value run
/// together, the shared secret on the end, then MD5.
String lastFmSignature(Map<String, String> params, String secret) {
  final keys = params.keys.where((key) => key != 'format' && key != 'callback').toList()..sort();
  final text = StringBuffer();
  for (final key in keys) {
    text
      ..write(key)
      ..write(params[key]);
  }
  text.write(secret);
  return md5.convert(utf8.encode(text.toString())).toString();
}

class LastFm {
  const LastFm(this.key, this.secret);
  final String key;
  final String secret;

  Future<Map> _call(Map<String, String> params, {bool post = true}) async {
    final all = {...params, 'api_key': key};
    all['api_sig'] = lastFmSignature(all, secret);
    all['format'] = 'json';
    final response = await (post ? http.post(Uri.parse(_lastFm), body: all) : http.get(Uri.parse(_lastFm).replace(queryParameters: all))).timeout(const Duration(seconds: 15));
    final body = jsonDecode(response.body);
    if (body is! Map) throw const FormatException('Last.fm sent something unexpected.');
    if (body['error'] != null) {
      final code = body['error'];
      // 4, 9, 10, 13, 14, 26: the key, session or token is wrong, or not yet allowed.
      if ([4, 9, 10, 13, 14, 26].contains(code)) throw ScrobbleRefused('Last.fm: ${body['message']}');
      throw HttpException('Last.fm: ${body['message']}');
    }
    return body;
  }

  /// First step of signing in: a token for the page where the listener allows the app.
  Future<(String token, Uri page)> startSignIn() async {
    final body = await _call({'method': 'auth.getToken'}, post: false);
    final token = body['token'] as String;
    return (token, Uri.parse('https://www.last.fm/api/auth/').replace(queryParameters: {'api_key': key, 'token': token}));
  }

  /// Second step, after the listener allowed it: a session key that doesn't expire, and the name.
  Future<(String session, String user)> finishSignIn(String token) async {
    final body = await _call({'method': 'auth.getSession', 'token': token}, post: false);
    final session = body['session'] as Map;
    return (session['key'] as String, session['name'] as String);
  }

  Map<String, String> _track(Listen listen) => {
        'artist': listen.artist,
        'track': listen.title,
        if (listen.album.isNotEmpty) 'album': listen.album,
        if (listen.duration > 0) 'duration': '${listen.duration.round()}',
      };

  Future<void> nowPlaying(String session, Listen listen) => _call({'method': 'track.updateNowPlaying', 'sk': session, ..._track(listen)});

  /// Up to 50 listens in one call, as Last.fm takes them: artist[0], track[0], timestamp[0]…
  Future<void> scrobble(String session, List<Listen> listens) {
    final params = {'method': 'track.scrobble', 'sk': session};
    for (var n = 0; n < listens.length; n++) {
      _track(listens[n]).forEach((name, value) => params['$name[$n]'] = value);
      params['timestamp[$n]'] = '${listens[n].at}';
    }
    return _call(params);
  }
}

/// The service said no for good (a wrong key or token): don't keep retrying.
class ScrobbleRefused implements Exception {
  const ScrobbleRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

// ---------- sending, with a queue for when the network is away ----------

/// Where listens go, and the queue of those not sent yet (kept in scrobbles.json).
class Scrobbler {
  Scrobbler(this.file);
  final File file;

  String listenBrainzToken = '';
  LastFm? lastFm;
  String lastFmSession = '';

  /// Why the last send failed for good, shown in the connections panel.
  String problem = '';

  final List<Listen> _queueLb = [];
  final List<Listen> _queueFm = [];
  bool _loaded = false;
  bool _flushing = false;

  bool get listenBrainz => listenBrainzToken.isNotEmpty;
  bool get lastFmReady => lastFm != null && lastFmSession.isNotEmpty;
  bool get enabled => listenBrainz || lastFmReady;
  int get waiting => _queueLb.length + _queueFm.length;

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is Map) {
        for (final (name, queue) in [('listenbrainz', _queueLb), ('lastfm', _queueFm)]) {
          final list = raw[name];
          if (list is List) queue.addAll(list.map(Listen.fromJson).whereType<Listen>());
        }
      }
    } catch (_) {
      // Nothing waiting.
    }
  }

  Future<void> _save() async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({
        'listenbrainz': [for (final l in _queueLb) l.toJson()],
        'lastfm': [for (final l in _queueFm) l.toJson()],
      }));
    } catch (_) {}
  }

  /// "Now playing" on each service. Best effort: nothing is queued if it fails.
  Future<void> nowPlaying(Listen listen) async {
    if (listenBrainz) unawaited(_listenBrainzSubmit(listenBrainzToken, 'playing_now', [listen]).catchError((_) {}));
    if (lastFmReady) unawaited(lastFm!.nowPlaying(lastFmSession, listen).catchError((_) {}));
  }

  /// Records a finished listen, then sends everything waiting.
  Future<void> scrobble(Listen listen) async {
    await _load();
    if (listenBrainz) _queueLb.add(listen);
    if (lastFmReady) _queueFm.add(listen);
    // A long time offline: keep the most recent listens rather than growing without end.
    for (final queue in [_queueLb, _queueFm]) {
      if (queue.length > 2000) queue.removeRange(0, queue.length - 2000);
    }
    await _save();
    await flush();
  }

  /// Sends what is waiting, oldest first; what fails stays for next time.
  Future<void> flush() async {
    await _load();
    if (_flushing) return;
    _flushing = true;
    try {
      if (listenBrainz) {
        while (_queueLb.isNotEmpty) {
          final batch = _queueLb.take(100).toList();
          await _listenBrainzSubmit(listenBrainzToken, batch.length == 1 ? 'single' : 'import', batch);
          _queueLb.removeRange(0, batch.length);
          await _save();
        }
      }
      if (lastFmReady) {
        while (_queueFm.isNotEmpty) {
          final batch = _queueFm.take(50).toList();
          await lastFm!.scrobble(lastFmSession, batch);
          _queueFm.removeRange(0, batch.length);
          await _save();
        }
      }
      problem = '';
    } on ScrobbleRefused catch (error) {
      problem = error.message;
    } catch (_) {
      // Offline or the service is down: try again with the next listen.
    } finally {
      _flushing = false;
    }
  }
}
