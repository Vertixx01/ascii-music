import 'package:flutter/widgets.dart';

import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';

class MenuItem {
  const MenuItem({required this.label, required this.run, this.key, this.value, this.close = false, this.stepper = false});

  final String label;

  /// Shortcut shown on the right; pressing it while the menu is open runs the item.
  final String? key;

  /// Current value, for options. Options step with ←/→; items without one are plain actions.
  final String Function()? value;

  /// `dir` is -1 when stepping an option backwards with ←.
  final void Function(int dir) run;

  /// Close the menu before running (for actions that open something else).
  final bool close;

  /// Show clickable - and + instead of a shortcut; the + and - keys step it too.
  final bool stepper;
}

class MenuSection {
  const MenuSection(this.title, this.items);
  final String title;
  final List<MenuItem> items;
}

/// Terminal-style option list: ↑/↓ to move, enter to run, ←/→ to change an option.
class Menu extends ChangeNotifier implements Panel {
  Menu(this.title, this.sections) : _items = [for (final section in sections) ...section.items];

  final String title;
  List<MenuSection> sections;
  List<MenuItem> _items;
  final _keys = <int, GlobalKey>{};
  int index = 0;
  bool _open = false;

  @override
  bool get isOpen => _open;

  void open() {
    _open = true;
    notifyListeners();
  }

  @override
  void close() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  /// Re-reads every option's value.
  void refresh() {
    if (_open) notifyListeners();
  }

  /// Replaces the menu's sections in place without disturbing panel registration or listeners.
  void replaceSections(List<MenuSection> next) {
    sections = next;
    _items = [for (final section in next) ...section.items];
    _keys.clear();
    index = _items.isEmpty ? 0 : index.clamp(0, _items.length - 1);
    notifyListeners();
  }

  GlobalKey keyFor(int n) => _keys.putIfAbsent(n, GlobalKey.new);

  void select(int n) {
    index = (n + _items.length) % _items.length;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => revealKey(keyFor(index)));
  }

  void activate(int dir) {
    final item = _items[index];
    // Run first, so a box opened from here knows it came from this menu.
    item.run(dir);
    if (item.close) close();
    notifyListeners();
  }

  @override
  bool handleKey(Keypress key) {
    final isOption = _items[index].value != null;
    switch (key.key) {
      case 'ArrowUp':
        select(index - 1);
      case 'ArrowDown':
        select(index + 1);
      case 'Enter' || ' ':
        activate(1);
      case 'ArrowRight':
        if (isOption) activate(1);
      case 'ArrowLeft':
        if (isOption) activate(-1);
      case 'Escape' || 'Tab':
        close();
      case '+' || '=' || '-' || '_':
        final stepper = _items[index].stepper ? index : _items.indexWhere((item) => item.stepper);
        if (stepper < 0) return false;
        select(stepper);
        activate(key.key == '-' || key.key == '_' ? -1 : 1);
      default:
        final hit = _items.indexWhere((item) => item.key == key.of);
        if (hit < 0) return false;
        select(hit);
        activate(1);
    }
    return true;
  }
}

class MenuBox extends StatelessWidget {
  const MenuBox(this.menu, {super.key});
  final Menu menu;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    var n = 0;
    final rows = <Widget>[];
    for (final section in menu.sections) {
      rows.add(Section(section.title));
      for (final item in section.items) {
        final at = n++;
        final selected = at == menu.index;
        final value = item.value?.call() ?? '';
        rows.add(KeyedSubtree(
          key: menu.keyFor(at),
          child: Hover(
            selected: selected,
            onEnter: () => menu.select(at),
            onTap: () {
              menu.select(at);
              // A stepper row is changed with its own - and + so a click can't only ever go up.
              if (!item.stepper) menu.activate(1);
            },
            padding: EdgeInsets.only(left: 4 * Ui.ch, right: 2 * Ui.ch),
            child: Row(children: [
              Expanded(child: Txt(item.label, color: selected ? c.bright : c.fg)),
              SizedBox(width: Ui.ch),
              Txt(value, color: value == 'off' ? c.dim : palette.accent, ellipsis: false),
              SizedBox(width: Ui.ch),
              // On touch screens there are no keys to show, and the steppers get room for a thumb.
              SizedBox(
                width: Ui.touch ? (item.stepper ? 9 * Ui.ch : 0) : 4 * Ui.ch,
                child: item.stepper
                    ? Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        for (final dir in [-1, 1])
                          _StepButton(
                            label: dir < 0 ? '-' : '+',
                            onTap: () {
                              menu.select(at);
                              menu.activate(dir);
                            },
                          ),
                      ])
                    : Ui.touch
                        ? null
                        : Txt(item.key == null ? '' : (item.key == ' ' ? 'space' : item.key!), color: c.dim, align: TextAlign.right),
              ),
            ]),
          ),
        ));
      }
    }
    return BoxFrame(title: menu.title, children: [
      Flexible(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 9, bottom: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
        ),
      ),
      ActionBar([
        ActionButton('close', keyName: 'esc', onTap: menu.close),
      ]),
    ]);
  }
}

class _StepButton extends StatefulWidget {
  const _StepButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  State<_StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<_StepButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final accent = palette.accent;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: Ui.touch ? 4 * Ui.ch : 2 * Ui.ch,
          height: Ui.touch ? 26 : null,
          margin: Ui.touch ? EdgeInsets.only(left: Ui.ch / 2) : null,
          decoration: BoxDecoration(
            color: _hovered ? accent : null,
            border: Ui.touch ? Border.all(color: c.rule) : null,
          ),
          alignment: Alignment.center,
          child: Txt(widget.label, color: _hovered ? c.bg : c.fg, ellipsis: false),
        ),
      ),
    );
  }
}
