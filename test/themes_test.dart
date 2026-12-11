import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:ascii_music/core/theme_pack.dart';
import 'package:ascii_music/services/marketplace.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _valid() => jsonDecode(File('marketplace/examples/lantern/$themeFileName').readAsStringSync()) as Map<String, Object?>;

String _with(void Function(Map<String, Object?> json) change) {
  final json = _valid();
  change(json);
  return jsonEncode(json);
}

void expectRefused(String text, String reason) => expect(() => ThemePack.parse(text), throwsA(isA<ThemeError>().having((e) => e.reason, 'reason', contains(reason))));

void main() {
  test('both example themes are valid', () {
    for (final name in ['lantern', 'deep-sea']) {
      final pack = ThemePack.parse(File('marketplace/examples/$name/$themeFileName').readAsStringSync());
      expect(pack.id, name);
    }
    final deep = ThemePack.parse(File('marketplace/examples/deep-sea/$themeFileName').readAsStringSync());
    expect(deep.tint, [0x5f, 0xe0, 0xd0]);
    expect(deep.borders, 'double');
  });

  test('the featured index lists both examples and parses', () {
    final index = MarketIndex.parse(File('marketplace/index.json').readAsStringSync());
    expect(index.featured.map((source) => source.path), ['marketplace/examples/lantern', 'marketplace/examples/deep-sea']);
    expect(index.featured.first.raw(themeFileName).toString(), 'https://raw.githubusercontent.com/Vertixx01/ascii-music/HEAD/marketplace/examples/lantern/$themeFileName');
  });

  test('low contrast is refused with the ratio', () {
    expectRefused(_with((json) => (json['colors'] as Map)['fg'] = '#2a2018'), 'contrast');
  });

  test('malformed fields are refused with a reason', () {
    expectRefused('{not json', 'not valid JSON');
    expectRefused(_with((json) => json['schema'] = 2), 'schema');
    expectRefused(_with((json) => json['id'] = 'Bad Id'), '"id"');
    expectRefused(_with((json) => json['id'] = 'amber'), 'built-in');
    expectRefused(_with((json) => (json['colors'] as Map)['bg'] = 'red'), 'hex colour');
    expectRefused(_with((json) => (json['colors'] as Map).remove('accent')), 'missing');
    expectRefused(_with((json) => (json['art'] as Map)['ramp'] = ' ab=='), 'cannot draw');
    expectRefused(_with((json) => (json['art'] as Map)['ramp'] = 'abcd'), 'start with a space');
    expectRefused(_with((json) => (json['art'] as Map)['ramp'] = ' aab'), 'twice');
    expectRefused(_with((json) => json['borders'] = 'dotted'), 'borders');
    expectRefused(_with((json) => json['preview'] = '../secret.png'), 'preview');
    expectRefused(_with((json) => json['name'] = 'x' * 41), 'longer than');
    expectRefused(_with((json) => json['description'] = 'line\u0007bell'), 'control');
    expectRefused('{"schema":1,"pad":"${'x' * 70000}"}', '64 KB');
  });

  test('contrast follows WCAG', () {
    expect(contrast(const Color(0xffffffff), const Color(0xff000000)), closeTo(21, 0.01));
    expect(contrast(const Color(0xff777777), const Color(0xffffffff)), closeTo(4.48, 0.02));
  });

  test('previews must be PNG or JPEG and small', () {
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0]);
    expect(validPreview(png), isTrue);
    expect(validPreview(Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 0, 0, 0, 0])), isTrue);
    expect(validPreview(Uint8List.fromList(utf8.encode('<svg onload=x>'))), isFalse);
    expect(validPreview(Uint8List(maxPreviewBytes + 1)..setAll(0, png)), isFalse);
  });

  test('sources refuse paths that climb out of a repository', () {
    expect(ThemeSource.fromJson('someone/themes'), isNotNull);
    expect(ThemeSource.fromJson({'repo': 'a/b', 'path': '../c'}), isNull);
    expect(ThemeSource.fromJson('a/b/c'), isNull);
    expect(ThemeSource.fromJson('https://evil.example/x'), isNull);
    final index = MarketIndex.parse('{"featured":[],"blocklist":["Bad/Repo"]}');
    expect(index.blocks(const ThemeSource('bad/repo')), isTrue);
  });

  test('versions compare by number', () {
    expect(newerVersion('1.10.0', '1.9.3'), isTrue);
    expect(newerVersion('1.0', '1.0.0'), isFalse);
    expect(newerVersion('0.9', '1.0'), isFalse);
  });

  test('install, reload and uninstall round-trip through the store', () async {
    final dir = await Directory.systemTemp.createTemp('themes');
    addTearDown(() async {
      ThemeRegistry.setInstalled([]);
      await dir.delete(recursive: true);
    });
    final store = ThemeStore(Directory('${dir.path}/themes'));
    final pack = await store.importFile('marketplace/examples/deep-sea/$themeFileName');
    expect(ThemeRegistry.has('deep-sea'), isTrue);
    expect(ThemeRegistry.byId('deep-sea').colors.accent, pack.colors.accent);
    await ThemeStore(store.dir).load();
    expect(ThemeRegistry.installed.single.id, 'deep-sea');
    await store.uninstall('deep-sea');
    expect(ThemeRegistry.has('deep-sea'), isFalse);
    expect(ThemeRegistry.byId('deep-sea').id, 'cover');
  });
}
