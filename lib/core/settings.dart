import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'theme_pack.dart' show validId;

const fontMin = 6;
const fontMax = 18;

/// How the art reacts to the music.
const visuals = ['radial', 'spectrum', 'scan', 'wave', 'rain', 'matrix', 'shock', 'glitch', 'ripple', 'drift', 'auto', 'static'];

/// What the art is drawn with: letters from a ramp, or 2×4 braille dots per cell.
const glyphSets = ['letters', 'braille'];

/// How strongly the art reacts: a gain on the measured levels.
const intensities = {'low': 0.55, 'normal': 1.0, 'high': 1.6};

const repeats = ['off', 'all', 'one'];

/// How the window itself is dressed: solid terminal panels, or glass over the blurred cover.
const looks = ['terminal', 'hazy'];
const rates = [0.75, 1.0, 1.25, 1.5];

/// Evening out loudness between tracks: off, per track, or per album (keeping an album's own dynamics).
const levellings = ['off', 'track', 'album'];

/// Seconds one track overlaps the next; 0 is off.
const crossfades = [0, 2, 4, 6, 8];

/// Length of a recorded clip, in seconds.
const clipLengths = [5, 10, 15, 30];

/// How many tracks of a playlist are fetched at the same time.
const parallelChoices = [1, 2, 4, 6, 8];

/// Centre frequencies of the equalizer's bands, in Hz.
const eqBands = [60, 170, 400, 1000, 2500, 6000, 10000, 14000];
const eqMaxDb = 12;

/// Equalizer presets: gain in dB for each of [eqBands]. "custom" is whatever the listener dialled in.
const eqPresets = <String, List<int>>{
  'flat': [0, 0, 0, 0, 0, 0, 0, 0],
  'bass boost': [7, 5, 3, 0, 0, 0, 0, 0],
  'vocal': [-3, -2, 0, 3, 5, 3, 1, -1],
  'treble': [0, 0, 0, 0, 1, 3, 5, 7],
  'loudness': [6, 4, 0, -1, 0, 1, 4, 6],
};
final eqPresetNames = [...eqPresets.keys, 'custom'];

T step<T>(List<T> list, T value, [int dir = 1]) {
  final at = list.indexOf(value);
  return list[(at + dir + list.length) % list.length];
}

class Settings {
  bool shuffle = false;
  String repeat = 'off';
  double rate = 1;
  String visual = 'radial';
  String glyphSet = 'letters';
  String theme = 'cover';
  String look = 'terminal';
  int fontPx = 9;

  /// How strongly the art reacts to the music.
  String intensity = 'normal';

  /// A blurred wash of the cover's colours behind the glyphs.
  bool glow = false;

  /// Seconds added to the playback position when following lyrics (positive shows them earlier).
  double lyricOffset = 0;

  /// Show artist, lyrics and letter count over the art.
  bool showInfo = true;
  bool alwaysOnTop = false;

  /// Look up missing lyrics on LRCLIB. Off by default: it sends track details to that service.
  bool onlineLyrics = false;
  String eqPreset = 'flat';

  /// Gain in dB for each of [eqBands].
  List<int> eqGains = [...eqPresets['flat']!];
  int crossfade = 0;
  String levelling = 'track';
  int clipSeconds = 10;

  /// Bring back the last track, paused where it stopped, when the app starts.
  bool resumeOnLaunch = true;

  /// Save lyrics alongside tracks fetched from online search.
  bool fetchLyrics = true;
  int parallelFetches = 4;

  /// Ask GitHub for a newer version each time the app starts.
  bool autoUpdate = true;

  /// The setup guide has been seen (or skipped).
  bool setupDone = false;

  /// The note on what browsing themes sends to GitHub has been read.
  bool marketNoticed = false;

  /// Show "Listening to" on Discord, through the Discord app running on this computer.
  bool discord = false;

  /// The Discord application whose name shows in the status; made at discord.com/developers.
  String discordAppId = '';

  /// ListenBrainz user token; scrobbling there is on while it is set.
  String listenBrainzToken = '';

  /// Last.fm API account, and the session the listener allowed; scrobbling is on with a session.
  String lastFmKey = '';
  String lastFmSecret = '';
  String lastFmSession = '';
  String lastFmUser = '';

  void resetTo(Settings other) {
    final json = other.toJson();
    _read(json);
  }

