import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/plugin_pack.dart';
import '../core/theme_pack.dart';

/// The repository whose `marketplace/index.json` lists featured themes, plugins, and blocked repositories.
const indexRepo = 'Vertixx01/ascii-music';
const _indexPath = 'marketplace/index.json';
const cacheFor = Duration(hours: 1);
const _headers = {'User-Agent': 'ascii-music', 'Accept': 'application/vnd.github+json'};

/// Where a theme or plugin lives on GitHub: a repository and the folder holding its manifest.
class ThemeSource {
  const ThemeSource(this.repo, [this.path = '']);
  final String repo;
  final String path;

  static final _repo = RegExp(r'^[A-Za-z0-9_.-]{1,39}/[A-Za-z0-9_.-]{1,100}$');
  static final _path = RegExp(r'^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$');

  static ThemeSource? fromJson(Object? raw) {
    final String repo;
    var path = '';
    if (raw is String) {
      repo = raw;
    } else if (raw is Map && raw['repo'] is String) {
      repo = raw['repo'] as String;
      path = raw['path'] is String ? raw['path'] as String : '';
    } else {
      return null;
    }
    if (!_repo.hasMatch(repo) || repo.contains('..')) return null;
    if (path.isNotEmpty && (!_path.hasMatch(path) || path.split('/').any((part) => part == '..' || part == '.'))) return null;
    return ThemeSource(repo, path);
  }

  Map<String, String> toJson() => {'repo': repo, if (path.isNotEmpty) 'path': path};

  /// A raw file next to the manifest, on the default branch.
  Uri raw(String file) => Uri.parse('https://raw.githubusercontent.com/$repo/HEAD/${path.isEmpty ? '' : '$path/'}$file');

  Uri get page => Uri.parse('https://github.com/$repo${path.isEmpty ? '' : '/tree/HEAD/$path'}');

  String get key => path.isEmpty ? repo.toLowerCase() : '${repo.toLowerCase()}/$path';
}

/// The featured lists and the blocklist from [indexRepo].
class MarketIndex {
  const MarketIndex(this.featured, this.blocked, [this.plugins = const []]);
  final List<ThemeSource> featured;
  final List<ThemeSource> plugins;
  final Set<String> blocked;

  static MarketIndex parse(String text) {
    final raw = jsonDecode(text);
    if (raw is! Map) return const MarketIndex([], {});
    List<ThemeSource> sources(String key) =>
        raw[key] is List ? (raw[key] as List).map(ThemeSource.fromJson).whereType<ThemeSource>().toList() : <ThemeSource>[];
    final blocked = raw['blocklist'] is List ? (raw['blocklist'] as List).whereType<String>().map((repo) => repo.toLowerCase()).toSet() : <String>{};
    return MarketIndex(sources('featured'), blocked, sources('plugins'));
  }

  bool blocks(ThemeSource source) => blocked.contains(source.repo.toLowerCase()) || blocked.contains(source.key);
}

/// One theme found in the marketplace.
class Listing {
  Listing({required this.source, required this.pack, required this.manifest, this.stars = 0, this.featured = false});
  final ThemeSource source;
  final ThemePack pack;

  /// The manifest exactly as downloaded, saved as is on install.
  final String manifest;
  final int stars;
  final bool featured;

  Map<String, Object> toJson() => {'source': source.toJson(), 'manifest': manifest, 'stars': stars, 'featured': featured};

  static Listing? fromJson(Object? raw) {
    if (raw is! Map || raw['manifest'] is! String) return null;
    final source = ThemeSource.fromJson(raw['source']);
    if (source == null) return null;
    try {
      return Listing(
        source: source,
        pack: ThemePack.parse(raw['manifest'] as String),
        manifest: raw['manifest'] as String,
        stars: raw['stars'] is int ? raw['stars'] as int : 0,
        featured: raw['featured'] == true,
      );
    } on ThemeError {
      return null;
    }
  }
}

/// One plugin found in the marketplace.
class PluginListing {
  PluginListing({required this.source, required this.pack, required this.manifest, this.stars = 0, this.featured = false});
  final ThemeSource source;
  final PluginPack pack;
  final String manifest;
  final int stars;
  final bool featured;

