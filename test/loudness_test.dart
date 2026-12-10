import 'package:ascii_music/services/loudness.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ReplayGain values parse in their usual spellings', () {
    expect(parseGain('-6.54 dB'), -6.54);
    expect(parseGain('+1.20 dB'), 1.2);
    expect(parseGain('-3,5 db'), -3.5);
    expect(parseGain('2'), 2);
    expect(parseGain('loud'), isNull);
    expect(parseGain(null), isNull);
  });

  test('the ebur128 summary gives the integrated loudness', () {
    const log = '''
[Parsed_ebur128_0 @ 000001] Summary:

  Integrated loudness:
    I:          -9.3 LUFS
    Threshold: -19.5 LUFS

  Loudness range:
    LRA:         5.1 LU
''';
    expect(parseEbur128(log), -9.3);
    expect(parseEbur128('nothing here'), isNull);
    expect(parseEbur128('Integrated loudness:\n    I:         -70.0 LUFS'), isNull);
  });

  test('gains aim at -14 LUFS and never boost more than 4 dB', () {
    expect(gainForLufs(-9), -5);
    expect(gainForLufs(-14), 0);
    expect(gainForLufs(-30), maxBoostDb);
    // A ReplayGain 2 tag of -6 dB brings a track to -18 LUFS; levelling aims 4 dB higher.
    expect(gainForReplayGain(-6), -2);
    expect(linear(0), 1);
    expect(linear(-6), closeTo(0.501, 0.001));
  });
}