  Map<String, Object> toJson() => {
        'shuffle': shuffle,
        'repeat': repeat,
        'rate': rate,
        'visual': visual,
        'glyphSet': glyphSet,
        'theme': theme,
        'look': look,
        'fontPx': fontPx,
        'intensity': intensity,
        'glow': glow,
        'lyricOffset': lyricOffset,
        'showInfo': showInfo,
        'alwaysOnTop': alwaysOnTop,
        'onlineLyrics': onlineLyrics,
        'eqPreset': eqPreset,
        'eqGains': eqGains,
        'crossfade': crossfade,
        'levelling': levelling,
        'clipSeconds': clipSeconds,
        'resumeOnLaunch': resumeOnLaunch,
        'fetchLyrics': fetchLyrics,
        'parallelFetches': parallelFetches,
        'autoUpdate': autoUpdate,
        'setupDone': setupDone,
        'marketNoticed': marketNoticed,
        'discord': discord,
        'discordAppId': discordAppId,
        'listenBrainzToken': listenBrainzToken,
        'lastFmKey': lastFmKey,
        'lastFmSecret': lastFmSecret,
        'lastFmSession': lastFmSession,
        'lastFmUser': lastFmUser,
      };

  Map<String, Object> toPublicJson() {
    final json = toJson();
    for (final key in credentialKeys) {
      json.remove(key);
    }
    return json;
  }

  static const credentialKeys = ['discordAppId', 'listenBrainzToken', 'lastFmKey', 'lastFmSecret', 'lastFmSession', 'lastFmUser'];

  Map<String, String> credentialsJson() => {
        'discordAppId': discordAppId,
        'listenBrainzToken': listenBrainzToken,
        'lastFmKey': lastFmKey,
        'lastFmSecret': lastFmSecret,
        'lastFmSession': lastFmSession,
        'lastFmUser': lastFmUser,
      };

  void applyCredentials(Map raw) {
    String text(String key) => raw[key] is String ? (raw[key] as String).trim() : '';
    if (text('discordAppId').isNotEmpty) discordAppId = text('discordAppId');
    if (text('listenBrainzToken').isNotEmpty) listenBrainzToken = text('listenBrainzToken');
    if (text('lastFmKey').isNotEmpty) lastFmKey = text('lastFmKey');
    if (text('lastFmSecret').isNotEmpty) lastFmSecret = text('lastFmSecret');
    if (text('lastFmSession').isNotEmpty) lastFmSession = text('lastFmSession');
    if (text('lastFmUser').isNotEmpty) lastFmUser = text('lastFmUser');
  }

  void _read(Map raw) {
    bool flag(String key, bool fallback) => raw[key] is bool ? raw[key] as bool : fallback;
    T oneOf<T>(List<T> list, Object? value, T fallback) {
      for (final item in list) {
        if (item == value || (item is num && value is num && item == value.toDouble())) return item;
      }
      return fallback;
    }

    final d = Settings();
    shuffle = flag('shuffle', d.shuffle);
    repeat = oneOf(repeats, raw['repeat'], d.repeat);
    rate = oneOf(rates, raw['rate'], d.rate);
    visual = oneOf(visuals, raw['visual'], d.visual);
    glyphSet = oneOf(glyphSets, raw['glyphSet'], d.glyphSet);
    // A built-in theme or an installed one; one that has since been removed falls back to cover.
    final themeRaw = raw['theme'];
    theme = themeRaw is String && validId(themeRaw) ? themeRaw : d.theme;
    look = oneOf(looks, raw['look'], d.look);
    final font = raw['fontPx'];
    fontPx = font is num && font >= fontMin && font <= fontMax ? font.round() : d.fontPx;
    intensity = oneOf(intensities.keys.toList(), raw['intensity'], d.intensity);
    glow = flag('glow', d.glow);
    final offset = raw['lyricOffset'];
    lyricOffset = offset is num && offset.abs() <= 10 ? (offset * 10).round() / 10 : 0;
    showInfo = flag('showInfo', d.showInfo);
    alwaysOnTop = flag('alwaysOnTop', d.alwaysOnTop);
    onlineLyrics = flag('onlineLyrics', d.onlineLyrics);
    eqPreset = oneOf(eqPresetNames, raw['eqPreset'], d.eqPreset);
    final gains = raw['eqGains'];
    eqGains = List.generate(eqBands.length, (n) {
      final gain = gains is List && n < gains.length && gains[n] is num ? (gains[n] as num).round() : 0;
      return gain.clamp(-eqMaxDb, eqMaxDb);
    });
    crossfade = oneOf(crossfades, raw['crossfade'], d.crossfade);
    levelling = oneOf(levellings, raw['levelling'], d.levelling);
    clipSeconds = oneOf(clipLengths, raw['clipSeconds'], d.clipSeconds);
    resumeOnLaunch = flag('resumeOnLaunch', d.resumeOnLaunch);
    fetchLyrics = flag('fetchLyrics', d.fetchLyrics);
    parallelFetches = oneOf(parallelChoices, raw['parallelFetches'], d.parallelFetches);
    autoUpdate = flag('autoUpdate', d.autoUpdate);
    setupDone = flag('setupDone', d.setupDone);
    String text(String key) => raw[key] is String ? (raw[key] as String).trim() : '';
    marketNoticed = flag('marketNoticed', d.marketNoticed);
    discord = flag('discord', d.discord);
    discordAppId = text('discordAppId');
    listenBrainzToken = text('listenBrainzToken');
    lastFmKey = text('lastFmKey');
    lastFmSecret = text('lastFmSecret');
    lastFmSession = text('lastFmSession');
    lastFmUser = text('lastFmUser');
  }
}

