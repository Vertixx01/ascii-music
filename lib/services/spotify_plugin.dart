import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/plugin_pack.dart';
import 'online.dart' show dig, largestImage, listOnline, parseSpotifyTrack;
import 'paths.dart';

const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36';
const _pathfinderUrl = 'https://api-partner.spotify.com/pathfinder/v2/query';
const _apiBase = 'https://api.spotify.com/v1';

/// A playlist, Liked Songs collection, or saved album in the user's Spotify library.
class SpotifyPlaylistSummary {
  const SpotifyPlaylistSummary({
    required this.id,
    required this.uri,
    required this.kind,
    required this.name,
    this.owner = '',
    this.trackCount = 0,
    this.coverUrl = '',
    this.webUrl = '',
  });

  final String id;
  final String uri;

  /// `'playlist'`, `'liked'`, or `'album'`.
  final String kind;
  final String name;
  final String owner;
  final int trackCount;
  final String coverUrl;
  final String webUrl;

  Map<String, Object> toJson() => {
        'id': id,
        'uri': uri,
        'kind': kind,
        'name': name,
        'owner': owner,
        'trackCount': trackCount,
        'coverUrl': coverUrl,
        'webUrl': webUrl,
      };

  static SpotifyPlaylistSummary? fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! String || raw['name'] is! String) return null;
    final kind = raw['kind'] is String ? raw['kind'] as String : 'playlist';
    final id = raw['id'] as String;
    final uri = raw['uri'] is String ? raw['uri'] as String : (kind == 'liked' ? 'spotify:collection:tracks' : 'spotify:$kind:$id');
    final webUrl = raw['webUrl'] is String && (raw['webUrl'] as String).isNotEmpty
        ? raw['webUrl'] as String
        : (kind == 'liked' ? 'https://open.spotify.com/collection/tracks' : 'https://open.spotify.com/$kind/$id');
    return SpotifyPlaylistSummary(
      id: id,
      uri: uri,
      kind: kind,
      name: raw['name'] as String,
      owner: raw['owner'] is String ? raw['owner'] as String : '',
      trackCount: raw['trackCount'] is num ? (raw['trackCount'] as num).toInt() : 0,
      coverUrl: raw['coverUrl'] is String ? raw['coverUrl'] as String : '',
      webUrl: webUrl,
    );
  }
}

/// Captured Spotify web-player session state. Persisted locally inside the plugin's folder.
class SpotifySession {
  SpotifySession({
    this.accessToken = '',
    this.clientToken = '',
    this.expiresAtMs = 0,
    this.displayName = '',
    Map<String, String>? hashes,
    List<SpotifyPlaylistSummary>? playlists,
    Map<String, List<OnlineTrack>>? cachedTracks,
  })  : hashes = hashes ?? {},
        playlists = playlists ?? [],
        cachedTracks = cachedTracks ?? {};

  String accessToken;
  String clientToken;
  int expiresAtMs;
  String displayName;
  final Map<String, String> hashes;
  List<SpotifyPlaylistSummary> playlists;

  /// Tracks already captured live inside the WebView (keyed by URI, e.g. `spotify:playlist:...`).
  final Map<String, List<OnlineTrack>> cachedTracks;

  bool get isSignedIn => accessToken.isNotEmpty;

  bool get isExpired => expiresAtMs > 0 && DateTime.now().millisecondsSinceEpoch >= expiresAtMs - 30000;

  Map<String, Object> toJson() => {
        'accessToken': accessToken,
        'clientToken': clientToken,
        'expiresAtMs': expiresAtMs,
        'displayName': displayName,
        'hashes': hashes,
        'playlists': [for (final p in playlists) p.toJson()],
      };

  static SpotifySession fromJson(Object? raw) {
    if (raw is! Map) return SpotifySession();
    final hashes = <String, String>{};
    if (raw['hashes'] is Map) {
      (raw['hashes'] as Map).forEach((k, v) {
        if (k is String && k.isNotEmpty && k != 'null' && v is String && v.isNotEmpty) hashes[k] = v;
      });
    }
    final playlists = raw['playlists'] is List
        ? (raw['playlists'] as List).map(SpotifyPlaylistSummary.fromJson).whereType<SpotifyPlaylistSummary>().toList()
        : <SpotifyPlaylistSummary>[];
    return SpotifySession(
      accessToken: raw['accessToken'] is String ? raw['accessToken'] as String : '',
      clientToken: raw['clientToken'] is String ? raw['clientToken'] as String : '',
      expiresAtMs: raw['expiresAtMs'] is num ? (raw['expiresAtMs'] as num).toInt() : 0,
      displayName: raw['displayName'] is String ? raw['displayName'] as String : '',
      hashes: hashes,
      playlists: playlists,
    );
  }
}

/// Persists [SpotifySession] inside the plugin's own directory.
class SpotifySessionStore {
  SpotifySessionStore(this.file);
  final File file;

  Future<SpotifySession> load() async {
    try {
      if (!await file.exists()) return SpotifySession();
      return SpotifySession.fromJson(jsonDecode(await file.readAsString()));
    } catch (_) {
      return SpotifySession();
    }
  }

  Future<void> save(SpotifySession session) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.part');
    await temp.writeAsString(jsonEncode(session.toJson()));
    await temp.rename(file.path);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', file.path]).catchError((_) => ProcessResult(0, 0, '', ''));
    }
  }

  Future<void> clear() async {
    if (await file.exists()) await file.delete().catchError((_) => file);
  }
}

// ---------- JSON parsers for Spotify Web API and Pathfinder GraphQL ----------

