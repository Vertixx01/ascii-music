import 'dart:math' as math;

import 'package:xml/xml.dart';

class LyricWord {
  LyricWord(this.time, this.end, this.text);
  final double time;
  final double end;

  /// Includes the trailing space, if the word has one.
  String text;
}

class LyricLine {
  LyricLine({required this.time, required this.end, required this.text, required this.words, this.right = false, this.background = false});

  final double time;
  final double end;
  String text;

  /// Always filled: real word timings when the source has them, otherwise spread evenly over the line.
  final List<LyricWord> words;

  /// Sung by a second voice: shown on the right.
  final bool right;

  /// Background vocals: shown smaller under the line they belong to.
  final bool background;

  LyricLine copyWith({bool? right, bool? background}) =>
      LyricLine(time: time, end: end, text: text, words: words, right: right ?? this.right, background: background ?? this.background);
}

/// - `word`: each word has its own timing
/// - `line`: each line has a start time
/// - `static`: text only, nothing to follow
enum LyricKind { word, line, static, none }

class Lyrics {
  const Lyrics(this.kind, this.lines);
  final LyricKind kind;
  final List<LyricLine> lines;

  bool get synced => kind == LyricKind.word || kind == LyricKind.line;
}

const noLyrics = Lyrics(LyricKind.none, []);

final _lineStamp = RegExp(r'\[(\d+):(\d+(?:[.:]\d+)?)\]');
final _wordStamp = RegExp(r'<(\d+):(\d+(?:\.\d+)?)>');
final _metaTag = RegExp(r'^\s*\[[a-z#]+:.*\]\s*$', caseSensitive: false);

double _seconds(String minutes, String rest) => int.parse(minutes) * 60 + double.parse(rest.replaceFirst(':', '.'));

/// Spreads a line's words over its duration, weighted by length, for sources without word timing.
List<LyricWord> _spreadWords(String text, double time, double end) {
  final tokens = RegExp(r'\S+\s*').allMatches(text).map((m) => m[0]!).toList();
  final total = tokens.fold<int>(0, (sum, token) => sum + token.length);
  var at = time;
  return [
    for (final token in tokens)
      () {
        final length = (end - time) * token.length / (total == 0 ? 1 : total);
        final word = LyricWord(at, at + length, token);
        at += length;
        return word;
      }(),
  ];
}

/// A guess at how long a line takes to sing when the source only gives its start.
double _singTime(String text) => math.max(1.8, text.split(RegExp(r'\s+')).length * 0.45 + 0.8);

class _RawWord {
  _RawWord(this.time, this.text);
  final double time;
  final String text;
}

class _RawLine {
  _RawLine(this.time, this.text, this.words);
  final double time;
  final String text;

  /// Inline word stamps, if the line had any.
  final List<_RawWord>? words;
}

/// Parses LRC (including the enhanced, word-stamped variant). Untimed text comes back as `static`.
Lyrics parseLyrics(String? source) {
  if (source == null || source.trim().isEmpty) return noLyrics;

  final raw = <_RawLine>[];
  final plain = <String>[];
  for (final rawLine in source.split(RegExp(r'\r?\n'))) {
    final times = <double>[];
    var end = 0;
    // Only stamps that follow each other from the start of the line count.
    while (true) {
      final m = _lineStamp.matchAsPrefix(rawLine, end);
      if (m == null) break;
      times.add(_seconds(m[1]!, m[2]!));
      end = m.end;
    }
    final body = rawLine.substring(end);
    if (times.isEmpty) {
      // Metadata tags like [ar:...] are not lyrics.
      if (!_metaTag.hasMatch(body)) plain.add(body.trim());
      continue;
    }

    List<_RawWord>? words;
    final stamps = _wordStamp.allMatches(body).toList();
    if (stamps.isNotEmpty) {
      final stamped = <_RawWord>[];
      final lead = body.substring(0, stamps.first.start);
      if (lead.trim().isNotEmpty) stamped.add(_RawWord(times.first, lead));
      for (var n = 0; n < stamps.length; n++) {
        final stamp = stamps[n];
        final text = body.substring(stamp.end, n + 1 < stamps.length ? stamps[n + 1].start : body.length);
        if (text.trim().isNotEmpty) stamped.add(_RawWord(_seconds(stamp[1]!, stamp[2]!), text));
      }
      words = stamped;
    }
    final text = body.replaceAll(_wordStamp, '').trim();
    for (final time in times) {
      // Word stamps belong to the first timestamp only; a repeated line falls back to even spreading.
      raw.add(_RawLine(time, text, time == times.first ? words : null));
    }
  }

  if (raw.isEmpty) {
    final text = plain.join('\n').trim();
    if (text.isEmpty) return noLyrics;
    return Lyrics(LyricKind.static, [
      for (final line in text.split('\n')) LyricLine(time: 0, end: 0, text: line, words: []),
    ]);
  }

  raw.sort((a, b) => a.time.compareTo(b.time));
  final lines = <LyricLine>[];
  var wordTimed = false;
  for (var n = 0; n < raw.length; n++) {
    final line = raw[n];
    if (line.text.isEmpty) continue; // a blank timed line only marks where the previous one ends
    final next = n + 1 < raw.length ? raw[n + 1].time : double.infinity;
    final stamped = line.words;
    if (stamped != null && stamped.isNotEmpty) {
      wordTimed = true;
      final words = <LyricWord>[];
      for (var k = 0; k < stamped.length; k++) {
        final word = stamped[k];
        final until = k + 1 < stamped.length
            ? stamped[k + 1].time
            : math.min(next, word.time + math.max(0.4, word.text.length * 0.12));
        words.add(LyricWord(word.time, math.max(word.time, until), word.text));
      }
      lines.add(LyricLine(time: line.time, end: words.last.end, text: line.text, words: words));
    } else {
      final end = math.min(next, line.time + _singTime(line.text));
      lines.add(LyricLine(time: line.time, end: end, text: line.text, words: _spreadWords(line.text, line.time, end)));
    }
  }
  return Lyrics(wordTimed ? LyricKind.word : LyricKind.line, lines);
}

