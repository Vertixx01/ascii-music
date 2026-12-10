import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'win_pipe.dart';

/// One message to or from the Discord client: a little-endian opcode and length, then JSON.
Uint8List discordFrame(int opcode, Map<String, Object?> body) {
  final json = utf8.encode(jsonEncode(body));
  final out = ByteData(8 + json.length)
    ..setInt32(0, opcode, Endian.little)
    ..setInt32(4, json.length, Endian.little);
  final bytes = out.buffer.asUint8List()..setRange(8, 8 + json.length, json);
  return bytes;
}

/// The activity Discord shows as "Listening to …". Discord asks for 2–128 characters per field.
Map<String, Object?> listeningActivity({required String title, required String artist, required String album, double position = 0, double duration = 0}) {
  String fit(String text) => text.length < 2 ? '$text  ' : (text.length > 128 ? '${text.substring(0, 127)}…' : text);
  final now = DateTime.now().millisecondsSinceEpoch;
  final start = now - (position * 1000).round();
  return {
    'type': 2,
    'details': fit(title),
    if (artist.isNotEmpty) 'state': fit(artist),
    'timestamps': {
      'start': start,
      if (duration > 0) 'end': start + (duration * 1000).round(),
    },
    'assets': {'large_text': fit(album.isNotEmpty ? album : 'ascii-music')},
  };
}

/// The local Discord client, reached over its IPC pipe (Windows) or socket (macOS, Linux).
/// Nothing goes over the network from here: Discord itself shows the status to friends.
class DiscordPresence {
  DiscordPresence(this.appId);
  final String appId;

  _Pipe? _pipe;
  Future<void> _chain = Future.value();
  int _nonce = 0;

  /// Shows [activity], or clears the status when it is null. Calls run one after another; a
  /// Discord that isn't running is tried again on the next call.
  Future<void> set(Map<String, Object?>? activity) {
    final run = _chain.then((_) => _send(activity));
    _chain = run.catchError((_) {});
    return _chain;
  }

  Future<void> _send(Map<String, Object?>? activity) async {
    var pipe = _pipe;
    if (pipe == null) {
      pipe = await _Pipe.connect();
      if (pipe == null) return; // Discord isn't running.
      try {
        await pipe.write(discordFrame(0, {'v': 1, 'client_id': appId}));
        final ready = await pipe.read().timeout(const Duration(seconds: 3));
        if (ready == null || ready['evt'] != 'READY') throw const FormatException('no READY');
      } catch (_) {
        await pipe.close();
        return;
      }
      _pipe = pipe;
    }
    try {
      await pipe.write(discordFrame(1, {
        'cmd': 'SET_ACTIVITY',
        'args': {'pid': pid, 'activity': activity},
        'nonce': '${++_nonce}',
      }));
      await pipe.read().timeout(const Duration(seconds: 3));
    } catch (_) {
      _pipe = null;
      await pipe.close();
    }
  }

  Future<void> close() async {
    final pipe = _pipe;
    _pipe = null;
    if (pipe == null) return;
    try {
      await pipe.write(discordFrame(2, {}));
    } catch (_) {}
    await pipe.close();
  }
}

/// A connection that reads one reply after each write; Discord answers every command.
abstract class _Pipe {
  Future<void> write(Uint8List bytes);
  Future<Map<String, Object?>?> read();
  Future<void> close();

  static Future<_Pipe?> connect() async {
    for (var n = 0; n < 10; n++) {
      try {
        if (Platform.isWindows) {
          final pipe = WinPipe.open('discord-ipc-$n');
          if (pipe != null) return _WindowsPipe(pipe);
          continue;
        }
        final dirs = [
          for (final name in ['XDG_RUNTIME_DIR', 'TMPDIR', 'TMP', 'TEMP']) ?Platform.environment[name],
          '/tmp',
        ];
        for (final dir in dirs) {
          // Flatpak and Snap builds of Discord put the socket in a folder of their own.
          for (final sub in ['', 'app/com.discordapp.Discord', 'snap.discord']) {
            final path = p.join(dir, sub, 'discord-ipc-$n');
            if (FileSystemEntity.typeSync(path) != FileSystemEntityType.unixDomainSock) continue;
            final socket = await Socket.connect(InternetAddress(path, type: InternetAddressType.unix), 0);
            return _SocketPipe(socket);
          }
        }
      } catch (_) {
        // Not this one.
      }
    }
    return null;
  }
}

Map<String, Object?>? _decode(List<int> body) {
  final value = jsonDecode(utf8.decode(body, allowMalformed: true));
  return value is Map<String, Object?> ? value : null;
}

class _WindowsPipe implements _Pipe {
  _WindowsPipe(this._pipe);
  final WinPipe _pipe;

  @override
  Future<void> write(Uint8List bytes) async => _pipe.write(bytes);

  @override
  Future<Map<String, Object?>?> read() async {
    // Wait for a whole header, then a whole body, without blocking the app on ReadFile.
    Future<bool> waitFor(int bytes) async {
      while (true) {
        final ready = _pipe.available();
        if (ready < 0) return false;
        if (ready >= bytes) return true;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    if (!await waitFor(8)) return null;
    final head = _pipe.read(8);
    final length = ByteData.sublistView(head).getInt32(4, Endian.little);
    if (length <= 0 || length > 1024 * 1024) return null;
    if (!await waitFor(length)) return null;
    return _decode(_pipe.read(length));
  }

  @override
  Future<void> close() async => _pipe.close();
}

class _SocketPipe implements _Pipe {
  _SocketPipe(this._socket) {
    _socket.listen(_buffer.addAll, onDone: () => _closed = true, onError: (_) => _closed = true);
  }
  final Socket _socket;
  final _buffer = <int>[];
  bool _closed = false;

  @override
  Future<void> write(Uint8List bytes) async {
    _socket.add(bytes);
    await _socket.flush();
  }

  @override
  Future<Map<String, Object?>?> read() async {
    while (true) {
      if (_buffer.length >= 8) {
        final length = ByteData.sublistView(Uint8List.fromList(_buffer.sublist(0, 8))).getInt32(4, Endian.little);
        if (length <= 0 || length > 1024 * 1024) return null;
        if (_buffer.length >= 8 + length) {
          final body = _buffer.sublist(8, 8 + length);
          _buffer.removeRange(0, 8 + length);
          return _decode(body);
        }
      }
      if (_closed) return null;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  @override
  Future<void> close() async {
    try {
      await _socket.close();
    } catch (_) {}
  }
}