List<SpotifyPlaylistSummary> parseSpotifyLibraryJson(Map<String, dynamic> root) {
  final out = <SpotifyPlaylistSummary>[];
  final seen = <String>{};

  void add(SpotifyPlaylistSummary entry) {
    if (seen.add(entry.uri)) out.add(entry);
  }

  // 1. Pathfinder libraryV3 response: data.me.libraryV3.items
  final v3 = dig(root, ['data', 'me', 'libraryV3', 'items']);
  if (v3 is List) {
    for (final row in v3) {
      final item = dig(row, ['item']) ?? row;
      final data = dig(item, ['data']) ?? item;
      if (data is! Map) continue;
      final typename = '${data['__typename'] ?? ''}';
      final uri = '${data['uri'] ?? dig(item, ['_uri']) ?? ''}';
      if (typename == 'PseudoPlaylist' || uri.endsWith(':collection') || uri == 'spotify:collection:tracks') {
        final count = dig(data, ['count']) ?? dig(data, ['content', 'totalCount']) ?? 0;
        add(SpotifyPlaylistSummary(
          id: 'liked',
          uri: 'spotify:collection:tracks',
          kind: 'liked',
          name: '${data['name'] ?? 'Liked Songs'}',
          owner: 'You',
          trackCount: count is num ? count.toInt() : 0,
          webUrl: 'https://open.spotify.com/collection/tracks',
        ));
        continue;
      }
      final playlistMatch = RegExp(r'^spotify:playlist:([A-Za-z0-9]+)$').firstMatch(uri);
      if (playlistMatch != null || typename == 'Playlist') {
        final id = playlistMatch?[1] ?? '';
        final name = '${data['name'] ?? ''}';
        if (id.isEmpty || name.isEmpty) continue;
        final owner = '${dig(data, ['ownerV2', 'data', 'name']) ?? dig(data, ['owner', 'display_name']) ?? ''}';
        final count = dig(data, ['content', 'totalCount']) ?? dig(data, ['tracks', 'total']) ?? 0;
        final cover = largestImage(dig(data, ['images', 'items', 0, 'sources']) ?? dig(data, ['images']));
        add(SpotifyPlaylistSummary(
          id: id,
          uri: 'spotify:playlist:$id',
          kind: 'playlist',
          name: name,
          owner: owner,
          trackCount: count is num ? count.toInt() : 0,
          coverUrl: cover,
          webUrl: 'https://open.spotify.com/playlist/$id',
        ));
        continue;
      }
      final albumMatch = RegExp(r'^spotify:album:([A-Za-z0-9]+)$').firstMatch(uri);
      if (albumMatch != null || typename == 'Album') {
        final id = albumMatch?[1] ?? '';
        final name = '${data['name'] ?? ''}';
        if (id.isEmpty || name.isEmpty) continue;
        final artists = [
          for (final a in (dig(data, ['artists', 'items']) is List ? dig(data, ['artists', 'items']) as List : const []))
            '${dig(a, ['profile', 'name']) ?? dig(a, ['name']) ?? ''}',
        ].where((s) => s.isNotEmpty).join(', ');
        final cover = largestImage(dig(data, ['coverArt', 'sources']));
        add(SpotifyPlaylistSummary(
          id: id,
          uri: 'spotify:album:$id',
          kind: 'album',
          name: name,
          owner: artists,
          coverUrl: cover,
          webUrl: 'https://open.spotify.com/album/$id',
        ));
      }
    }
  }

  // 2. Official Web API /v1/me/playlists response
  final restItems = root['items'];
  if (restItems is List) {
    for (final row in restItems) {
      if (row is! Map) continue;
      if (row['album'] is Map) {
        final album = row['album'] as Map;
        final id = '${album['id'] ?? ''}';
        final name = '${album['name'] ?? ''}';
        if (id.isEmpty || name.isEmpty) continue;
        final artists = [
          for (final a in (album['artists'] is List ? album['artists'] as List : const [])) '${(a is Map ? a['name'] : '') ?? ''}',
        ].where((s) => s.isNotEmpty).join(', ');
        add(SpotifyPlaylistSummary(
          id: id,
          uri: 'spotify:album:$id',
          kind: 'album',
          name: name,
          owner: artists,
          trackCount: album['total_tracks'] is num ? (album['total_tracks'] as num).toInt() : 0,
          coverUrl: largestImage(album['images']),
          webUrl: 'https://open.spotify.com/album/$id',
        ));
        continue;
      }
      final id = '${row['id'] ?? ''}';
      final name = '${row['name'] ?? ''}';
      if (id.isEmpty || name.isEmpty) continue;
      final total = dig(row, ['tracks', 'total']) ?? dig(row, ['items', 'total']) ?? 0;
      add(SpotifyPlaylistSummary(
        id: id,
        uri: 'spotify:playlist:$id',
        kind: 'playlist',
        name: name,
        owner: '${dig(row, ['owner', 'display_name']) ?? ''}',
        trackCount: total is num ? total.toInt() : 0,
        coverUrl: largestImage(row['images']),
        webUrl: 'https://open.spotify.com/playlist/$id',
      ));
    }
  }

  return out;
}

OnlineTrack? _parseRestTrack(dynamic raw, {String fallbackAlbum = '', String fallbackCover = ''}) {
  if (raw is! Map) return null;
  final id = '${raw['id'] ?? ''}';
  final name = '${raw['name'] ?? ''}';
  if (id.isEmpty || name.isEmpty) return null;
  final artists = [
    for (final a in (raw['artists'] is List ? raw['artists'] as List : const [])) '${(a is Map ? a['name'] : '') ?? ''}',
  ].where((s) => s.isNotEmpty).join(', ');
  final album = '${dig(raw, ['album', 'name']) ?? fallbackAlbum}';
  final cover = largestImage(dig(raw, ['album', 'images']));
  final ms = raw['duration_ms'];
  return OnlineTrack(
    url: 'https://open.spotify.com/track/$id',
    title: name,
    artist: artists,
    album: album,
    duration: ms is num ? (ms / 1000).roundToDouble() : 0,
    cover: cover.isNotEmpty ? cover : fallbackCover,
    videoId: '',
  );
}

