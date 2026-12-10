import 'dart:io';

import 'package:ascii_music/core/models.dart';
import 'package:ascii_music/core/stats.dart';
import 'package:flutter_test/flutter_test.dart';

LibraryTrack track(String name, {int mtime = 0}) => LibraryTrack(path: '/m/$name.mp3', title: name, artist: 'artist $name', duration: 200, mtime: mtime);
QueueItem item(String name) => QueueItem(path: '/m/$name.mp3', title: name, artist: 'artist $name', duration: 200);

void main() {
  test('a play counts at half the track, or four minutes of a long one', () {
    expect(secondsToCount(200), 100);
    expect(secondsToCount(900), 240);
    expect(secondsToCount(0), 240);
  });

  test('plays, skips and months survive a save and load', () async {
    final dir = await Directory.systemTemp.createTemp('stats');
    final file = File('${dir.path}/stats.json');
    final stats = PlayStats(file)
      ..played(item('a'), DateTime(2026, 12, 3))
      ..played(item('a'), DateTime(2026, 11, 30))
      ..skipped(item('b'));
    await stats.save();
    final again = PlayStats(file);
    await again.load();
    expect(again.playsOf('/m/a.mp3'), 2);
    expect(again.tracks['/m/a.mp3']!.months, {'2026-12': 1, '2026-11': 1});
    expect(again.tracks['/m/a.mp3']!.seconds, 200);
    expect(again.tracks['/m/b.mp3']!.skips, 1);
    await dir.delete(recursive: true);
  });

  test('smart lists sort and filter the library by history', () {
    final now = DateTime(2026, 12, 9);
    final stats = PlayStats(File('unused'));
    for (var n = 0; n < 3; n++) {
      stats.played(item('often'), now);
    }
    stats.played(item('once'), now);
    stats.played(item('old'), DateTime(2026, 6, 1));
    final library = [track('often', mtime: 1), track('once', mtime: 3), track('old', mtime: 2), track('new', mtime: 9)];
    final lists = {for (final l in smartLists(library, stats, now: now)) l.name: l.tracks.map((t) => t.title).toList()};
    expect(lists['most played'], ['often', 'once', 'old']);
    expect(lists['recently added'], ['new', 'once', 'old', 'often']);
    expect(lists['never played'], ['new']);
    expect(lists['not heard in a while'], ['old']);
  });

  test('the recap adds up one month', () {
    final stats = PlayStats(File('unused'));
    for (var n = 0; n < 4; n++) {
      stats.played(item('top'), DateTime(2026, 12, 2));
    }
    stats.played(item('next'), DateTime(2026, 12, 5));
    stats.played(item('last month'), DateTime(2026, 11, 5));
    final recap = recapFor(stats, '2026-12')!;
    expect(recap.plays, 5);
    expect(recap.minutes, 17); // five plays of 200 s
    expect(recap.top.map((r) => r.$2), ['top', 'next']);
    expect(recap.topArtist, 'artist top');
    expect(recapFor(stats, '2026-10'), isNull);
  });
}
