import 'package:ascii_music/core/models.dart';
import 'package:ascii_music/core/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('step wraps both ways', () {
    expect(step([1, 2, 3], 3, 1), 1);
    expect(step([1, 2, 3], 1, -1), 3);
    expect(step(['a', 'b'], 'zzz', 1), isIn(['a', 'b']));
  });

  test('settings, session, playlists and volume survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    var store = await Store.open();
    final settings = store.loadSettings()
      ..visual = 'rain'
      ..theme = 'ice'
      ..fontPx = 12
      ..eqGains = [1, 2, 3, 4, 5, 6, 7, 8]
      ..lyricOffset = -1.3;
    store.saveSettings(settings);
    store.saveSession([QueueItem(path: '/a.mp3', title: 'A', duration: 12)], 0, 4.5);
    store.savePlaylists({'mine': [QueueItem(path: '/b.flac', title: 'B')]});
    store.saveVolume(0.25);

    store = await Store.open();
    final back = store.loadSettings();
    expect(back.visual, 'rain');
    expect(back.theme, 'ice');
    expect(back.fontPx, 12);
    expect(back.eqGains, [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(back.lyricOffset, -1.3);
    final session = store.loadSession();
    expect(session.queue.single.title, 'A');
    expect(session.current, 0);
    expect(session.position, 4.5);
    expect(store.loadPlaylists()['mine']!.single.path, '/b.flac');
    expect(store.loadVolume(), 0.25);
  });

  test('broken or hostile saved data falls back to defaults', () async {
    SharedPreferences.setMockInitialValues({
      'ascii-music.settings': '{"visual":"nope","fontPx":999,"eqGains":[100,"x"],"lyricOffset":1e9,"shuffle":"yes"}',
      'ascii-music.session': '{"queue":[{"path":5},{"path":"/ok.mp3","title":"ok"}],"current":7,"position":-3}',
      'ascii-music.playlists': 'not json',
    });
    final store = await Store.open();
    final settings = store.loadSettings();
    expect(settings.visual, 'radial');
    expect(settings.fontPx, 9);
    expect(settings.eqGains.first, eqMaxDb);
    expect(settings.eqGains[1], 0);
    expect(settings.lyricOffset, 0);
    expect(settings.shuffle, isFalse);
    final session = store.loadSession();
    expect(session.queue.map((item) => item.path), ['/ok.mp3']);
    expect(session.current, -1);
    expect(session.position, 0);
    expect(store.loadPlaylists(), isEmpty);
  });
}
