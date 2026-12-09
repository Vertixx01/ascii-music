import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/settings.dart' show eqBands, eqMaxDb;
import '../services/paths.dart';
import '../services/tools.dart';
import 'spectrum.dart';

class _Deck {
  AudioSource? source;
  SoundHandle? handle;
  String path = '';

  /// The file actually played: the track, or a decoded copy of it.
  String played = '';
  double length = 0;

  bool get loaded => source != null;
}

/// Two decks so one track can fade out while the next fades in. Both are mixed, then the
/// equalizer, then the volume. The art reads the mix and undoes the volume, so it reacts the same
/// at any volume.
class Player {
  Player(this._volume);

  final _soloud = SoLoud.instance;
  final _decks = [_Deck(), _Deck()];
  late _Deck _active = _decks[0];

  /// The deck playing the previous track while it fades out.
  _Deck? _outgoing;
  Timer? _outgoingTimer;
  late final AudioData _wave;
  final _spectrum = Spectrum();

  double _volume;
  bool _muted = false;
  double _rate = 1;
  List<int> _eq = List.filled(eqBands.length, 0);
  bool _fadingOut = false;

  /// True between play() and pause(), even when the track has run out; ended() clears it.
  bool _wantPlaying = false;
  bool _endedSent = false;
  Timer? _watch;

  final _ended = StreamController<void>.broadcast();
  final _paused = StreamController<void>.broadcast();

  /// The current track reached its end.
  Stream<void> get onEnded => _ended.stream;

  /// Playback was paused (by the listener or a sleep timer).
  Stream<void> get onPause => _paused.stream;

  Future<void> init() async {
    await _soloud.init(channels: Channels.stereo);
    _soloud.setVisualizationEnabled(true);
    _wave = AudioData(GetSamplesKind.wave);
    _applyGain();
    _applyEq();
    // Notices the end of a track even while the window is hidden and no frames are drawn.
    _watch = Timer.periodic(const Duration(milliseconds: 100), (_) => _checkEnded());
  }

  void dispose() {
    _watch?.cancel();
    _wave.dispose();
    _soloud.deinit();
  }

  bool _valid(_Deck deck) => deck.handle != null && _soloud.getIsValidVoiceHandle(deck.handle!);

  void _checkEnded() {
    final deck = _active;
    if (!deck.loaded || !_wantPlaying || _endedSent) return;
    if (deck.handle != null && !_valid(deck)) {
      _endedSent = true;
      _wantPlaying = false;
      _ended.add(null);
    }
  }

  // ---------- volume, speed and equalizer ----------

  /// The gain the volume setting stands for. Never quite zero, so the art can still undo it.
  double get _gain => _muted || _volume <= 0 ? 1e-5 : _volume * _volume;

  void _applyGain() {
    if (!_soloud.isInitialized || _fadingOut) return;
    _soloud.setGlobalVolume(_gain);
  }

  double get volume => _volume;
  set volume(double value) {
    _volume = value.clamp(0, 1).toDouble();
    _muted = false;
    _applyGain();
  }

  bool get muted => _muted;
  void toggleMute() {
    _muted = !_muted;
    _applyGain();
  }

  set rate(double value) {
    _rate = value;
    _applyRate();
  }

  void _applyRate() {
    if (!_soloud.isInitialized) return;
    for (final deck in _decks) {
      if (_valid(deck)) _soloud.setRelativePlaySpeed(deck.handle!, _rate);
    }
    // A faster voice also sounds higher: shift it back down, so only the tempo changes.
    final pitch = _soloud.filters.pitchShiftFilter;
    if (_rate == 1) {
      if (pitch.isActive) pitch.deactivate();
    } else {
      if (!pitch.isActive) pitch.activate();
      pitch.shift.value = (1 / _rate).clamp(0, 3).toDouble();
    }
  }

  /// Gain per band in dB, in the order of [eqBands].
  void setEq(List<int> gains) {
    _eq = List.generate(eqBands.length, (n) => (n < gains.length ? gains[n] : 0).clamp(-eqMaxDb, eqMaxDb));
    _applyEq();
  }

  /// The equalizer's eight bands are spaced on a square-root scale of the spectrum; each takes the
  /// gain the listener's curve has at its centre.
  static const _engineBandHz = [120.0, 860.0, 2200.0, 4300.0, 7000.0, 10500.0, 14600.0, 19000.0];

  double _curveAt(double hz) {
    if (hz <= eqBands.first) return _eq.first.toDouble();
    if (hz >= eqBands.last) return _eq.last.toDouble();
    for (var n = 0; n < eqBands.length - 1; n++) {
      final lo = eqBands[n].toDouble();
      final hi = eqBands[n + 1].toDouble();
      if (hz <= hi) {
        final t = (math.log(hz) - math.log(lo)) / (math.log(hi) - math.log(lo));
        return _eq[n] + (_eq[n + 1] - _eq[n]) * t;
      }
    }
    return 0;
  }