OnlineTrack? _parseRowTrack(dynamic wrapper, String fallbackAlbum, String fallbackCover) {
  if (wrapper is! Map) return null;
  final inner = wrapper['data'] is Map ? wrapper['data'] as Map : wrapper;
  final direct = parseSpotifyTrack(inner, fallbackAlbum, fallbackCover);
  if (direct != null) return direct;
  final outerUri = wrapper['_uri'] ?? wrapper['uri'] ?? inner['_uri'] ?? inner['uri'];
  if (outerUri is String && outerUri.isNotEmpty) {
    return parseSpotifyTrack({...inner, 'uri': outerUri}, fallbackAlbum, fallbackCover);
  }
  return null;
}

List<OnlineTrack> parseSpotifyPlaylistJson(Map<String, dynamic> root, {String fallbackAlbum = '', String fallbackCover = ''}) {
  // 1. Pathfinder playlistV2
  final v2 = dig(root, ['data', 'playlistV2', 'content', 'items']);
  if (v2 is List) {
    return v2
        .map((row) =>
            _parseRowTrack(dig(row, ['itemV2']), fallbackAlbum, fallbackCover) ??
            _parseRowTrack(dig(row, ['item']), fallbackAlbum, fallbackCover))
        .whereType<OnlineTrack>()
        .toList();
  }
  // 2. Pathfinder Liked Songs (fetchLibraryTracks)
  final liked = dig(root, ['data', 'me', 'library', 'tracks', 'items']);
  if (liked is List) {
    return liked
        .map((row) =>
            _parseRowTrack(dig(row, ['track']), fallbackAlbum, fallbackCover) ??
            _parseRowTrack(dig(row, ['itemV2']), fallbackAlbum, fallbackCover) ??
            _parseRowTrack(dig(row, ['item']), fallbackAlbum, fallbackCover))
        .whereType<OnlineTrack>()
        .toList();
  }
  // 3. Pathfinder albumUnion
  final albumTracks = dig(root, ['data', 'albumUnion', 'tracksV2', 'items']) ?? dig(root, ['data', 'album', 'tracksV2', 'items']);
  if (albumTracks is List) {
    final albumName = '${dig(root, ['data', 'albumUnion', 'name']) ?? dig(root, ['data', 'album', 'name']) ?? fallbackAlbum}';
    final cover = largestImage(dig(root, ['data', 'albumUnion', 'coverArt', 'sources']) ?? dig(root, ['data', 'album', 'coverArt', 'sources']));
    final resolvedCover = cover.isNotEmpty ? cover : fallbackCover;
    return albumTracks
        .map((row) =>
            _parseRowTrack(dig(row, ['track']), albumName, resolvedCover) ??
            _parseRowTrack(row, albumName, resolvedCover))
        .whereType<OnlineTrack>()
        .toList();
  }
  // 4. Official REST /playlists/{id}/tracks or /me/tracks or /albums/{id}/tracks
  final restItems = root['items'];
  if (restItems is List) {
    return restItems
        .map((row) => _parseRestTrack((row is Map ? (row['track'] ?? row['item'] ?? row) : null), fallbackAlbum: fallbackAlbum, fallbackCover: fallbackCover))
        .whereType<OnlineTrack>()
        .toList();
  }
  return const [];
}

/// Extracts Pathfinder operation -> sha256Hash pairs from Spotify's public web-player JS bundle.
Map<String, String> extractSpotifyQueryHashes(String js) {
  final out = <String, String>{};
  for (final m in RegExp(r'"([A-Za-z0-9_]+)","query","([0-9a-f]{64})"').allMatches(js)) {
    final op = m.group(1);
    final hash = m.group(2);
    if (op != null && op.isNotEmpty && hash != null && hash.isNotEmpty) out[op] = hash;
  }
  return out;
}

// ---------- In-WebView JavaScript Capture Hook ----------

