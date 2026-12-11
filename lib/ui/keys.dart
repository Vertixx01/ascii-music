import 'package:flutter/services.dart';

/// A key press, named the way the shortcuts are written: 'ArrowUp', 'Enter', ' ', 'a', ','.
class Keypress {
  const Keypress(this.key, {this.letter = '', this.shift = false});

  /// The logical key: a named key, or the character typed.
  final String key;

  /// The Latin letter of the physical key, for layouts without Latin letters.
  final String letter;
  final bool shift;

  /// The key a shortcut is matched against. Letters are matched in lower case, so caps lock or a
  /// held shift does not switch every shortcut off, and on a keyboard layout without Latin letters
  /// the physical key stands in for the letter printed on a QWERTY board.
  String get of {
    if (key.length != 1) return key;
    final lower = key.toLowerCase();
    if (lower.compareTo('a') >= 0 && lower.compareTo('z') <= 0) return lower;
    if (key.codeUnitAt(0) > 127 && letter.isNotEmpty) return letter;
    return key;
  }

  static final _named = <LogicalKeyboardKey, String>{
    LogicalKeyboardKey.arrowUp: 'ArrowUp',
    LogicalKeyboardKey.arrowDown: 'ArrowDown',
    LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
    LogicalKeyboardKey.arrowRight: 'ArrowRight',
    LogicalKeyboardKey.enter: 'Enter',
    LogicalKeyboardKey.numpadEnter: 'Enter',
    LogicalKeyboardKey.escape: 'Escape',
    LogicalKeyboardKey.tab: 'Tab',
    LogicalKeyboardKey.delete: 'Delete',
    LogicalKeyboardKey.backspace: 'Backspace',
    LogicalKeyboardKey.pageUp: 'PageUp',
    LogicalKeyboardKey.pageDown: 'PageDown',
    LogicalKeyboardKey.home: 'Home',
    LogicalKeyboardKey.end: 'End',
    LogicalKeyboardKey.space: ' ',
    LogicalKeyboardKey.f12: 'F12',
    LogicalKeyboardKey.mediaPlayPause: 'MediaPlayPause',
    LogicalKeyboardKey.mediaPlay: 'MediaPlayPause',
    LogicalKeyboardKey.mediaPause: 'MediaPlayPause',
    LogicalKeyboardKey.mediaTrackNext: 'MediaTrackNext',
    LogicalKeyboardKey.mediaTrackPrevious: 'MediaTrackPrevious',
  };

  static final _letters = <PhysicalKeyboardKey, String>{
    for (final (key, letter) in [
      (PhysicalKeyboardKey.keyA, 'a'), (PhysicalKeyboardKey.keyB, 'b'), (PhysicalKeyboardKey.keyC, 'c'),
      (PhysicalKeyboardKey.keyD, 'd'), (PhysicalKeyboardKey.keyE, 'e'), (PhysicalKeyboardKey.keyF, 'f'),
      (PhysicalKeyboardKey.keyG, 'g'), (PhysicalKeyboardKey.keyH, 'h'), (PhysicalKeyboardKey.keyI, 'i'),
      (PhysicalKeyboardKey.keyJ, 'j'), (PhysicalKeyboardKey.keyK, 'k'), (PhysicalKeyboardKey.keyL, 'l'),
      (PhysicalKeyboardKey.keyM, 'm'), (PhysicalKeyboardKey.keyN, 'n'), (PhysicalKeyboardKey.keyO, 'o'),
      (PhysicalKeyboardKey.keyP, 'p'), (PhysicalKeyboardKey.keyQ, 'q'), (PhysicalKeyboardKey.keyR, 'r'),
      (PhysicalKeyboardKey.keyS, 's'), (PhysicalKeyboardKey.keyT, 't'), (PhysicalKeyboardKey.keyU, 'u'),
      (PhysicalKeyboardKey.keyV, 'v'), (PhysicalKeyboardKey.keyW, 'w'), (PhysicalKeyboardKey.keyX, 'x'),
      (PhysicalKeyboardKey.keyY, 'y'), (PhysicalKeyboardKey.keyZ, 'z'),
    ])
      key: letter,
  };

  /// Null for key releases and for modifier keys on their own.
  static Keypress? from(KeyEvent event) {
    if (event is KeyUpEvent) return null;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final named = _named[event.logicalKey];
    if (named != null) return Keypress(named, shift: shift);
    final character = event.character;
    if (character == null || character.isEmpty || character.codeUnitAt(0) < 32) return null;
    return Keypress(character, letter: _letters[event.physicalKey] ?? '', shift: shift);
  }

  static bool get shiftHeld => HardwareKeyboard.instance.isShiftPressed;

  static bool get modified {
    final keyboard = HardwareKeyboard.instance;
    return keyboard.isControlPressed || keyboard.isMetaPressed || keyboard.isAltPressed;
  }
}

/// Sends a key as if it had been typed. On touch screens the key hints are buttons that use it.
class KeyRelay {
  static bool Function(Keypress key)? handler;

  static bool press(Keypress key) => handler?.call(key) ?? false;

  static const _words = {'enter': 'Enter', 'esc': 'Escape', 'del': 'Delete', 'tab': 'Tab', 'space': ' '};
  static const _arrows = {'←': 'ArrowLeft', '→': 'ArrowRight', '↑': 'ArrowUp', '↓': 'ArrowDown'};

  /// The keys a hint such as 'shift enter', 'esc', 's' or '←→' stands for, each with its label.
  /// Arrow runs give one key per arrow, so each can be its own button.
  static List<(String, Keypress)> parse(String hint) {
    if (hint.isEmpty) return const [];
    if (hint.runes.every((rune) => _arrows.containsKey(String.fromCharCode(rune)))) {
      return [for (final rune in hint.runes) (String.fromCharCode(rune), Keypress(_arrows[String.fromCharCode(rune)]!))];
    }
    final shift = hint.startsWith('shift ');
    final name = shift ? hint.substring(6) : hint;
    final key = _words[name] ?? (name.length == 1 ? name : null);
    if (key == null) return const [];
    return [(hint, Keypress(key, shift: shift))];
  }
}

/// Anything that opens over the player and takes the keyboard while it is open.
abstract class Panel {
  bool get isOpen;

  /// Returns false when the key is left alone (for typing into a text field).
  bool handleKey(Keypress key);
  void close();
}
