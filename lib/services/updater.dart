import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import 'files.dart' show appVersion;

const repository = 'Vertixx01/ascii-music';
const releasesPage = 'https://github.com/$repository/releases/latest';

List<int> _parts(String version) =>
    version.replaceFirst(RegExp(r'^v'), '').split(RegExp(r'[.+-]')).take(3).map((part) => int.tryParse(part) ?? 0).toList();

bool _newer(String candidate, String current) {
  final a = _parts(candidate);
  final b = _parts(current);
  for (var n = 0; n < 3; n++) {
    final x = n < a.length ? a[n] : 0;
    final y = n < b.length ? b[n] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Asks the release page whether a newer version is out. Sends nothing but the request itself.
Future<UpdateState> checkForUpdates() async {
  try {
    final response = await http.get(
      Uri.parse('https://api.github.com/repos/$repository/releases/latest'),
      headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'ascii-music/$appVersion'},
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode == 404) return const UpdateState(phase: UpdatePhase.error, note: 'No published release was found.');
    if (response.statusCode != 200) return UpdateState(phase: UpdatePhase.error, note: 'GitHub answered ${response.statusCode}.');
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    final tag = body is Map && body['tag_name'] is String ? body['tag_name'] as String : '';
    final page = body is Map && body['html_url'] is String ? body['html_url'] as String : releasesPage;
    if (tag.isEmpty) return const UpdateState(phase: UpdatePhase.error, note: 'No published release was found.');
    final version = tag.replaceFirst(RegExp(r'^v'), '');
    return _newer(version, appVersion)
        ? UpdateState(phase: UpdatePhase.available, version: version, url: page)
        : const UpdateState(phase: UpdatePhase.none);
  } catch (_) {
    return const UpdateState(phase: UpdatePhase.error, note: 'Could not reach the update server. Check the connection.');
  }
}

/// What the update check has to say, in a few words.
String updateText(UpdateState state) => switch (state.phase) {
      UpdatePhase.idle => 'not checked yet',
      UpdatePhase.checking => 'checking…',
      UpdatePhase.none => 'up to date',
      UpdatePhase.available => '${state.version} is out',
      UpdatePhase.unavailable => 'not in this copy',
      UpdatePhase.error => 'could not check',
    };