/// Injected on `open.spotify.com` documents inside the user's login WebView.
/// Captures the live web player's Bearer token, client-token, persisted query hashes,
/// and any library/playlist responses loaded while browsing, with zero credential inspection.
const spotifyCaptureScript = r'''
(function() {
  if (location.hostname !== 'open.spotify.com' || window.__asciiSpotifyHooked) return;
  window.__asciiSpotifyHooked = true;
  const state = window.__asciiMusicSpotify = window.__asciiMusicSpotify || {
    accessToken: '',
    clientToken: '',
    expiresAtMs: 0,
    displayName: '',
    hashes: {},
    libraryRaw: null,
    playlistsRaw: {},
    albumsRaw: {},
    likedRaw: null,
    domTracks: {}
  };

  window.__asciiExtractDomTracks = function(targetUri) {
    try {
      const rows = document.querySelectorAll('[data-testid="tracklist-row"]');
      const out = [];
      for (const row of rows) {
        const link = row.querySelector('a[href*="/track/"]');
        if (!link) continue;
        const m = /\/track\/([A-Za-z0-9]+)/.exec(link.getAttribute('href') || '');
        if (!m) continue;
        const title = (link.textContent || '').trim();
        if (!title) continue;
        const artists = Array.from(row.querySelectorAll('a[href*="/artist/"]'))
          .map((a) => (a.textContent || '').trim())
          .filter(Boolean)
          .join(', ');
        const albumEl = row.querySelector('a[href*="/album/"]');
        const album = albumEl ? (albumEl.textContent || '').trim() : '';
        const img = row.querySelector('img');
        const cover = img ? (img.getAttribute('src') || '') : '';
        let duration = 0;
        for (const el of row.querySelectorAll('div, span')) {
          const t = (el.textContent || '').trim();
          const dm = /^(\d+):(\d{2})$/.exec(t);
          if (dm) {
            duration = parseInt(dm[1], 10) * 60 + parseInt(dm[2], 10);
            break;
          }
        }
        out.push({ id: m[1], title, artist: artists, album, cover, duration });
      }
      if (targetUri && out.length > 0) {
        state.domTracks[targetUri] = out;
        return JSON.stringify(state);
      }
    } catch (_) {}
    return '';
  };

  function postState() {
    try {
      const payload = JSON.stringify(state);
      if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
        window.chrome.webview.postMessage(payload);
      } else if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.asciiSpotify) {
        window.webkit.messageHandlers.asciiSpotify.postMessage(payload);
      } else if (window.asciiSpotify && window.asciiSpotify.postMessage) {
        window.asciiSpotify.postMessage(payload);
      }
    } catch (_) {}
  }

  function recordHeaders(headers) {
    if (!headers) return;
    try {
      const read = (k) => {
        if (typeof headers.get === 'function') return headers.get(k) || headers.get(k.toLowerCase());
        if (Array.isArray(headers)) {
          for (const pair of headers) if (pair && pair[0] && pair[0].toLowerCase() === k.toLowerCase()) return pair[1];
        } else if (typeof headers === 'object') {
          for (const key of Object.keys(headers)) if (key.toLowerCase() === k.toLowerCase()) return headers[key];
        }
        return '';
      };
      const auth = read('Authorization');
      if (auth && auth.startsWith('Bearer ')) {
        const tok = auth.slice(7).trim();
        if (tok && tok !== state.accessToken) {
          state.accessToken = tok;
          if (!state.expiresAtMs) state.expiresAtMs = Date.now() + 3300000;
        }
      }
      const ct = read('client-token');
      if (ct && ct !== state.clientToken) state.clientToken = ct;
    } catch (_) {}
  }

  function recordOperation(url, bodyText) {
    try {
      const u = new URL(url, location.href);
      if (u.pathname.includes('/pathfinder/')) {
        let op = u.searchParams.get('operationName') || '';
        let ext = u.searchParams.get('extensions') || '';
        let vars = null;
        const vParam = u.searchParams.get('variables');
        if (vParam) {
          try { vars = JSON.parse(vParam); } catch (_) {}
        }
        if (bodyText && typeof bodyText === 'string') {
          try {
            const parsed = JSON.parse(bodyText);
            if (typeof parsed.operationName === 'string') op = parsed.operationName;
            if (parsed.variables && typeof parsed.variables === 'object') vars = parsed.variables;
            if (op && op !== 'null' && parsed.extensions && parsed.extensions.persistedQuery && parsed.extensions.persistedQuery.sha256Hash) {
              state.hashes[op] = parsed.extensions.persistedQuery.sha256Hash;
            }
          } catch (_) {}
        }
        if (op && op !== 'null' && ext) {
          try {
            const e = JSON.parse(ext);
            if (e && e.persistedQuery && e.persistedQuery.sha256Hash) state.hashes[op] = e.persistedQuery.sha256Hash;
          } catch (_) {}
        }
        return { op, vars };
      }
    } catch (_) {}
    return { op: '', vars: null };
  }

  function recordJson(url, json, meta) {
    if (!json || typeof json !== 'object') return;
    const vars = (meta && meta.vars) || {};
    let changed = false;
    if ((url.includes('/api/token') || url.includes('get_access_token')) && json.accessToken && json.isAnonymous === false) {
      state.accessToken = json.accessToken;
      state.expiresAtMs = json.accessTokenExpirationTimestampMs || (Date.now() + 3300000);
      changed = true;
    }
    const profileName = json?.data?.me?.profile?.name || json?.display_name;
    if (profileName && typeof profileName === 'string') {
      state.displayName = profileName;
      changed = true;
    }
    if (json?.data?.me?.libraryV3?.items) {
      state.libraryRaw = json;
      changed = true;
    }
    const plUri = json?.data?.playlistV2?.uri || json?.data?.playlistV2?._uri || (typeof vars?.uri === 'string' && vars.uri.startsWith('spotify:playlist:') ? vars.uri : '');
    if (plUri && json?.data?.playlistV2?.content?.items) {
      state.playlistsRaw[plUri] = json;
      changed = true;
    }
    const albUri = json?.data?.albumUnion?.uri || (typeof vars?.uri === 'string' && vars.uri.startsWith('spotify:album:') ? vars.uri : '');
    if (albUri && (json?.data?.albumUnion?.tracksV2?.items || json?.data?.album?.tracksV2?.items)) {
      state.albumsRaw[albUri] = json;
      changed = true;
    }
    if (json?.data?.me?.library?.tracks?.items) {
      state.likedRaw = json;
      changed = true;
    }
    if (Array.isArray(json?.items) && url.includes('/v1/')) {
      if (url.includes('/me/tracks')) {
        state.likedRaw = json;
        changed = true;
      } else {
        const pm = /\/playlists\/([A-Za-z0-9]+)/.exec(url);
        if (pm) {
          state.playlistsRaw['spotify:playlist:' + pm[1]] = json;
          changed = true;
        }
        const am = /\/albums\/([A-Za-z0-9]+)/.exec(url);
        if (am) {
          state.albumsRaw['spotify:album:' + am[1]] = json;
          changed = true;
        }
      }
    }
    if (changed) postState();
  }

  const origFetch = window.fetch;
  if (origFetch) {
    window.fetch = async function(input, init) {
      const url = typeof input === 'string' ? input : (input && input.url) || '';
      let meta = { op: '', vars: null };
      if (url.includes('spotify.com')) {
        if (init && init.headers) recordHeaders(init.headers);
        if (input && input.headers) recordHeaders(input.headers);
        meta = recordOperation(url, init && init.body);
      }
      const res = await origFetch.apply(this, arguments);
      if (url.includes('spotify.com')) {
        try {
          res.clone().json().then((j) => recordJson(url, j, meta)).catch(() => {});
        } catch (_) {}
      }
      return res;
    };
  }

  const origOpen = XMLHttpRequest.prototype.open;
  const origSetHeader = XMLHttpRequest.prototype.setRequestHeader;
  const origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function(method, url) {
    this.__asciiUrl = String(url || '');
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.setRequestHeader = function(name, value) {
    if (this.__asciiUrl && this.__asciiUrl.includes('spotify.com')) {
      const k = String(name || '').toLowerCase();
      if (k === 'authorization' && String(value).startsWith('Bearer ')) {
        state.accessToken = String(value).slice(7).trim();
        if (!state.expiresAtMs) state.expiresAtMs = Date.now() + 3300000;
      } else if (k === 'client-token') {
        state.clientToken = String(value);
      }
    }
    return origSetHeader.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function(body) {
    if (this.__asciiUrl && this.__asciiUrl.includes('spotify.com')) {
      const meta = recordOperation(this.__asciiUrl, typeof body === 'string' ? body : '');
      this.addEventListener('load', () => {
        try {
          recordJson(this.__asciiUrl, JSON.parse(this.responseText), meta);
        } catch (_) {}
      });
    }
    return origSend.apply(this, arguments);
  };
})();
''';

