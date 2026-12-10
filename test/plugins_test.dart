import 'dart:convert';
import 'dart:io';

import 'package:ascii_music/core/plugin_pack.dart';
import 'package:ascii_music/services/marketplace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Map<String, Object?> _valid() =>
    jsonDecode(File('marketplace/plugins/spotify/$pluginFileName').readAsStringSync()) as Map<String, Object?>;

String _with(void Function(Map<String, Object?> json) change) {
  final json = _valid();
  change(json);
  return jsonEncode(json);
}

void expectRefused(String text, String reason) =>
    expect(() => PluginPack.parse(text), throwsA(isA<PluginError>().having((e) => e.reason, 'reason', contains(reason))));

void main() {
  test('official Spotify plugin manifest and index entry are valid', () {
    final pack = PluginPack.parse(File('marketplace/plugins/spotify/$pluginFileName').readAsStringSync());
    expect(pack.id, 'spotify-library');
    expect(pack.kind, 'spotify');
    expect(pack.capabilities, containsAll(['spotify-webview-auth', 'spotify-playlists']));

    final index = MarketIndex.parse(File('marketplace/index.json').readAsStringSync());
    expect(index.plugins.map((s) => s.path), ['marketplace/plugins/spotify']);
  });

  test('malformed plugin manifests are refused with clear reasons', () {
    expectRefused('{not json', 'not valid JSON');
    expectRefused(_with((j) => j['schema'] = 2), 'schema');
    expectRefused(_with((j) => j['id'] = 'Bad Id'), '"id"');
    expectRefused(_with((j) => j['kind'] = 'native-exe'), 'kind');
    expectRefused(_with((j) => j['capabilities'] = ['arbitrary-shell']), 'Unknown capability');
    expectRefused(_with((j) => j['capabilities'] = <String>[]), 'empty');
    expectRefused(_with((j) => j['loginUrl'] = 'http://accounts.spotify.com/login'), 'https://');
    expectRefused(_with((j) => j['loginUrl'] = 'https://evil.example/login'), 'not allowed');
    expectRefused(_with((j) => j['description'] = 'bad\u0007char'), 'control');
    expectRefused('{"schema":1,"pad":"${'x' * 70000}"}', '64 KB');
  });

  test('PluginStore install, enable/disable, update preservation and uninstall round-trip', () async {
    final dir = await Directory.systemTemp.createTemp('plugins-test-');
    addTearDown(() async {
      PluginRegistry.setInstalled([]);
      await dir.delete(recursive: true);
    });
    final store = PluginStore(Directory(p.join(dir.path, 'plugins')));
    final manifest = File('marketplace/plugins/spotify/$pluginFileName').readAsStringSync();

    final pack = await store.install(manifest, source: const ThemeSource(indexRepo, 'marketplace/plugins/spotify'));
    expect(PluginRegistry.has(pack.id), isTrue);
    expect(PluginRegistry.isEnabled(pack.id), isTrue);
    expect(PluginRegistry.activeForCapability('spotify-playlists')?.id, pack.id);

    // Disable and save a session file inside the plugin directory.
    await store.setEnabled(pack.id, false);
    expect(PluginRegistry.isEnabled(pack.id), isFalse);
    expect(PluginRegistry.activeForCapability('spotify-playlists'), isNull);
    final sessionFile = File(p.join(store.folderOf(pack.id).path, 'session.json'));
    await sessionFile.writeAsString('{"accessToken":"tok"}');

    // Re-installing (updating) preserves both disabled state and session.json.
    await store.install(_with((j) => j['version'] = '1.1.0'));
    expect(PluginRegistry.byId(pack.id)?.version, '1.1.0');
    expect(PluginRegistry.isEnabled(pack.id), isFalse);
    expect(await sessionFile.readAsString(), '{"accessToken":"tok"}');

    // Reload from disk.
    await PluginStore(store.dir).load();
    expect(PluginRegistry.byId(pack.id)?.version, '1.1.0');
    expect(PluginRegistry.isEnabled(pack.id), isFalse);

    await store.uninstall(pack.id);
    expect(PluginRegistry.has(pack.id), isFalse);
  });
}
