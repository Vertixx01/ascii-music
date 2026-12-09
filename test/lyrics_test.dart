import 'dart:io';

import 'package:ascii_music/core/lyrics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('plain LRC is line-synced, sorted, metadata dropped', () {
    final lyrics = parseLyrics('[ar:Someone]\n[00:05.00]second\n[00:01.50]first\n[00:09.00]\n');
    expect(lyrics.kind, LyricKind.line);
    expect(lyrics.lines.map((line) => line.text), ['first', 'second']);
    expect(lyrics.lines.first.time, 1.5);
    // The blank line at 9 s ends the second line.
    expect(lyrics.lines.last.end, lessThanOrEqualTo(9));
    expect(lyrics.lines.first.words, isNotEmpty);
  });

  test('repeated stamps make one line per time', () {
    final lyrics = parseLyrics('[00:01.00][00:10.00]chorus');
    expect(lyrics.lines.map((line) => line.time), [1, 10]);
  });

  test('enhanced LRC gives word timing', () {
    final lyrics = parseLyrics('[00:01.00]<00:01.00>one <00:01.50>two <00:02.00>three');
    expect(lyrics.kind, LyricKind.word);
    final words = lyrics.lines.single.words;
    expect(words.map((word) => word.text.trim()), ['one', 'two', 'three']);
    expect(words[1].time, 1.5);
    expect(words[0].end, 1.5);
  });

  test('untimed text is static lyrics; nothing is none', () {
    expect(parseLyrics('just\nwords').kind, LyricKind.static);
    expect(parseLyrics('').kind, LyricKind.none);
    expect(parseLyrics(null).kind, LyricKind.none);
    expect(parseLyrics('[ar:x]\n[ti:y]').kind, LyricKind.none);
  });

  test('a stamp in the middle of a line is not a line stamp', () {
    final lyrics = parseLyrics('hello [00:01.00] there');
    expect(lyrics.kind, LyricKind.static);
  });

  test('TTML: words, second voice and background vocals', () {
    const ttml = '''<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>
<p begin="1.0" end="3.0" ttm:agent="v1"><span begin="1.0" end="1.5">Hello</span> <span begin="1.5" end="3.0">world</span><span ttm:role="x-bg"><span begin="2.0" end="2.5">(ooh)</span></span></p>
<p begin="00:00:04.000" end="00:00:05.000" ttm:agent="v2">plain line</p>
</div></body></tt>''';
    final lyrics = parseTtml(ttml);
    expect(lyrics.kind, LyricKind.word);
    expect(lyrics.lines.map((line) => line.text), ['Hello world', 'ooh', 'plain line']);
    expect(lyrics.lines[1].background, isTrue);
    expect(lyrics.lines[2].right, isTrue);
    expect(lyrics.lines[2].time, 4);
    expect(parseTtml('<not xml').kind, LyricKind.none);
  });

  test('lineAt finds the current line', () {
    final times = [1.0, 2.0, 5.0];
    expect(lineAt(times, (t) => t, 0.5), -1);
    expect(lineAt(times, (t) => t, 1.0), 0);
    expect(lineAt(times, (t) => t, 4.9), 1);
    expect(lineAt(times, (t) => t, 99), 2);
  });

  final real = File('${Platform.environment['USERPROFILE'] ?? ''}/Music/lyrics/Ikimonogakari - ブルーバード - Blue Bird.lrc');
  test('a real .lrc file parses into synced lines', () {
    final lyrics = parseLyrics(real.readAsStringSync());
    expect(lyrics.kind, LyricKind.line);
    expect(lyrics.lines.length, greaterThan(20));
    for (var n = 1; n < lyrics.lines.length; n++) {
      expect(lyrics.lines[n].time, greaterThanOrEqualTo(lyrics.lines[n - 1].time));
      expect(lyrics.lines[n - 1].end, lessThanOrEqualTo(lyrics.lines[n].time + 1e-9));
    }
  }, skip: real.existsSync() ? false : 'no sample lyrics on this machine');
}