/// Merges a raw JSON capture string from the WebView into [session]. Returns true if meaningful data arrived.
bool mergeSpotifyCapture(String rawJson, SpotifySession session, {String? targetUri}) {
  try {
    final decoded = jsonDecode(rawJson);
    final data = decoded is String ? jsonDecode(decoded) : decoded;
    if (data is! Map<String, dynamic>) return false;
    var updated = false;
    final token = data['accessToken'];
    if (token is String && token.isNotEmpty) {
      session.accessToken = token;
      updated = true;
    }
    final client = data['clientToken'];
    if (client is String && client.isNotEmpty) {
      session.clientToken = client;
      updated = true;
    }
    final exp = data['expiresAtMs'];
    if (exp is num && exp > 0) session.expiresAtMs = exp.toInt();
    final name = data['displayName'];
    if (name is String && name.isNotEmpty) session.displayName = name;
    if (data['hashes'] is Map) {
      (data['hashes'] as Map).forEach((k, v) {
        if (k is String && k.isNotEmpty && k != 'null' && v is String && v.isNotEmpty) session.hashes[k] = v;
      });
    }
    if (data['libraryRaw'] is Map<String, dynamic>) {
      final list = parseSpotifyLibraryJson(data['libraryRaw'] as Map<String, dynamic>);
      if (list.isNotEmpty) {
        session.playlists = list;
        updated = true;
      }
    }
    if (data['playlistsRaw'] is Map) {
      (data['playlistsRaw'] as Map).forEach((uri, payload) {
        if (uri is String && payload is Map<String, dynamic>) {
          final tracks = parseSpotifyPlaylistJson(payload);
          if (tracks.isNotEmpty) session.cachedTracks[uri] = tracks;
        }
      });
    }
    if (data['albumsRaw'] is Map) {
      (data['albumsRaw'] as Map).forEach((uri, payload) {
        if (uri is String && payload is Map<String, dynamic>) {
          final tracks = parseSpotifyPlaylistJson(payload);
          if (tracks.isNotEmpty) session.cachedTracks[uri] = tracks;
        }
      });
    }
    if (data['likedRaw'] is Map<String, dynamic>) {
      final tracks = parseSpotifyPlaylistJson(data['likedRaw'] as Map<String, dynamic>);
      if (tracks.isNotEmpty) session.cachedTracks['spotify:collection:tracks'] = tracks;
    }
    if (data['domTracks'] is Map) {
      (data['domTracks'] as Map).forEach((uri, rows) {
        if (uri is String && rows is List && !session.cachedTracks.containsKey(uri)) {
          final tracks = [
            for (final r in rows)
              if (r is Map && r['id'] is String && r['title'] is String && (r['title'] as String).isNotEmpty)
                OnlineTrack(
                  url: 'https://open.spotify.com/track/${r['id']}',
                  title: r['title'] as String,
                  artist: r['artist'] is String ? r['artist'] as String : '',
                  album: r['album'] is String ? r['album'] as String : '',
                  duration: r['duration'] is num ? (r['duration'] as num).toDouble() : 0,
                  cover: r['cover'] is String ? r['cover'] as String : '',
                  videoId: '',
                ),
          ];
          if (tracks.isNotEmpty) session.cachedTracks[uri] = tracks;
        }
      });
    }
    if (targetUri != null && session.cachedTracks.containsKey(targetUri)) updated = true;
    return updated;
  } catch (_) {
    return false;
  }
}

/// Request object handed to the UI when mobile platforms need to present an embedded WebView.
class SpotifyMobileWebRequest {
  SpotifyMobileWebRequest({required this.url, required this.session, this.targetUri});
  final String url;
  final SpotifySession session;
  final String? targetUri;
  final completer = Completer<SpotifySession?>();
}

