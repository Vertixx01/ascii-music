import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import 'paths.dart';
import 'tools.dart';

const _fps = 30;

// Small and few-coloured on purpose: moving glyphs compress badly, and a GIF is for sharing.
const gifFilters = 'fps=12,scale=420:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5';

/// Records the art, with the music that is playing, as a short WebM clip. ffmpeg encodes it: the
/// frames are piped in as they are drawn, and the sound is read from the track itself.
class Recorder {
  Process? _process;
  Timer? _timer;
  Timer? _limit;
  DateTime _startedAt = DateTime.now();
  Completer<String>? _done;
  bool _busy = false;
  int _written = 0;
  List<int>? _lastFrame;
  double _ratio = 1;
  int _width = 0;
  int _height = 0;
  String _out = '';
  final _errors = StringBuffer();

  bool get active => _process != null;

  /// Seconds recorded so far.
  double get elapsed => active ? DateTime.now().difference(_startedAt).inMilliseconds / 1000 : 0;

  /// Resolves with the path of the clip once [seconds] have passed or [stop] is called.
  Future<String> start({
    required RenderRepaintBoundary boundary,
    required double seconds,
    required String audioFile,
    required double audioStart,
    required double rate,
    double pixelRatio = 1,
  }) async {
    final ffmpeg = await toolPath(ToolName.ffmpeg);
    if (ffmpeg == null) throw const FriendlyError('ffmpeg was not found.', code: 'MISSING');
    // Even sizes: the video codec works in 2x2 blocks.
    // The art's own resolution, as the screen shows it, up to a 1920-wide frame.
    _ratio = pixelRatio.clamp(0.25, 1920 / boundary.size.width.clamp(1, double.infinity)).toDouble();
    _width = (boundary.size.width * _ratio).floor() & ~1;
    _height = (boundary.size.height * _ratio).floor() & ~1;
    if (_width < 2 || _height < 2) throw const FriendlyError('The window is too small to record.');
    final dir = await Directory(await tempDir()).createTemp('ascii-music-clip-');
    _out = p.join(dir.path, 'clip.webm');
    _errors.clear();
    _written = 0;
    _lastFrame = null;
    final process = await Process.start(ffmpeg, [
      '-y', '-loglevel', 'error',
      '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', '${_width}x$_height', '-r', '$_fps', '-i', 'pipe:0',
      '-ss', audioStart.toStringAsFixed(3), '-t', (seconds * rate).toStringAsFixed(3), '-i', audioFile,
      '-map', '0:v', '-map', '1:a?',
      if (rate != 1) ...['-af', 'atempo=$rate'],
      '-c:v', 'libvpx-vp9', '-b:v', '6M', '-deadline', 'realtime', '-cpu-used', '8', '-pix_fmt', 'yuv420p',
      '-c:a', 'libopus', '-b:a', '160k',
      '-shortest', _out,
    ]);
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(_errors.write);
    unawaited(process.stdout.drain<void>());
    _process = process;
    _startedAt = DateTime.now();
    final done = _done = Completer<String>();
    _timer = Timer.periodic(const Duration(milliseconds: 1000 ~/ _fps), (_) => _capture(boundary));
    _limit = Timer(Duration(milliseconds: (seconds * 1000).round()), stop);
    return done.future;
  }

  Future<void> _capture(RenderRepaintBoundary boundary) async {
    final process = _process;
    if (_busy || process == null || !boundary.attached) return;
    _busy = true;
    try {
      final image = await boundary.toImage(pixelRatio: _ratio);
      List<int>? frame;
      if (image.width >= _width && image.height >= _height) {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data != null) {
          final bytes = data.buffer.asUint8List();
          if (image.width == _width && image.height == _height) {
            frame = bytes;
          } else {
            // Resized while recording: keep the top-left of the first size.
            final cropped = Uint8List(_width * _height * 4);
            for (var y = 0; y < _height; y++) {
              cropped.setRange(y * _width * 4, (y + 1) * _width * 4, bytes, y * image.width * 4);
            }
            frame = cropped;
          }
        }
      }
      image.dispose();
      frame ??= _lastFrame;
      if (frame == null || _process != process) return;
      _lastFrame = frame;
      // Frames are placed by the clock, so a slow capture repeats a frame instead of drifting.
      final due = (elapsed * _fps).floor() + 1;
      while (_written < due) {
        if (_process != process) return;
        process.stdin.add(frame);
        _written++;
      }
      if (_process == process) await process.stdin.flush();
    } catch (_) {
      // A missed frame is repeated by the next one.
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _timer?.cancel();
    _limit?.cancel();
    final process = _process;
    _process = null;
    if (process != null) {
      process.kill();
      if (_done != null && !_done!.isCompleted) {
        _done!.completeError(const FriendlyError('Recording cancelled.'));
      }
    }
  }

  void stop() {
    final process = _process;
    if (process == null) return;
    _timer?.cancel();
    _limit?.cancel();
    _process = null;
    unawaited(() async {
      try {
        while (_busy) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await process.stdin.close();
        final code = await process.exitCode.timeout(const Duration(minutes: 2));
        if (code != 0 || !await File(_out).exists()) {
          final lines = _errors.toString().trim().split('\n');
          throw FriendlyError(lines.last.isEmpty ? 'The recording failed.' : lines.last);
        }
        _done?.complete(_out);
      } catch (error) {
        _done?.completeError(error is FriendlyError ? error : const FriendlyError('The recording failed.'));
      }
    }());
  }
}
