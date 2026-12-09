import 'dart:io';

import 'package:ascii_music/core/models.dart';
import 'package:ascii_music/services/files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('ascii-music-test-'));
  tearDown(() => dir.delete(recursive: true));

  test('m3u round trip keeps titles, artists, lengths and relative paths', () async {
    final song = File(p.join(dir.path, 'song.mp3'))..writeAsBytesSync([0]);
    final other = File(p.join(dir.path, 'sub', 'two.flac'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([0]);
    final text = m3uText([
      QueueItem(path: song.path, title: 'Title - with dash', artist: 'Band', duration: 61.4),
      QueueItem(path: other.path, title: 'Two'),
      QueueItem(path: p.join(dir.path, 'notes.txt'), title: 'not audio'),
    ], dir.path);
    expect(text, contains('#EXTINF:61,Band - Title - with dash\nsong.mp3'));
    expect(text, isNot(contains('notes.txt')));
    final list = File(p.join(dir.path, 'mine.m3u'))..writeAsStringSync('﻿$text\nhttp://stream.example/x.mp3\nmissing.mp3\n');
    final read = await readM3u(list.path);
    expect(read.name, 'mine');
    expect(read.entries.map((entry) => entry.path), [song.path, other.path]);
    expect(read.entries.first.title, 'Title - with dash');
    expect(read.entries.first.artist, 'Band');
    expect(read.entries.first.duration, 61);
  });

  test('fileSafe strips what no file system allows', () {
    expect(fileSafe('a/b\\c:d*e?"f"<g>|h', 'x'), 'a_b_c_d_e__f__g__h');
    expect(fileSafe('  ...  ', 'fallback'), 'fallback');
    expect(fileSafe('CON.', 'x'), 'CON_');
  });

  test('folders expand to audio files in natural order', () async {
    for (final name in ['10.mp3', '2.mp3', '1.mp3', 'cover.jpg', 'deep/a/3.ogg']) {
      File(p.join(dir.path, name))
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
    }
    final found = await expandPaths([dir.path]);
    expect(found.map(p.basename), ['1.mp3', '2.mp3', '10.mp3', '3.ogg']);
    expect(isAudio('x.M4A'), isTrue);
    expect(isAudio('x.txt'), isFalse);
  });
}
