import 'package:ascii_music/ui/keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shortcut keys match like the original keyOf', () {
    expect(const Keypress('A').of, 'a');
    expect(const Keypress('ф', letter: 'a').of, 'a');
    expect(const Keypress('ArrowUp').of, 'ArrowUp');
    expect(const Keypress(',').of, ',');
    expect(const Keypress('é').of, 'é');
  });
}