class Session {
  Session(this.queue, this.current, this.position);
  final List<QueueItem> queue;
  final int current;
  final double position;
}

const _settingsKey = 'ascii-music.settings';
const _sessionKey = 'ascii-music.session';
const _playlistsKey = 'ascii-music.playlists';
const _volumeKey = 'ascii-music.volume';

/// Stores API tokens and session keys in an isolated 0600 file rather than SharedPreferences.
class CredentialStore {
  CredentialStore(this.file);
  final File file;

  Future<void> loadInto(Settings settings) async {
    try {
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString());
      if (raw is Map) settings.applyCredentials(raw);
    } catch (_) {}
  }

  Future<void> saveFrom(Settings settings) async {
    try {
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.part');
      await temp.writeAsString(jsonEncode(settings.credentialsJson()));
      await temp.rename(file.path);
      if (!Platform.isWindows) {
        await Process.run('chmod', ['600', file.path]).catchError((_) => ProcessResult(0, 0, '', ''));
      }
    } catch (_) {}
  }
}

/// Everything the app keeps between runs that is not a file of its own.
class Store {
  Store._(this._prefs);
  final SharedPreferences _prefs;
  CredentialStore? _credentials;

  void attachCredentials(CredentialStore credentials) => _credentials = credentials;

  static Future<Store> open() async => Store._(await SharedPreferences.getInstance());

  Object? _read(String key) {
    try {
      final text = _prefs.getString(key);
      return text == null ? null : jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  Settings loadSettings() {
    final settings = Settings();
    final raw = _read(_settingsKey);
    settings._read(raw is Map ? raw : const {});
    return settings;
  }

  void saveSettings(Settings settings) {
    final creds = _credentials;
    if (creds != null) {
      _prefs.setString(_settingsKey, jsonEncode(settings.toPublicJson()));
      creds.saveFrom(settings);
    } else {
      _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
    }
  }

  static List<QueueItem> _items(Object? list) =>
      list is List ? list.map(QueueItem.fromJson).whereType<QueueItem>().toList() : <QueueItem>[];

  Session loadSession() {
    final raw = _read(_sessionKey);
    final map = raw is Map ? raw : const {};
    final queue = _items(map['queue']);
    final current = map['current'];
    final position = map['position'];
    return Session(
      queue,
      current is int && current >= 0 && current < queue.length ? current : -1,
      position is num && position > 0 ? position.toDouble() : 0,
    );
  }

  void saveSession(List<QueueItem> queue, int current, double position) => _prefs.setString(
        _sessionKey,
        jsonEncode({'queue': queue.map((item) => item.toJson()).toList(), 'current': current, 'position': position}),
      );

  /// Saved queues by name, in the order they were saved.
  Map<String, List<QueueItem>> loadPlaylists() {
    final raw = _read(_playlistsKey);
    final playlists = <String, List<QueueItem>>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (entry.key is String) playlists[entry.key as String] = _items(entry.value);
      }
    }
    return playlists;
  }

  void savePlaylists(Map<String, List<QueueItem>> playlists) => _prefs.setString(
        _playlistsKey,
        jsonEncode(playlists.map((name, items) => MapEntry(name, items.map((item) => item.toJson()).toList()))),
      );

  double loadVolume() {
    final saved = _prefs.getDouble(_volumeKey);
    return saved == null || !saved.isFinite ? 0.7 : saved.clamp(0, 1).toDouble();
  }

  void saveVolume(double volume) => _prefs.setDouble(_volumeKey, volume);
}
