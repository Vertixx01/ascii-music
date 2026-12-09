import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

const fontMin = 6;
const fontMax = 18;

/// How the art reacts to the music.
const visuals = ['radial', 'spectrum', 'scan', 'wave', 'rain', 'shock', 'glitch', 'ripple', 'static'];

/// How strongly the art reacts: a gain on the measured levels.
const intensities = {'low': 0.55, 'normal': 1.0, 'high': 1.6};

/// `cover` uses the image's own colours; the others tint every glyph one colour.
const themes = <String, List<int>?>{
  'cover': null,
  'green': [70, 255, 120],
  'amber': [255, 176, 60],
  'ice': [110, 205, 255],
  'white': [235, 235, 240],
};

const repeats = ['off', 'all', 'one'];

/// How the window itself is dressed: solid terminal panels, or glass over the blurred cover.
const looks = ['terminal', 'hazy'];
const rates = [0.75, 1.0, 1.25, 1.5];

/// Seconds one track overlaps the next; 0 is off.
const crossfades = [0, 2, 4, 6, 8];

/// Length of a recorded clip, in seconds.
const clipLengths = [5, 10, 15, 30];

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
  int clipSeconds = 10;

  /// Bring back the last track, paused where it stopped, when the app starts.
  bool resumeOnLaunch = true;

  /// Save lyrics alongside tracks fetched from online search.
  bool fetchLyrics = true;

  /// Ask GitHub for a newer version each time the app starts.
  bool autoUpdate = true;

  /// The setup guide has been seen (or skipped).
  bool setupDone = false;

  void resetTo(Settings other) {
    final json = other.toJson();
    _read(json);
  }

  Map<String, Object> toJson() => {
        'shuffle': shuffle,
        'repeat': repeat,
        'rate': rate,
        'visual': visual,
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
        'clipSeconds': clipSeconds,
        'resumeOnLaunch': resumeOnLaunch,
        'fetchLyrics': fetchLyrics,
        'autoUpdate': autoUpdate,
        'setupDone': setupDone,
      };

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
    theme = oneOf(themes.keys.toList(), raw['theme'], d.theme);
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
    clipSeconds = oneOf(clipLengths, raw['clipSeconds'], d.clipSeconds);
    resumeOnLaunch = flag('resumeOnLaunch', d.resumeOnLaunch);
    fetchLyrics = flag('fetchLyrics', d.fetchLyrics);
    autoUpdate = flag('autoUpdate', d.autoUpdate);
    setupDone = flag('setupDone', d.setupDone);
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

/// Everything the app keeps between runs that is not a file of its own.
class Store {
  Store._(this._prefs);
  final SharedPreferences _prefs;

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

  void saveSettings(Settings settings) => _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));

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