  Map<String, Object> toJson() => {'source': source.toJson(), 'manifest': manifest, 'stars': stars, 'featured': featured};

  static PluginListing? fromJson(Object? raw) {
    if (raw is! Map || raw['manifest'] is! String) return null;
    final source = ThemeSource.fromJson(raw['source']);
    if (source == null) return null;
    try {
      return PluginListing(
        source: source,
        pack: PluginPack.parse(raw['manifest'] as String),
        manifest: raw['manifest'] as String,
        stars: raw['stars'] is int ? raw['stars'] as int : 0,
        featured: raw['featured'] == true,
      );
    } on PluginError {
      return null;
    }
  }
}

/// Fetches text or bytes, refusing anything larger than [limit].
Future<Uint8List?> _fetch(Uri url, int limit) async {
  final client = http.Client();
  try {
    final response = await client.send(http.Request('GET', url)..headers.addAll(_headers)).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return null;
    if ((response.contentLength ?? 0) > limit) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(const Duration(seconds: 20))) {
      bytes.add(chunk);
      if (bytes.length > limit) return null;
    }
    return bytes.takeBytes();
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// Searches GitHub repositories carrying [topic] and merges them with featured entries from [index].
Future<(List<T>, String)> _browseCatalog<T>({
  required String topic,
  required String fileName,
  required List<ThemeSource> Function(MarketIndex) pickFeatured,
  required T? Function(ThemeSource source, String manifest, int stars, bool featured) parse,
  required String Function(T) idOf,
  required int Function(T) starsOf,
  required bool Function(T) featuredOf,
}) async {
  var problem = '';
  final indexBytes = await _fetch(const ThemeSource(indexRepo, 'marketplace').raw('index.json'), maxManifestBytes);
  var index = const MarketIndex([], {});
  if (indexBytes != null) {
    try {
      index = MarketIndex.parse(utf8.decode(indexBytes));
    } catch (_) {}
  } else {
    problem = 'The featured list ($_indexPath) could not be fetched.';
  }

  final featuredList = pickFeatured(index);
  final sources = <ThemeSource>[...featuredList];
  final stars = <String, int>{};
  final search = await _fetch(Uri.https('api.github.com', '/search/repositories', {'q': 'topic:$topic', 'sort': 'stars', 'per_page': '60'}), 2 * 1024 * 1024);
  if (search == null) {
    problem = 'GitHub search could not be reached (or its rate limit was hit); try again in a minute.';
  } else {
    try {
      final raw = jsonDecode(utf8.decode(search));
      for (final item in (raw is Map && raw['items'] is List) ? raw['items'] as List : const []) {
        if (item is! Map || item['full_name'] is! String || item['archived'] == true) continue;
        final source = ThemeSource.fromJson(item['full_name']);
        if (source == null) continue;
        sources.add(source);
        stars[source.key] = item['stargazers_count'] is int ? item['stargazers_count'] as int : 0;
      }
    } catch (_) {}
  }

  final featuredKeys = {for (final source in featuredList) source.key};
  final seen = <String>{};
  final wanted = [
    for (final source in sources)
      if (!index.blocks(source) && seen.add(source.key)) source,
  ];
  final items = <T>[];
  for (var start = 0; start < wanted.length; start += 6) {
    final batch = wanted.skip(start).take(6);
    final results = await Future.wait(batch.map((source) async {
      final bytes = await _fetch(source.raw(fileName), maxManifestBytes);
      if (bytes == null) return null;
      try {
        final text = utf8.decode(bytes);
        return parse(source, text, stars[source.key] ?? 0, featuredKeys.contains(source.key));
      } catch (_) {
        return null;
      }
    }));
    items.addAll(results.whereType<T>());
  }
  items.sort((a, b) => featuredOf(a) != featuredOf(b) ? (featuredOf(a) ? -1 : 1) : starsOf(b).compareTo(starsOf(a)));
  final ids = <String>{};
  return (
    [
      for (final item in items)
        if (ids.add(idOf(item))) item,
    ],
    problem,
  );
}

Future<List<T>?> _readCache<T>(File cacheFile, T? Function(Object?) parse) async {
  try {
    if (!await cacheFile.exists()) return null;
    final raw = jsonDecode(await cacheFile.readAsString());
    if (raw is! Map || raw['at'] is! int) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(raw['at'] as int);
    if (DateTime.now().difference(at) > cacheFor || raw['items'] is! List) return null;
    return (raw['items'] as List).map(parse).whereType<T>().toList();
  } catch (_) {
    return null;
  }
}

Future<void> _writeCache<T>(File cacheFile, List<T> items, Map<String, Object> Function(T) serialize) async {
  try {
    await cacheFile.parent.create(recursive: true);
    await cacheFile.writeAsString(jsonEncode({'at': DateTime.now().millisecondsSinceEpoch, 'items': [for (final item in items) serialize(item)]}));
  } catch (_) {}
}

/// Swaps [staging] into [folder] while preserving any existing folder if rename fails.
Future<void> _swapDir(Directory folder, Directory staging) async {
  final backup = Directory('${folder.path}.bak');
  if (await backup.exists()) await backup.delete(recursive: true);
  final hadExisting = await folder.exists();
  if (hadExisting) await folder.rename(backup.path);
  try {
    await staging.rename(folder.path);
  } catch (_) {
    if (hadExisting && await backup.exists() && !await folder.exists()) {
      await backup.rename(folder.path).catchError((_) => backup);
    }
    rethrow;
  }
  if (await backup.exists()) await backup.delete(recursive: true).catchError((_) => backup);
}

/// Finds themes: the featured list from [indexRepo], then every repository tagged [themeTopic].
class Marketplace {
  Marketplace(this.cacheFile);
  final File cacheFile;

  /// What the last refresh could not reach, if anything.
  String problem = '';

  /// The listings, from the cache when it is under an hour old.
  Future<List<Listing>> browse({bool refresh = false}) async {
    if (!refresh) {
      final cached = await _readCache(cacheFile, Listing.fromJson);
      if (cached != null) return cached;
    }
    final (found, err) = await _browseCatalog<Listing>(
      topic: themeTopic,
      fileName: themeFileName,
      pickFeatured: (index) => index.featured,
      parse: (source, text, stars, featured) => Listing(source: source, pack: ThemePack.parse(text), manifest: text, stars: stars, featured: featured),
      idOf: (item) => item.pack.id,
      starsOf: (item) => item.stars,
      featuredOf: (item) => item.featured,
    );
    problem = err;
    if (found.isNotEmpty || problem.isEmpty) await _writeCache(cacheFile, found, (item) => item.toJson());
    return found;
  }

  /// The preview picture of a listing, checked to be a PNG or JPEG under 1 MB.
  static Future<Uint8List?> preview(Listing listing) async {
    if (listing.pack.preview.isEmpty) return null;
    final bytes = await _fetch(listing.source.raw(listing.pack.preview), maxPreviewBytes);
    return bytes != null && validPreview(bytes) ? bytes : null;
  }
}

/// Finds plugins: the featured list from [indexRepo], then every repository tagged [pluginTopic].
/// Falls back to bundled official manifests when [indexRepo] has not published them yet.
class PluginMarketplace {
  PluginMarketplace(this.cacheFile);
  final File cacheFile;

  String problem = '';

  Future<List<PluginListing>> browse({bool refresh = false}) async {
    if (!refresh) {
      final cached = await _readCache(cacheFile, PluginListing.fromJson);
      if (cached != null && cached.isNotEmpty) return cached;
    }
    final (found, err) = await _browseCatalog<PluginListing>(
      topic: pluginTopic,
      fileName: pluginFileName,
      pickFeatured: (index) => index.plugins,
      parse: (source, text, stars, featured) => PluginListing(source: source, pack: PluginPack.parse(text), manifest: text, stars: stars, featured: featured),
      idOf: (item) => item.pack.id,
      starsOf: (item) => item.stars,
      featuredOf: (item) => item.featured,
    );
    problem = err;
    final items = [...found];
    // Include official bundled plugins if the online index doesn't list them yet.
    final bundled = await _bundledOfficial();
    final ids = {for (final item in items) item.pack.id};
    for (final item in bundled) {
      if (ids.add(item.pack.id)) items.add(item);
    }
    if (found.isNotEmpty && problem.isEmpty) {
      await _writeCache(cacheFile, items, (item) => item.toJson());
    } else if (items.isNotEmpty && err.isNotEmpty) {
      problem = '';
    }
    return items;
  }

  static Future<List<PluginListing>> _bundledOfficial() async {
    const asset = 'marketplace/plugins/spotify/$pluginFileName';
    String? text;
    try {
      text = await rootBundle.loadString(asset);
    } catch (_) {
      final file = File(asset);
      if (await file.exists()) text = await file.readAsString();
    }
    if (text == null) return const [];
    try {
      return [
        PluginListing(
          source: const ThemeSource(indexRepo, 'marketplace/plugins/spotify'),
          pack: PluginPack.parse(text),
          manifest: text,
          featured: true,
        ),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<Uint8List?> preview(PluginListing listing) async {
    if (listing.pack.preview.isEmpty) return null;
    final bytes = await _fetch(listing.source.raw(listing.pack.preview), maxPreviewBytes);
    return bytes != null && validPreview(bytes) ? bytes : null;
  }
}

/// Installed themes, one folder each under `themes/` in the app's data folder.
class ThemeStore {
  ThemeStore(this.dir);
  final Directory dir;

  /// Where each installed theme came from, for updates: id → source.
  final Map<String, ThemeSource> sources = {};

  Directory _folder(String id) => Directory(p.join(dir.path, id));
  File manifestOf(String id) => File(p.join(_folder(id).path, themeFileName));

  File? previewOf(ThemePack pack) {
    if (pack.preview.isEmpty || pack.builtIn) return null;
    final file = File(p.join(_folder(pack.id).path, pack.preview));
    return file.existsSync() ? file : null;
  }

  /// Reads every installed theme into [ThemeRegistry]; a broken one is skipped.
  Future<void> load() async {
    final packs = <ThemePack>[];
    sources.clear();
    try {
      if (await dir.exists()) {
        await for (final entry in dir.list()) {
          if (entry is! Directory) continue;
          final file = File(p.join(entry.path, themeFileName));
          try {
            final pack = ThemePack.parse(await file.readAsString());
            if (pack.id != p.basename(entry.path)) continue;
            packs.add(pack);
            final origin = File(p.join(entry.path, 'source.json'));
            if (await origin.exists()) {
              final source = ThemeSource.fromJson(jsonDecode(await origin.readAsString()));
              if (source != null) sources[pack.id] = source;
            }
          } catch (_) {
            // Not a readable theme.
          }
        }
      }
    } catch (_) {}
    packs.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    ThemeRegistry.setInstalled(packs);
  }

  /// Saves a theme's manifest (and preview) into its folder, replacing an older copy safely.
  Future<ThemePack> install(String manifest, {Uint8List? preview, ThemeSource? source}) async {
    final pack = ThemePack.parse(manifest);
    final folder = _folder(pack.id);
    final staging = Directory('${folder.path}.part');
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    await File(p.join(staging.path, themeFileName)).writeAsString(manifest);
    if (preview != null && pack.preview.isNotEmpty && validPreview(preview)) {
      await File(p.join(staging.path, pack.preview)).writeAsBytes(preview);
    }
    if (source != null) await File(p.join(staging.path, 'source.json')).writeAsString(jsonEncode(source.toJson()));
    await _swapDir(folder, staging);
    await load();
    return pack;
  }

  /// Installs a theme from a manifest on disk; a preview next to it comes along.
  Future<ThemePack> importFile(String path) async {
    final file = File(path);
    if (await file.length() > maxManifestBytes) throw const ThemeError('The theme file is larger than 64 KB.');
    final String manifest;
    try {
      manifest = await file.readAsString();
    } on FormatException {
      throw const ThemeError('The theme file is not valid UTF-8 text.');
    }
    final pack = ThemePack.parse(manifest);
    Uint8List? preview;
    if (pack.preview.isNotEmpty) {
      final image = File(p.join(file.parent.path, pack.preview));
      if (await image.exists() && await image.length() <= maxPreviewBytes) {
        final bytes = await image.readAsBytes();
        if (!validPreview(bytes)) throw ThemeError('"${pack.preview}" is not a PNG or JPEG.');
        preview = bytes;
      }
    }
    return install(manifest, preview: preview);
  }

  Future<void> uninstall(String id) async {
    if (!validId(id)) return;
    final folder = _folder(id);
    if (await folder.exists()) await folder.delete(recursive: true);
    await load();
  }
}

/// Installed plugins, one folder each under `plugins/` in the app's data folder.
class PluginStore {
  PluginStore(this.dir);
  final Directory dir;

  final Map<String, ThemeSource> sources = {};

  Directory folderOf(String id) => Directory(p.join(dir.path, id));
  File _stateFile(String id) => File(p.join(folderOf(id).path, 'state.json'));

  File? previewOf(PluginPack pack) {
    if (pack.preview.isEmpty) return null;
    final file = File(p.join(folderOf(pack.id).path, pack.preview));
    return file.existsSync() ? file : null;
  }

  Future<void> load() async {
    final packs = <PluginPack>[];
    final enabled = <String>{};
    sources.clear();
    try {
      if (await dir.exists()) {
        await for (final entry in dir.list()) {
          if (entry is! Directory) continue;
          final file = File(p.join(entry.path, pluginFileName));
          try {
            final pack = PluginPack.parse(await file.readAsString());
            if (pack.id != p.basename(entry.path)) continue;
            packs.add(pack);
            final state = _stateFile(pack.id);
            var isOn = true;
            if (await state.exists()) {
              final raw = jsonDecode(await state.readAsString());
              if (raw is Map && raw['enabled'] is bool) isOn = raw['enabled'] as bool;
            }
            if (isOn) enabled.add(pack.id);
            final origin = File(p.join(entry.path, 'source.json'));
            if (await origin.exists()) {
              final source = ThemeSource.fromJson(jsonDecode(await origin.readAsString()));
              if (source != null) sources[pack.id] = source;
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
    packs.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    PluginRegistry.setInstalled(packs, enabled: enabled);
  }

  Future<PluginPack> install(String manifest, {Uint8List? preview, ThemeSource? source}) async {
    final pack = PluginPack.parse(manifest);
    final folder = folderOf(pack.id);
    final staging = Directory('${folder.path}.part');
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    await File(p.join(staging.path, pluginFileName)).writeAsString(manifest);
    if (preview != null && pack.preview.isNotEmpty && validPreview(preview)) {
      await File(p.join(staging.path, pack.preview)).writeAsBytes(preview);
    }
    if (source != null) await File(p.join(staging.path, 'source.json')).writeAsString(jsonEncode(source.toJson()));
    // Preserve state & session files across updates.
    for (final keep in ['state.json', 'session.json']) {
      final existing = File(p.join(folder.path, keep));
      if (await existing.exists()) await existing.copy(p.join(staging.path, keep));
    }
    await _swapDir(folder, staging);
    await load();
    return pack;
  }

  Future<PluginPack> importFile(String path) async {
    final file = File(path);
    if (await file.length() > maxManifestBytes) throw const PluginError('The plugin file is larger than 64 KB.');
    final String manifest;
    try {
      manifest = await file.readAsString();
    } on FormatException {
      throw const PluginError('The plugin file is not valid UTF-8 text.');
    }
    final pack = PluginPack.parse(manifest);
    Uint8List? preview;
    if (pack.preview.isNotEmpty) {
      final image = File(p.join(file.parent.path, pack.preview));
      if (await image.exists() && await image.length() <= maxPreviewBytes) {
        final bytes = await image.readAsBytes();
        if (!validPreview(bytes)) throw PluginError('"${pack.preview}" is not a PNG or JPEG.');
        preview = bytes;
      }
    }
    return install(manifest, preview: preview);
  }

  Future<void> setEnabled(String id, bool enabled) async {
    if (!PluginRegistry.has(id)) return;
    PluginRegistry.setEnabled(id, enabled);
    final file = _stateFile(id);
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode({'enabled': enabled}));
  }

  Future<void> uninstall(String id) async {
    if (!validId(id)) return;
    final folder = folderOf(id);
    if (await folder.exists()) await folder.delete(recursive: true);
    await load();
  }
}