/// TTML clock values: `1:02.5`, `00:01:02.500`, `62.5s` or `62.5`.
double _ttmlTime(String? value) {
  if (value == null) return double.nan;
  final text = value.trim().replaceFirst(RegExp(r's$'), '');
  var total = 0.0;
  for (final part in text.split(':')) {
    final number = double.tryParse(part);
    if (number == null) return double.nan;
    total = total * 60 + number;
  }
  return total;
}

String? _attr(XmlElement element, String name) {
  for (final attribute in element.attributes) {
    if (attribute.name.qualified == name) return attribute.value;
  }
  return null;
}

/// Parses a TTML lyrics file: word timings, second voices and background vocals.
Lyrics parseTtml(String? source) {
  if (source == null || source.trim().isEmpty) return noLyrics;
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(source);
  } catch (_) {
    return noLyrics;
  }

  final lines = <LyricLine>[];
  String? firstVoice;
  var voiceSeen = false;
  var wordTimed = false;

  bool isBackground(XmlNode node) => node is XmlElement && _attr(node, 'ttm:role') == 'x-bg';

  /// Reads the timed spans directly inside `parent` into one line.
  LyricLine? readLine(XmlElement parent, double fallbackTime, double fallbackEnd) {
    final words = <LyricWord>[];
    for (final node in parent.children) {
      if (node is XmlText || node is XmlCDATA) {
        // Whitespace between spans is the space after the previous word.
        if (words.isNotEmpty && RegExp(r'\s').hasMatch(node.value ?? '') && !RegExp(r'\s$').hasMatch(words.last.text)) {
          words.last.text += ' ';
        }
        continue;
      }
      if (node is! XmlElement) continue;
      if (isBackground(node)) continue; // read separately as its own line
      final time = _ttmlTime(_attr(node, 'begin'));
      final text = node.innerText;
      if (time.isNaN || text.trim().isEmpty) continue;
      final end = _ttmlTime(_attr(node, 'end'));
      words.add(LyricWord(time, end.isNaN ? time + 0.4 : end, text));
    }
    if (words.isNotEmpty) {
      wordTimed = true;
      final text = words.map((word) => word.text).join().trim();
      return LyricLine(time: words.first.time, end: words.last.end, text: text, words: words);
    }
    final text = parent.children.whereType<XmlText>().map((node) => node.value).join().trim();
    if (text.isEmpty || fallbackTime.isNaN) return null;
    final end = fallbackEnd.isNaN ? fallbackTime + _singTime(text) : fallbackEnd;
    return LyricLine(time: fallbackTime, end: end, text: text, words: _spreadWords(text, fallbackTime, end));
  }

  for (final p in doc.descendantElements.where((element) => element.name.local == 'p')) {
    final begin = _ttmlTime(_attr(p, 'begin'));
    final end = _ttmlTime(_attr(p, 'end'));
    final voice = _attr(p, 'ttm:agent');
    if (!voiceSeen) {
      firstVoice = voice;
      voiceSeen = voice != null;
    }
    final right = voice != null && voice != firstVoice;

    final line = readLine(p, begin, end);
    if (line != null) lines.add(line.copyWith(right: right));
    for (final child in p.childElements) {
      if (!isBackground(child)) continue;
      final background = readLine(child, _ttmlTime(_attr(child, 'begin')), _ttmlTime(_attr(child, 'end')));
      if (background == null) continue;
      background.text = background.text.replaceAll(RegExp(r'^\(|\)$'), '');
      lines.add(background.copyWith(right: right, background: true));
    }
  }

  if (lines.isEmpty) return noLyrics;
  lines.sort((a, b) => a.time.compareTo(b.time));
  return Lyrics(wordTimed ? LyricKind.word : LyricKind.line, lines);
}

/// Index of the last line that has started by `time`, or -1 before the first one.
int lineAt<T>(List<T> lines, double Function(T) timeOf, double time) {
  var lo = 0;
  var hi = lines.length - 1;
  var found = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (timeOf(lines[mid]) <= time) {
      found = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return found;
}
