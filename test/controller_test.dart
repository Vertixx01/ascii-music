import 'dart:io';

import 'package:ascii_music/app/controller.dart';
import 'package:ascii_music/app/downloads.dart';
import 'package:ascii_music/audio/player.dart';
import 'package:ascii_music/core/settings.dart';
import 'package:ascii_music/ui/keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CredentialStore isolates secrets from SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('creds-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await Store.open();
    final creds = CredentialStore(File(p.join(dir.path, 'credentials.json')));
    store.attachCredentials(creds);

    final settings = store.loadSettings()
      ..theme = 'ice'
      ..listenBrainzToken = 'lb-secret-token'
      ..lastFmKey = 'fm-key';
    store.saveSettings(settings);
    await creds.saveFrom(settings);

    // Public settings stay in prefs without credentials.
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('ascii-music.settings')!;
    expect(raw, contains('"theme":"ice"'));
    expect(raw, isNot(contains('lb-secret-token')));
    expect(raw, isNot(contains('fm-key')));

    final reloaded = store.loadSettings();
    await creds.loadInto(reloaded);
    expect(reloaded.theme, 'ice');
    expect(reloaded.listenBrainzToken, 'lb-secret-token');
    expect(reloaded.lastFmKey, 'fm-key');
  });

  test('previous in shuffle skips tracks removed from the queue and never indexes -1', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final app = AppController(store, Player(0.7), [])..initForTest();
    addTearDown(app.dispose);
    app.settings.shuffle = true;

    await app.addPaths(['/a.mp3', '/b.mp3', '/c.mp3'], play: false);
    expect(app.queue.length, 3);
    await app.playIndex(0, autoplay: false);
    await app.playIndex(1, autoplay: false);
    await app.playIndex(2, autoplay: false);
    expect(app.current, 2);

    // Remove the immediately preceding track ('/b.mp3' at index 1).
    app.removeAt(1);
    expect(app.queue.map((e) => e.path), ['/a.mp3', '/c.mp3']);
    expect(app.current, 1);

    // Pressing previous skips the deleted track and goes back to '/a.mp3'.
    app.previous();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(app.currentItem?.path, '/a.mp3');
  });

  test('addPaths with playExisting jumps to an already queued file', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final app = AppController(store, Player(0.7), [])..initForTest();
    addTearDown(app.dispose);

    await app.addPaths(['/one.mp3', '/two.mp3'], play: false);
    await app.playIndex(0, autoplay: false);
    expect(app.currentItem?.path, '/one.mp3');

    // Re-opening '/two.mp3' jumps playback to it when playExisting is true.
    await app.addPaths(['/two.mp3'], playExisting: true);
    expect(app.currentItem?.path, '/two.mp3');
  });

  test('DownloadTracker reports progress, stopping state, and dismiss', () {
    final tracker = DownloadTracker();
    addTearDown(tracker.dispose);

    final d = tracker.start('alt', 3)!;
    expect(tracker.active, isTrue);
    expect(tracker.start('other', 5), isNull);

    tracker.step('Track 1', ok: true);
    expect(d.done, 1);
    expect(d.fraction, closeTo(1 / 3, 0.001));

    // Dismissing while running enters stopping state without hiding yet.
    tracker.dismiss();
    expect(d.stopping, isTrue);
    expect(tracker.current, isNotNull);

    tracker.finish();
    expect(d.finished, isTrue);
    expect(tracker.active, isFalse);

    // Dismissing after finish clears the bar.
    tracker.dismiss();
    expect(tracker.current, isNull);
  });

  test('refreshPlugins keeps menu and settingsMenu registered and closing on Esc/Tab', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final app = AppController(store, Player(0.7), [])..initForTest();
    addTearDown(app.dispose);

    app.refreshPlugins();

    expect(app.handleKey(const Keypress('Tab')), isTrue);
    expect(app.menu.isOpen, isTrue);
    expect(app.anyPanelOpen, isTrue);

    expect(app.handleKey(const Keypress('Escape')), isTrue);
    expect(app.menu.isOpen, isFalse);
    expect(app.anyPanelOpen, isFalse);

    expect(app.handleKey(const Keypress('Tab')), isTrue);
    expect(app.menu.isOpen, isTrue);
    expect(app.handleKey(const Keypress('Tab')), isTrue);
    expect(app.menu.isOpen, isFalse);

    app.show(app.menu.open);
    expect(app.menu.isOpen, isTrue);
    app.closePanels();
    expect(app.menu.isOpen, isFalse);

    var notified = 0;
    app.addListener(() => notified++);
    app.show(app.menu.open);
    notified = 0;
    app.menu.close();
    expect(app.menu.isOpen, isFalse);
    expect(notified, 1);

    expect(app.handleKey(const Keypress(',')), isTrue);
    expect(app.settingsMenu.isOpen, isTrue);
    expect(app.handleKey(const Keypress('Escape')), isTrue);
    expect(app.settingsMenu.isOpen, isFalse);
  });
}
