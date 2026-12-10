import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';

/// What the system's media controls can ask the app to do.
class MediaCommands {
  const MediaCommands({required this.play, required this.pause, required this.next, required this.previous, required this.seek, required this.playing});
  final void Function() play;
  final void Function() pause;
  final void Function() next;
  final void Function() previous;
  final void Function(double seconds) seek;

  /// Whether something is playing now.
  final bool Function() playing;
}

/// The track and play state as the operating system shows them: the Windows media overlay,
/// macOS Now Playing, MPRIS on Linux, the notification and lock screen on Android and iOS.
/// Media keys and those controls come back through [MediaCommands].
class MediaSession {
  MediaSession._(this._handler, this._audio);

  final _Handler _handler;

  /// The phone's audio focus (Android and iOS only): calls, other apps, unplugged headphones.
  final AudioSession? _audio;
  String _itemId = '';
  bool _playing = false;
  double _position = -1;
  double _rate = 1;
  bool _hasNext = false;
  DateTime _reportedAt = DateTime.now();

  /// Starts the session; null where the platform has none or it fails to start.
  static Future<MediaSession?> start(MediaCommands commands) async {
    try {
      final audio = Platform.isAndroid || Platform.isIOS ? await _phoneAudio(commands) : null;
      final handler = await AudioService.init(
        builder: () => _Handler(commands),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'media.vertixx.ascii_music.playback',
          androidNotificationChannelName: 'Playback',
          androidNotificationIcon: 'drawable/ic_notification',
          androidStopForegroundOnPause: true,
        ),
      );
      return MediaSession._(handler, audio);
    } catch (error) {
      debugPrint('media session unavailable: $error');
      return null;
    }
  }

  /// Steps aside for calls and other apps' sound, picking up again afterwards, and stops rather
  /// than play out loud when headphones are pulled out.
  static Future<AudioSession?> _phoneAudio(MediaCommands commands) async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      var resume = false;
      session.interruptionEventStream.listen((event) {
        if (event.begin) {
          if (event.type != AudioInterruptionType.duck && commands.playing()) {
            resume = true;
            commands.pause();
          }
        } else if (resume) {
          resume = false;
          if (event.type == AudioInterruptionType.pause && !commands.playing()) commands.play();
        }
      });
      session.becomingNoisyEventStream.listen((_) {
        if (commands.playing()) commands.pause();
      });
      return session;
    } catch (error) {
      debugPrint('audio session unavailable: $error');
      return null;
    }
  }

  /// Shows [info] as the current track. The cover is written to a temporary file, since the
  /// system controls load artwork from a path.
  Future<void> setTrack(TrackInfo info, {required double duration}) async {
    final id = info.path;
    _itemId = id;
    Uri? art;
    final cover = info.cover;
    if (cover != null) {
      try {
        final dir = Directory(p.join(Directory.systemTemp.path, 'ascii-music-covers'));
        await dir.create(recursive: true);
        final ext = cover.mime.contains('png') ? 'png' : 'jpg';
        final file = File(p.join(dir.path, '${md5.convert(cover.bytes)}.$ext'));
        if (!await file.exists()) {
          await file.writeAsBytes(cover.bytes);
          unawaited(_trimCovers(dir, keep: file.path));
        }
        art = file.uri;
      } catch (_) {
        art = null;
      }
    }
    if (_itemId != id) return; // another track came in while the cover was written
    _handler.mediaItem.add(MediaItem(
      id: id,
      title: info.title,
      artist: info.artist.isEmpty ? null : info.artist,
      album: info.album.isEmpty ? null : info.album,
      duration: duration > 0 ? Duration(milliseconds: (duration * 1000).round()) : null,
      artUri: art,
    ));
  }

  static Future<void> _trimCovers(Directory dir, {required String keep}) async {
    try {
      final files = await dir.list().where((e) => e is File).cast<File>().toList();
      if (files.length <= 24) return;
      final dated = [for (final f in files) (f, (await f.stat()).modified)]..sort((a, b) => b.$2.compareTo(a.$2));
      for (final (f, _) in dated.skip(24)) {
        if (f.path != keep) await f.delete().catchError((_) => f);
      }
    } catch (_) {}
  }

  /// Reports play state and position. Cheap to call often: it only publishes when something
  /// changed, or when the position moved other than by playing on (a seek).
  void setState({required bool playing, required double position, required bool hasNext, required double rate}) {
    final now = DateTime.now();
    // Where the system thinks playback is, counting on from the last report.
    final elapsed = now.difference(_reportedAt).inMilliseconds / 1000;
    final expected = _position + (_playing ? elapsed * _rate : 0);
    final jumped = _position < 0 || (position - expected).abs() > 1;
    if (playing == _playing && rate == _rate && hasNext == _hasNext && !jumped) return;
    if (playing && !_playing) unawaited(_audio?.setActive(true));
    _playing = playing;
    _position = position;
    _rate = rate;
    _hasNext = hasNext;
    _reportedAt = now;
    _handler.playbackState.add(PlaybackState(
      controls: [MediaControl.skipToPrevious, playing ? MediaControl.pause : MediaControl.play, if (hasNext) MediaControl.skipToNext],
      systemActions: const {MediaAction.seek, MediaAction.playPause},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: AudioProcessingState.ready,
      playing: playing,
      updatePosition: Duration(milliseconds: (position * 1000).round()),
      speed: rate,
    ));
  }

  /// Nothing is loaded: take the track off the system controls.
  void clear() {
    if (_itemId.isEmpty && _position < 0) return;
    _itemId = '';
    _playing = false;
    _position = -1;
    _handler.playbackState.add(PlaybackState(processingState: AudioProcessingState.idle));
  }
}

class _Handler extends BaseAudioHandler with SeekHandler {
  _Handler(this._commands);
  final MediaCommands _commands;

  @override
  Future<void> play() async => _commands.play();

  @override
  Future<void> pause() async => _commands.pause();

  @override
  Future<void> skipToNext() async => _commands.next();

  @override
  Future<void> skipToPrevious() async => _commands.previous();

  @override
  Future<void> seek(Duration position) async => _commands.seek(position.inMilliseconds / 1000);

  @override
  Future<void> stop() async => _commands.pause();
}
