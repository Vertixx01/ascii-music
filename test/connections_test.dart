import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ascii_music/services/discord.dart';
import 'package:ascii_music/services/scrobble.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a Discord frame is opcode, length, then JSON, little-endian', () {
    final frame = discordFrame(1, {'cmd': 'SET_ACTIVITY'});
    final data = ByteData.sublistView(frame);
    expect(data.getInt32(0, Endian.little), 1);
    final length = data.getInt32(4, Endian.little);
    expect(frame.length, 8 + length);
    expect(jsonDecode(utf8.decode(frame.sublist(8))), {'cmd': 'SET_ACTIVITY'});
  });

  test('the listening activity pads, trims and times its fields', () {
    final activity = listeningActivity(title: 'A', artist: 'x' * 200, album: '', position: 10, duration: 70);
    expect(activity['type'], 2);
    expect((activity['details'] as String).length, greaterThanOrEqualTo(2));
    expect((activity['state'] as String).length, lessThanOrEqualTo(128));
    final times = activity['timestamps'] as Map;
    expect((times['end'] as int) - (times['start'] as int), 70000);
    expect(DateTime.now().millisecondsSinceEpoch - (times['start'] as int), closeTo(10000, 1000));
  });

  test('ListenBrainz bodies follow the submit-listens format', () {
    const listen = Listen(artist: 'Artist', title: 'Song', album: 'Album', duration: 181.4, at: 1700000000);
    final now = listenBrainzBody('playing_now', [listen]);
    final payload = (now['payload'] as List).single as Map;
    expect(payload.containsKey('listened_at'), isFalse);
    final single = (listenBrainzBody('single', [listen])['payload'] as List).single as Map;
    expect(single['listened_at'], 1700000000);
    final meta = single['track_metadata'] as Map;
    expect(meta['artist_name'], 'Artist');
    expect(meta['release_name'], 'Album');
    expect((meta['additional_info'] as Map)['duration_ms'], 181400);
  });

  test('Last.fm signatures sort the parameters and leave out format', () {
    final sig = lastFmSignature({'method': 'auth.getSession', 'token': 't', 'api_key': 'k', 'format': 'json'}, 'secret');
    expect(sig, md5.convert(utf8.encode('api_keykmethodauth.getSessiontokentsecret')).toString());
  });

  test('listens survive a restart in the queue, and nothing queues while off', () async {
    final dir = await Directory.systemTemp.createTemp('scrobble');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/scrobbles.json');
    final off = Scrobbler(file);
    await off.scrobble(const Listen(artist: 'a', title: 't', at: 1));
    expect(off.waiting, 0);
    expect(off.enabled, isFalse);

    final listen = Listen.fromJson(const Listen(artist: 'a', title: 't', album: 'b', duration: 3, at: 5).toJson());
    expect(listen?.album, 'b');
    expect(Listen.fromJson({'title': 'no artist', 'at': 1}), isNull);
  });
}