/// Client using a logged-in [SpotifySession] (and WebView fallback) to load playlists and tracks.
class SpotifyClient {
  static const _fallbackHashes = <String, String>{
    'fetchLibraryTracks': '087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240',
    'fetchPlaylist': '9d10e82a075b6d371a5a8161fc8b1b802ca55971d52bb79d127a0251a432c57e',
    'fetchPlaylistContents': '9d10e82a075b6d371a5a8161fc8b1b802ca55971d52bb79d127a0251a432c57e',
    'getAlbum': '0b6ce3511e1b02e4a40fa95440f992acbe85080eb308af9194322d708fc1914f',
    'libraryV3': '83c39c86ce0bd2f045ba068154ef1bf7a75483951fa1c7f1bf28a77b9540f38c',
  };

  bool _resolvedBundle = false;

  Future<void> _ensureWebPlayerHashes(SpotifySession session, {bool force = false}) async {
    if (_resolvedBundle && !force) return;
    _resolvedBundle = true;
    try {
      final page = await http.get(Uri.parse('https://open.spotify.com/'), headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 12));
      if (page.statusCode == 200) {
        final html = utf8.decode(page.bodyBytes);
        final scriptUrl = RegExp(r'https://open\.spotifycdn\.com/cdn/build/web-player/web-player\.[A-Za-z0-9_.-]+\.js').firstMatch(html)?.group(0) ??
            RegExp(r"""https://open\.spotifycdn\.com/cdn/build/[^"'>\s]+web-player[^"'>\s]+\.js""").firstMatch(html)?.group(0);
        if (scriptUrl != null) {
          final jsRes = await http.get(Uri.parse(scriptUrl), headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 20));
          if (jsRes.statusCode == 200) {
            final extracted = extractSpotifyQueryHashes(utf8.decode(jsRes.bodyBytes));
            for (final e in extracted.entries) {
              session.hashes[e.key] = e.value;
            }
          }
        }
      }
    } catch (_) {}
    for (final e in _fallbackHashes.entries) {
      session.hashes.putIfAbsent(e.key, () => e.value);
    }
  }

  Future<Map<String, dynamic>?> _pathfinder(SpotifySession session, String operation, Map<String, Object?> variables) async {
    if (session.accessToken.isEmpty) return null;
    if (!session.hashes.containsKey(operation) || session.hashes[operation]!.isEmpty) {
      await _ensureWebPlayerHashes(session);
    }
    var hash = session.hashes[operation] ?? _fallbackHashes[operation];
    if (hash == null || hash.isEmpty) return null;

    Future<http.Response> send(String sha) {
      final body = jsonEncode({
        'operationName': operation,
        'variables': variables,
        'extensions': {
          'persistedQuery': {'version': 1, 'sha256Hash': sha},
        },
      });
      return http
          .post(
            Uri.parse(_pathfinderUrl),
            headers: {
              'Authorization': 'Bearer ${session.accessToken}',
              if (session.clientToken.isNotEmpty) 'client-token': session.clientToken,
              'Content-Type': 'application/json;charset=UTF-8',
              'User-Agent': _ua,
              'Origin': 'https://open.spotify.com',
              'Referer': 'https://open.spotify.com/',
            },
            body: body,
          )
          .timeout(const Duration(seconds: 15));
    }

    var response = await send(hash);
    if (response.statusCode == 400 || response.statusCode == 404 || response.body.contains('PersistedQueryNotFound')) {
      await _ensureWebPlayerHashes(session, force: true);
      final updatedHash = session.hashes[operation];
      if (updatedHash != null && updatedHash.isNotEmpty && updatedHash != hash) {
        response = await send(updatedHash);
      }
    }
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  Future<Map<String, dynamic>?> _rest(SpotifySession session, Uri uri) async {
    if (session.accessToken.isEmpty) return null;
    final response = await http
        .get(uri, headers: {
          'Authorization': 'Bearer ${session.accessToken}',
          if (session.clientToken.isNotEmpty) 'client-token': session.clientToken,
          'User-Agent': _ua,
        })
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  /// Refreshes the logged-in user's playlists, Liked Songs, and saved albums into [session].
  Future<List<SpotifyPlaylistSummary>> fetchLibrary(SpotifySession session) async {
    final merged = <String, SpotifyPlaylistSummary>{};

    void absorb(List<SpotifyPlaylistSummary> items) {
      for (final item in items) {
        final prev = merged[item.uri];
        if (prev == null || (item.trackCount > 0 && prev.trackCount == 0)) {
          merged[item.uri] = item;
        }
      }
    }

    // 1. Pathfinder libraryV3 (includes private playlists, Liked Songs, and saved albums)
    final v3Playlists = await _pathfinder(session, 'libraryV3', {
      'filters': ['Playlists'],
      'order': null,
      'textFilter': '',
      'features': ['LIKED_SONGS', 'YOUR_EPISODES_V2'],
      'limit': 200,
      'offset': 0,
      'flatten': true,
      'expandedFolders': <String>[],
      'folderUri': null,
      'includeFoldersWhenFlattening': true,
    }).catchError((_) => null);
    if (v3Playlists != null) absorb(parseSpotifyLibraryJson(v3Playlists));

    final v3Albums = await _pathfinder(session, 'libraryV3', {
      'filters': ['Albums'],
      'order': null,
      'textFilter': '',
      'limit': 100,
      'offset': 0,
      'flatten': true,
      'expandedFolders': <String>[],
      'folderUri': null,
      'includeFoldersWhenFlattening': true,
    }).catchError((_) => null);
    if (v3Albums != null) absorb(parseSpotifyLibraryJson(v3Albums));

    // 2. REST /v1/me/playlists & /v1/me fallback
    var nextUrl = Uri.parse('$_apiBase/me/playlists?limit=50');
    for (var page = 0; page < 4; page++) {
      final rest = await _rest(session, nextUrl).catchError((_) => null);
      if (rest == null) break;
      absorb(parseSpotifyLibraryJson(rest));
      final next = rest['next'];
      if (next is! String || next.isEmpty) break;
      nextUrl = Uri.parse(next);
    }

    if (merged.isEmpty && session.playlists.isNotEmpty) return session.playlists;
    final result = merged.values.toList();
    // Put Liked Songs first, then playlists, then albums.
    result.sort((a, b) {
      int rank(String kind) => kind == 'liked' ? 0 : (kind == 'playlist' ? 1 : 2);
      final r = rank(a.kind).compareTo(rank(b.kind));
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    if (result.isNotEmpty) session.playlists = result;
    return session.playlists;
  }

  /// Fetches tracks of [entry]. Falls back through Pathfinder -> REST -> public web -> live WebView.
  Future<List<OnlineTrack>> fetchTracks(
    SpotifySession session,
    SpotifyPlaylistSummary entry, {
    Future<SpotifySession?> Function(String url, String targetUri)? captureViaWebView,
  }) async {
    final cached = session.cachedTracks[entry.uri];
    if (cached != null && cached.isNotEmpty) return cached;

    if (entry.kind == 'liked') {
      final all = <OnlineTrack>[];
      var offset = 0;
      const limit = 200;
      var totalCount = 0;
      for (var page = 0; page < 50; page++) {
        final pf = await _pathfinder(session, 'fetchLibraryTracks', {'offset': offset, 'limit': limit}).catchError((_) => null);
        if (pf == null) break;
        final rawItems = dig(pf, ['data', 'me', 'library', 'tracks', 'items']);
        final total = dig(pf, ['data', 'me', 'library', 'tracks', 'totalCount']);
        if (total is num) totalCount = total.toInt();
        final parsed = parseSpotifyPlaylistJson(pf);
        all.addAll(parsed);
        if (rawItems is! List || rawItems.isEmpty) break;
        offset += rawItems.length;
        if (totalCount > 0 && offset >= totalCount) break;
      }
      if (all.isNotEmpty) {
        session.cachedTracks[entry.uri] = all;
        return all;
      }

      final tracks = <OnlineTrack>[];
      var nextUrl = Uri.parse('$_apiBase/me/tracks?limit=50');
      for (var page = 0; page < 20; page++) {
        final rest = await _rest(session, nextUrl).catchError((_) => null);
        if (rest == null) break;
        tracks.addAll(parseSpotifyPlaylistJson(rest));
        final next = rest['next'];
        if (next is! String || next.isEmpty) break;
        nextUrl = Uri.parse(next);
      }
      if (tracks.isNotEmpty) {
        session.cachedTracks[entry.uri] = tracks;
        return tracks;
      }
    } else if (entry.kind == 'playlist') {
      final all = <OnlineTrack>[];
      var offset = 0;
      const limit = 100;
      var totalCount = 0;
      for (var page = 0; page < 50; page++) {
        final op = page == 0 ? 'fetchPlaylist' : 'fetchPlaylistContents';
        final pf = await _pathfinder(session, op, {
          'uri': entry.uri,
          'offset': offset,
          'limit': limit,
          'enableWatchFeedEntrypoint': false,
        }).catchError((_) => null);
        if (pf == null) break;
        final rawItems = dig(pf, ['data', 'playlistV2', 'content', 'items']);
        final total = dig(pf, ['data', 'playlistV2', 'content', 'totalCount']);
        if (total is num) totalCount = total.toInt();
        final parsed = parseSpotifyPlaylistJson(pf);
        all.addAll(parsed);
        if (rawItems is! List || rawItems.isEmpty) break;
        offset += rawItems.length;
        if (totalCount > 0 && offset >= totalCount) break;
      }
      if (all.isNotEmpty) {
        session.cachedTracks[entry.uri] = all;
        return all;
      }

      for (final endpoint in ['items', 'tracks']) {
        final tracks = <OnlineTrack>[];
        var nextUrl = Uri.parse('$_apiBase/playlists/${entry.id}/$endpoint?limit=100');
        for (var page = 0; page < 10; page++) {
          final rest = await _rest(session, nextUrl).catchError((_) => null);
          if (rest == null) break;
          tracks.addAll(parseSpotifyPlaylistJson(rest));
          final next = rest['next'];
          if (next is! String || next.isEmpty) break;
          nextUrl = Uri.parse(next);
        }
        if (tracks.isNotEmpty) {
          session.cachedTracks[entry.uri] = tracks;
          return tracks;
        }
      }
      // Public playlist fallback via existing scraper
      try {
        final list = await listOnline(entry.webUrl);
        if (list.tracks.isNotEmpty) {
          session.cachedTracks[entry.uri] = list.tracks;
          return list.tracks;
        }
      } catch (_) {}
    } else if (entry.kind == 'album') {
      final all = <OnlineTrack>[];
      var offset = 0;
      const limit = 100;
      var totalCount = 0;
      for (var page = 0; page < 20; page++) {
        final pf = await _pathfinder(session, 'getAlbum', {
          'uri': entry.uri,
          'locale': '',
          'offset': offset,
          'limit': limit,
        }).catchError((_) => null);
        if (pf == null) break;
        final rawItems = dig(pf, ['data', 'albumUnion', 'tracksV2', 'items']) ?? dig(pf, ['data', 'album', 'tracksV2', 'items']);
        final total = dig(pf, ['data', 'albumUnion', 'tracksV2', 'totalCount']) ?? dig(pf, ['data', 'album', 'tracksV2', 'totalCount']);
        if (total is num) totalCount = total.toInt();
        final parsed = parseSpotifyPlaylistJson(pf, fallbackAlbum: entry.name, fallbackCover: entry.coverUrl);
        all.addAll(parsed);
        if (rawItems is! List || rawItems.isEmpty) break;
        offset += rawItems.length;
        if (totalCount > 0 && offset >= totalCount) break;
      }
      if (all.isNotEmpty) {
        session.cachedTracks[entry.uri] = all;
        return all;
      }
      try {
        final list = await listOnline(entry.webUrl);
        if (list.tracks.isNotEmpty) {
          session.cachedTracks[entry.uri] = list.tracks;
          return list.tracks;
        }
      } catch (_) {}
      final rest = await _rest(session, Uri.parse('$_apiBase/albums/${entry.id}/tracks?limit=50')).catchError((_) => null);
      if (rest != null) {
        final tracks = parseSpotifyPlaylistJson(rest, fallbackAlbum: entry.name, fallbackCover: entry.coverUrl);
        if (tracks.isNotEmpty) {
          session.cachedTracks[entry.uri] = tracks;
          return tracks;
        }
      }
    }

    if (captureViaWebView != null) {
      final refreshed = await captureViaWebView(entry.webUrl, entry.uri);
      final live = refreshed?.cachedTracks[entry.uri];
      if (live != null && live.isNotEmpty) return live;
    }
    throw FriendlyError('Could not load tracks for "${entry.name}". Try logging into Spotify again.');
  }
}

/// Runs desktop WebView login / capture using [desktop_webview_window].
Future<SpotifySession?> runDesktopSpotifyWebView({
  required PluginPack plugin,
  required SpotifySession current,
  String? targetUrl,
  String? targetUri,
  bool silent = false,
}) async {
  if (!isDesktop) return null;
  if (!await WebviewWindow.isWebviewAvailable()) {
    throw const FriendlyError('WebView runtime is not installed on this system.');
  }
  final profileDir = p.join(await appDataDir(), 'webview', plugin.id);
  await Directory(profileDir).create(recursive: true);

  final session = SpotifySession(
    accessToken: current.accessToken,
    clientToken: current.clientToken,
    expiresAtMs: current.expiresAtMs,
    displayName: current.displayName,
    hashes: {...current.hashes},
    playlists: [...current.playlists],
    cachedTracks: {...current.cachedTracks},
  );
  // Force fresh capture for this run.
  if (targetUri == null) {
    session.accessToken = '';
    session.expiresAtMs = 0;
  }

  final view = await WebviewWindow.create(
    configuration: CreateConfiguration(
      title: '${plugin.name} — Spotify Login',
      windowWidth: 980,
      windowHeight: 740,
      titleBarHeight: 0,
      userDataFolderWindows: profileDir,
      openHidden: silent,
    ),
  );

  final done = Completer<SpotifySession?>();
  var closed = false;
  var settled = false;
  Timer? poll;
  Timer? silentReveal;

  void finish(SpotifySession? result) {
    if (done.isCompleted) return;
    poll?.cancel();
    silentReveal?.cancel();
    done.complete(result);
    if (!closed) {
      closed = true;
      view.close();
    }
  }

  void handlePayload(String payload) {
    if (payload.isEmpty || done.isCompleted) return;
    final ok = mergeSpotifyCapture(payload, session, targetUri: targetUri);
    if (!ok) return;
    if (targetUri != null && session.cachedTracks.containsKey(targetUri)) {
      finish(session);
      return;
    }
    if (targetUri == null && session.isSignedIn && session.playlists.isNotEmpty) {
      finish(session);
      return;
    }
    if (targetUri == null && session.isSignedIn && !settled) {
      settled = true;
      // Give open.spotify.com a moment to finish its libraryV3 call if it hasn't yet.
      Timer(const Duration(seconds: 3), () => finish(session));
    }
  }

  unawaited(view.onClose.then((_) {
    closed = true;
    poll?.cancel();
    silentReveal?.cancel();
    if (!done.isCompleted) {
      done.complete(session.isSignedIn ? session : null);
    }
  }));

  if (Platform.isWindows) {
    view.addOnWebMessageReceivedCallback(handlePayload);
  } else {
    view.registerJavaScriptMessageHandler('asciiSpotify', (_, body) => handlePayload('$body'));
  }

  view.addScriptToExecuteOnDocumentCreated(spotifyCaptureScript);
  view.launch(targetUrl ?? (plugin.loginUrl.isNotEmpty ? plugin.loginUrl : 'https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F'));

  if (silent) {
    silentReveal = Timer(const Duration(seconds: 7), () {
      if (!done.isCompleted && !closed) {
        unawaited(view.setWebviewWindowVisibility(true));
        unawaited(view.bringToForeground());
      }
    });
  }

  var polls = 0;
  poll = Timer.periodic(const Duration(milliseconds: 1100), (_) async {
    if (closed || done.isCompleted) return;
    polls++;
    try {
      await view.evaluateJavaScript(spotifyCaptureScript);
      final raw = await view.evaluateJavaScript('window.__asciiMusicSpotify ? JSON.stringify(window.__asciiMusicSpotify) : ""');
      if (raw != null && raw.isNotEmpty && raw != '""') handlePayload(raw);
      if (!done.isCompleted && targetUri != null && polls >= 5 && !session.cachedTracks.containsKey(targetUri)) {
        final domRaw = await view.evaluateJavaScript(
          'window.__asciiExtractDomTracks ? window.__asciiExtractDomTracks(${jsonEncode(targetUri)}) : ""',
        );
        if (domRaw != null && domRaw.isNotEmpty && domRaw != '""') handlePayload(domRaw);
      }
    } catch (_) {}
  });

  return done.future;
}

/// Clears saved WebView cookies/profile on desktop when logging out.
Future<void> clearDesktopSpotifyCookies(String pluginId) async {
  if (!isDesktop) return;
  try {
    final profileDir = p.join(await appDataDir(), 'webview', pluginId);
    await WebviewWindow.clearAll(userDataFolderWindows: profileDir);
  } catch (_) {}
}