  void _applyEq() {
    if (!_soloud.isInitialized) return;
    final filter = _soloud.filters.equalizerFilter;
    if (_eq.every((db) => db == 0)) {
      // Flat: leave the signal untouched rather than passing it through the filter.
      if (filter.isActive) filter.deactivate();
      return;
    }
    if (!filter.isActive) filter.activate();
    // The lowest band holds both 60 Hz and 170 Hz: average them.
    final bands = [
      (_eq[0] + _eq[1]) / 2,
      for (final hz in _engineBandHz.skip(1)) _curveAt(hz),
    ];
    final params = [filter.band1, filter.band2, filter.band3, filter.band4, filter.band5, filter.band6, filter.band7, filter.band8];
    for (var n = 0; n < params.length; n++) {
      params[n].value = math.pow(10, bands[n] / 20).toDouble().clamp(0, 4).toDouble();
    }
  }

  // ---------- loading ----------

  Future<void> _empty(_Deck deck) async {
    final source = deck.source;
    deck.source = null;
    deck.handle = null;
    deck.path = '';
    deck.played = '';
    deck.length = 0;
    if (source != null) {
      try {
        await _soloud.disposeSource(source);
      } catch (_) {
        // Already gone.
      }
    }
  }

  void _dropOutgoing() {
    _outgoingTimer?.cancel();
    _outgoingTimer = null;
    final deck = _outgoing;
    _outgoing = null;
    if (deck != null) unawaited(_empty(deck));
  }

  /// MP3 is decoded up front, so seeking is instant; other formats seek well while streaming from disk.
  Future<AudioSource> _open(String file) async {
    final mp3 = p.extension(file).toLowerCase() == '.mp3';
    final size = await File(file).length();
    final mode = mp3 && size < 60 * 1024 * 1024 ? LoadMode.memory : LoadMode.disk;
    return _soloud.loadFile(file, mode: mode);
  }

  /// A format the engine cannot decode (AAC in an .m4a, say) is turned into FLAC by ffmpeg first.
  Future<String> _decoded(String file) async {
    if (!isDesktop || !await hasTool(ToolName.ffmpeg)) {
      throw FriendlyError('This ${p.extension(file).replaceFirst('.', '').toUpperCase()} file cannot be played here${isDesktop ? ' without ffmpeg (settings, online search installs it)' : ''}.');
    }
    final stat = await File(file).stat();
    final key = sha1.convert(utf8.encode('$file|${stat.size}|${stat.modified.millisecondsSinceEpoch}'));
    final dir = Directory(p.join(await tempDir(), 'ascii-music-decoded'));
    await dir.create(recursive: true);
    final out = p.join(dir.path, '$key.flac');
    if (!await exists(out)) {
      final partial = '$out.part.flac';
      await tool(ToolName.ffmpeg, ['-y', '-loglevel', 'error', '-i', file, '-map', '0:a:0', '-c:a', 'flac', partial], const Duration(minutes: 3));
      await File(partial).rename(out);
      unawaited(_trimDecoded(dir, keep: out));
    }
    return out;
  }

  /// Keeps the decoded copies to the eight most recent, so the cache cannot grow without end.
  Future<void> _trimDecoded(Directory dir, {required String keep}) async {
    try {
      final files = await dir.list().where((entry) => entry is File && entry.path.endsWith('.flac')).cast<File>().toList();
      final dated = [for (final file in files) (file, (await file.stat()).modified)]..sort((a, b) => b.$2.compareTo(a.$2));
      for (final (file, _) in dated.skip(8)) {
        if (file.path != keep) await file.delete().catchError((_) => file);
      }
    } catch (_) {
      // A file in use stays until next time.
    }
  }

  /// Loads run one at a time: two at once would both fill the same deck, and one source would leak.
  Future<void> _loading = Future.value();

