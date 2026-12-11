import 'dart:convert';

import 'theme_pack.dart' show maxManifestBytes, validId;

/// The file a plugin repository keeps at its root.
const pluginFileName = 'ascii-music-plugin.json';

/// The GitHub topic that lists a plugin repository in the marketplace.
const pluginTopic = 'ascii-music-plugin';

const pluginSchema = 1;
const pluginKinds = ['spotify'];
const knownCapabilities = ['spotify-webview-auth', 'spotify-playlists'];

const _allowedSpotifyHosts = {
  'accounts.spotify.com',
  'open.spotify.com',
  'api.spotify.com',
  'api-partner.spotify.com',
};

/// A plugin manifest was refused; [reason] says why.
class PluginError implements Exception {
  const PluginError(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// A declarative plugin pack: metadata, declared network permissions, and built-in capabilities
/// it enables in the player. Data only — no arbitrary code is downloaded or executed.
class PluginPack {
  const PluginPack({
    required this.id,
    required this.name,
    this.author = '',
    this.version = '1.0.0',
    this.description = '',
    required this.kind,
    required this.capabilities,
    this.permissions = const [],
    this.loginUrl = '',
    this.homeUrl = '',
    this.preview = '',
  });

  final String id;
  final String name;
  final String author;
  final String version;
  final String description;
  final String kind;
  final List<String> capabilities;
  final List<String> permissions;
  final String loginUrl;
  final String homeUrl;
  final String preview;

  bool hasCapability(String capability) => capabilities.contains(capability);

  Map<String, Object> toJson() => {
        'schema': pluginSchema,
        'id': id,
        'name': name,
        if (author.isNotEmpty) 'author': author,
        'version': version,
        if (description.isNotEmpty) 'description': description,
        'kind': kind,
        'capabilities': capabilities,
        if (permissions.isNotEmpty) 'permissions': permissions,
        if (loginUrl.isNotEmpty) 'loginUrl': loginUrl,
        if (homeUrl.isNotEmpty) 'homeUrl': homeUrl,
        if (preview.isNotEmpty) 'preview': preview,
      };

  static PluginPack parse(String text) {
    if (utf8.encode(text).length > maxManifestBytes) {
      throw const PluginError('The plugin file is larger than 64 KB.');
    }
    final Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      throw const PluginError('The plugin file is not valid JSON.');
    }
    if (raw is! Map<String, Object?>) {
      throw const PluginError('The plugin file should hold one JSON object.');
    }
    final data = raw;

    String field(String key, {required int max, bool required = true, String fallback = ''}) {
      final value = data[key];
      if (value == null && !required) return fallback;
      if (value is! String || value.trim().isEmpty) throw PluginError('"$key" should be some text.');
      final trimmed = value.trim();
      if (trimmed.length > max) throw PluginError('"$key" is longer than $max characters.');
      if (trimmed.runes.any((r) => r < 0x20 || r == 0x7f)) throw PluginError('"$key" has control characters in it.');
      return trimmed;
    }

    if (data['schema'] != pluginSchema) throw const PluginError('"schema" should be 1.');
    final id = field('id', max: 40);
    if (!validId(id)) throw const PluginError('"id" should be lower-case letters, digits and dashes.');
    final name = field('name', max: 40);
    final author = field('author', max: 40, required: false);
    final version = field('version', max: 20, required: false, fallback: '1.0.0');
    if (!RegExp(r'^\d+(\.\d+){0,2}$').hasMatch(version)) throw const PluginError('"version" should look like 1.0.0.');
    final description = field('description', max: 200, required: false);
    final kind = field('kind', max: 24);
    if (!pluginKinds.contains(kind)) {
      throw PluginError('"kind" should be one of ${pluginKinds.join(', ')}.');
    }

    List<String> stringList(String key, {required bool required}) {
      final rawList = data[key];
      if (rawList == null) {
        if (required) throw PluginError('"$key" is missing.');
        return const [];
      }
      if (rawList is! List) throw PluginError('"$key" should be a list of strings.');
      final out = <String>[];
      for (final entry in rawList) {
        if (entry is! String || entry.trim().isEmpty) throw PluginError('"$key" should contain non-empty strings.');
        final trimmed = entry.trim();
        if (trimmed.length > 80 || trimmed.runes.any((r) => r < 0x20 || r == 0x7f)) {
          throw PluginError('"$key" has an invalid entry.');
        }
        if (!out.contains(trimmed)) out.add(trimmed);
      }
      return out;
    }

    final capabilities = stringList('capabilities', required: true);
    if (capabilities.isEmpty) throw const PluginError('"capabilities" cannot be empty.');
    for (final cap in capabilities) {
      if (!knownCapabilities.contains(cap)) {
        throw PluginError('Unknown capability "$cap".');
      }
    }
    final permissions = stringList('permissions', required: false);

    String validUrl(String key, {required String fallback}) {
      final value = field(key, max: 300, required: false, fallback: fallback);
      if (value.isEmpty) return '';
      final uri = Uri.tryParse(value);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        throw PluginError('"$key" should be an https:// URL.');
      }
      if (kind == 'spotify' && !_allowedSpotifyHosts.contains(uri.host.toLowerCase())) {
        throw PluginError('"$key" host "${uri.host}" is not allowed for Spotify plugins.');
      }
      return value;
    }

    final loginUrl = validUrl('loginUrl', fallback: 'https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F');
    final homeUrl = validUrl('homeUrl', fallback: 'https://open.spotify.com/');

    var preview = '';
    if (data['preview'] != null) {
      preview = field('preview', max: 64);
      if (!RegExp(r'^[A-Za-z0-9._-]+\.(png|jpe?g)$').hasMatch(preview) || preview.startsWith('.')) {
        throw const PluginError('"preview" should be a .png or .jpg file name next to the plugin file.');
      }
    }

    return PluginPack(
      id: id,
      name: name,
      author: author,
      version: version,
      description: description,
      kind: kind,
      capabilities: capabilities,
      permissions: permissions,
      loginUrl: loginUrl,
      homeUrl: homeUrl,
      preview: preview,
    );
  }
}

/// Installed plugins and whether each is enabled.
class PluginRegistry {
  static final Map<String, PluginPack> _installed = {};
  static final Set<String> _enabled = {};

  static List<PluginPack> get all => _installed.values.toList();
  static PluginPack? byId(String id) => _installed[id];
  static bool has(String id) => _installed.containsKey(id);
  static bool isEnabled(String id) => _installed.containsKey(id) && _enabled.contains(id);

  static PluginPack? activeForCapability(String capability) {
    for (final pack in _installed.values) {
      if (_enabled.contains(pack.id) && pack.hasCapability(capability)) return pack;
    }
    return null;
  }

  static void setInstalled(Iterable<PluginPack> packs, {Set<String>? enabled}) {
    _installed
      ..clear()
      ..addEntries(packs.map((pack) => MapEntry(pack.id, pack)));
    _enabled
      ..clear()
      ..addAll(enabled ?? packs.map((pack) => pack.id));
  }

  static void setEnabled(String id, bool on) {
    if (!_installed.containsKey(id)) return;
    if (on) {
      _enabled.add(id);
    } else {
      _enabled.remove(id);
    }
  }
}
