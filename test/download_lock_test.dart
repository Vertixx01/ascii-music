import 'dart:io';

import 'package:ascii_music/core/models.dart';
import 'package:ascii_music/services/online.dart' as online;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('the per-file lock releases, so a second fetch of an existing file returns', () async {
    final root = await Directory.systemTemp.createTemp('ascii-music-lock-');
    addTearDown(() => root.delete(recursive: true));
    const track = OnlineTrack(url: 'u', title: 'Dracula', artist: 'Tame Impala', album: '', duration: 0, cover: '', videoId: 'abcdefghijk');
    final dir = Directory(p.join(root.path, 'Mix'))..createSync();
    final file = File(p.join(dir.path, 'Tame Impala - Dracula.mp3'))..writeAsStringSync('x');
    Future<String> fetch() => online.downloadOnline(track, root.path, withLyrics: false, folder: 'Mix').timeout(const Duration(seconds: 5));
    final both = await Future.wait([fetch(), fetch()]);
    expect(both, [file.path, file.path]);
    expect(await fetch(), file.path);
  });
}