  /// Loads a track. With [fade] seconds, the playing track keeps going and crosses into this one
  /// at the next [play]; 0 replaces it at once.
  Future<void> load(String file, {double fade = 0}) {
    final run = _loading.then((_) => _load(file, fade));
    _loading = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _load(String file, double fade) async {
    // The engine holds one source per file: a track that is still loaded is let go first.
    for (final deck in _decks) {
      if (deck.path == file) {
        if (deck == _outgoing) _dropOutgoing();
        if (deck == _active) {
          _stopDeck(deck);
          await _empty(deck);
        }
      }
    }
    if (fade > 0 && (_outgoing != null || playing)) {
      // The playing track moves aside and keeps going until play() starts the fade.
      if (_outgoing == null) {
        _outgoing = _active;
        _active = _decks[0] == _active ? _decks[1] : _decks[0];
      }
      _pendingFade = fade;
    } else {
      _dropOutgoing();
      _pendingFade = 0;
    }
    final deck = _active;
    _stopDeck(deck);
    await _empty(deck);
    _wantPlaying = false;
    _endedSent = false;

    String played = file;
    AudioSource source;
    try {
      source = await _open(file);
    } catch (_) {
      played = await _decoded(file);
      try {
        source = await _open(played);
      } catch (_) {
        throw const FriendlyError('This file could not be decoded.');
      }
    }
    deck
      ..source = source
      ..path = file
      ..played = played
      ..length = _soloud.getLength(source).inMicroseconds / 1e6;
    // Ready at the start, silent and paused, so seeking before play works.
    deck.handle = await _soloud.play(source, paused: true, volume: 1);
    _soloud.setRelativePlaySpeed(deck.handle!, _rate);
  }

  double _pendingFade = 0;

  void _stopDeck(_Deck deck) {
    if (_valid(deck)) unawaited(_soloud.stop(deck.handle!));
    deck.handle = null;
  }

  /// Stops playback and forgets the current track.
  Future<void> unload() async {
    _dropOutgoing();
    _stopDeck(_active);
    await _empty(_active);
    _wantPlaying = false;
  }

  bool get loaded => _active.loaded;

  /// The file being played: the track itself, or a decoded copy when its format needed one.
  String get playedFile => _active.played;

  Future<void> play() async {
    final deck = _active;
    if (!deck.loaded) return;
    if (!_valid(deck)) {
      // The track ran out: start it over.
      deck.handle = await _soloud.play(deck.source!, paused: true, volume: 1);
      _soloud.setRelativePlaySpeed(deck.handle!, _rate);
    }
    final handle = deck.handle!;
    final fade = _pendingFade;
    _pendingFade = 0;
    if (fade > 0) {
      _soloud.setVolume(handle, 0);
      _soloud.fadeVolume(handle, 1, Duration(milliseconds: (fade * 1000).round()));
      final leaving = _outgoing;
      if (leaving != null && _outgoingTimer == null && _valid(leaving)) {
        _soloud.fadeVolume(leaving.handle!, 0, Duration(milliseconds: (fade * 1000).round()));
        _outgoingTimer = Timer(Duration(milliseconds: (fade * 1000).round() + 50), _dropOutgoing);
      } else if (leaving != null && _outgoingTimer == null) {
        _dropOutgoing();
      }
    } else {
      _soloud.setVolume(handle, 1);
      // A fade that never started (the track was swapped again first) ends here.
      if (_outgoing != null && _outgoingTimer == null) _dropOutgoing();
    }
    _soloud.setPause(handle, false);
    _wantPlaying = true;
    _endedSent = false;
  }

  void pause() {
    // A track fading out under this one stops with it.
    _dropOutgoing();
    final deck = _active;
    if (_valid(deck)) _soloud.setPause(deck.handle!, true);
    if (_wantPlaying) {
      _wantPlaying = false;
      _paused.add(null);
    }
  }

  void toggle() {
    if (!loaded) return;
    if (paused) {
      unawaited(play());
    } else {
      pause();
    }
  }

  bool get paused => !_wantPlaying || !_valid(_active) || _soloud.getPause(_active.handle!);

  /// True while a track is audible, including the one fading out during a crossfade.
  bool get playing => !paused || _outgoing != null;

  double get duration => _active.length;

  double get time {
    final deck = _active;
    if (!deck.loaded) return 0;
    if (!_valid(deck)) return _endedSent ? deck.length : 0;
    return _soloud.getPosition(deck.handle!).inMicroseconds / 1e6;
  }

  void seek(double seconds) {
    final deck = _active;
    if (!deck.loaded || duration <= 0) return;
    final target = seconds.clamp(0, math.max(0, duration - 0.05)).toDouble();
    if (!_valid(deck)) {
      // Ended: put the track back, paused, at the new place.
      unawaited(() async {
        deck.handle = await _soloud.play(deck.source!, paused: true, volume: 1);
        _soloud.setRelativePlaySpeed(deck.handle!, _rate);
        _soloud.seek(deck.handle!, Duration(microseconds: (target * 1e6).round()));
        _endedSent = false;
      }());
      return;
    }
    _soloud.seek(deck.handle!, Duration(microseconds: (target * 1e6).round()));
  }

  /// Fades the output to silence, pauses, then puts the volume back for the next play.
  Future<void> fadeOutAndPause(double seconds) async {
    if (playing) {
      _fadingOut = true;
      _soloud.fadeGlobalVolume(1e-5, Duration(milliseconds: (seconds * 1000).round()));
      await Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));
      _fadingOut = false;
    }
    _dropOutgoing();
    pause();
    _soloud.setGlobalVolume(_gain);
  }

  /// Current spectrum as 512 bytes (0..255 per bin), or null while nothing is playing.
  Uint8List? levels() {
    if (!playing) {
      _spectrum.reset();
      return null;
    }
    try {
      _wave.updateSamples();
      final samples = _wave.getAudioData();
      final gain = math.max(1e-5, _soloud.getGlobalVolume());
      return _spectrum.analyse(samples, 1 / (gain * 2));
    } catch (error) {
      if (kDebugMode) debugPrint('levels: $error');
      return null;
    }
  }
}
