import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'theme.dart';

/// One line of text in the UI font.
class Txt extends StatelessWidget {
  const Txt(this.text, {super.key, this.color = Ui.fg, this.size = Ui.fontPx, this.height, this.ellipsis = true, this.align, this.background, this.shadows});

  final String text;
  final Color color;
  final double size;
  final double? height;
  final bool ellipsis;
  final TextAlign? align;
  final Color? background;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) => Text(
        text,
        maxLines: ellipsis ? 1 : null,
        softWrap: !ellipsis,
        overflow: ellipsis ? TextOverflow.ellipsis : TextOverflow.visible,
        textAlign: align,
        style: Ui.text(color: color, size: size, height: height).copyWith(backgroundColor: background, shadows: shadows),
      );
}

/// A solid block over the art, or frosted glass in the hazy window style.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding, this.solid = Ui.bg, this.glass = 0.46, this.border});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color solid;

  /// Opacity of the dark layer in the hazy style.
  final double glass;
  final Border? border;

  @override
  Widget build(BuildContext context) {
    final hazy = Palette.of(context).hazy;
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(color: hazy ? Ui.bg.withValues(alpha: glass) : solid, border: border),
      child: child,
    );
    if (!hazy) return box;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.compose(
          outer: ui.ImageFilter.blur(sigmaX: 11, sigmaY: 11),
          inner: const ColorFilter.matrix(_saturate13),
        ),
        child: box,
      ),
    );
  }
}

const _saturate13 = <double>[
  1.2362, -0.2146, -0.0216, 0, 0, //
  -0.0638, 1.0854, -0.0216, 0, 0, //
  -0.0638, -0.2146, 1.2784, 0, 0, //
  0, 0, 0, 1, 0,
];

/// Something that reacts to the pointer: hover wash, click, optional selection marker.
class Hover extends StatefulWidget {
  const Hover({super.key, required this.child, this.onTap, this.onDoubleTap, this.selected = false, this.marker = true, this.padding, this.hoverColor = Ui.hover, this.onEnter, this.builder});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final bool selected;

  /// Draw the accent bar on the left edge of a selected row.
  final bool marker;
  final EdgeInsetsGeometry? padding;
  final Color hoverColor;
  final VoidCallback? onEnter;

  /// Builds the content knowing whether the pointer is over it.
  final Widget Function(bool hovered)? builder;

  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final color = widget.selected ? palette.tint : (_hovered ? widget.hoverColor : null);
    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onEnter?.call();
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: Container(
          padding: widget.padding,
          decoration: BoxDecoration(
            color: color,
            border: widget.selected && widget.marker ? Border(left: BorderSide(color: palette.accent, width: 2)) : null,
          ),
          child: widget.builder?.call(_hovered) ?? widget.child,
        ),
      ),
    );
  }
}

/// A key name followed by what it does, as the boxes' footers show them.
class KeyHint extends StatelessWidget {
  const KeyHint(this.keys, this.action, {super.key});
  final String keys;
  final String action;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          TextSpan(text: keys, style: Ui.text(color: Ui.bright)),
          TextSpan(text: keys.isEmpty ? action : ' $action', style: Ui.text(color: Ui.dim)),
        ]),
        maxLines: 1,
        softWrap: false,
      );
}

/// The row of key hints along the bottom of a box.
class Hints extends StatelessWidget {
  const Hints(this.pairs, {super.key});
  final List<(String, String)> pairs;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: 6, horizontal: 2 * Ui.ch),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Ui.rule))),
        child: Wrap(spacing: 2 * Ui.ch, children: [for (final (keys, action) in pairs) KeyHint(keys, action)]),
      );
}

/// A section name followed by a rule running to the edge.
class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.padding});
  final String title;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding ?? EdgeInsets.fromLTRB(2 * Ui.ch, 9, 2 * Ui.ch, 0),
        child: Row(children: [
          Txt(title, color: Ui.dim, ellipsis: false),
          SizedBox(width: Ui.ch),
          Expanded(child: Container(height: 1, color: Ui.rule)),
        ]),
      );
}

/// The darkened area a box sits in. A click outside the box closes it.
class OverlayArea extends StatelessWidget {
  const OverlayArea({super.key, required this.child, required this.onClose, this.onTapInside});

  final Widget child;
  final VoidCallback onClose;
  final VoidCallback? onTapInside;

  @override
  Widget build(BuildContext context) {
    final hazy = Palette.of(context).hazy;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      child: Container(
        color: Ui.bg.withValues(alpha: hazy ? 0.4 : 0.74),
        padding: const EdgeInsets.fromLTRB(Ui.pad, 18, Ui.pad, Ui.pad),
        alignment: Alignment.center,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTapInside ?? () {}, child: child),
      ),
    );
  }
}

/// A bordered box whose title is set into the border.
class BoxFrame extends StatelessWidget {
  const BoxFrame({super.key, required this.title, required this.children, this.widthCh = 50, this.full = false});

  final String title;
  final List<Widget> children;

  /// Width in characters; the box shrinks to fit narrower windows.
  final double widthCh;

  /// Fill the whole overlay.
  final bool full;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final hazy = palette.hazy;
    final box = Glass(
      border: Border.all(color: hazy ? Ui.fg.withValues(alpha: 0.3) : Ui.dim),
      padding: EdgeInsets.only(top: hazy ? Ui.row : 0),
      child: Column(mainAxisSize: full ? MainAxisSize.max : MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    final titled = Stack(clipBehavior: Clip.none, children: [
      if (full) Positioned.fill(child: box) else box,
      Positioned(
        top: hazy ? 2 : -Ui.row / 2 - 1,
        left: hazy ? 2 * Ui.ch : Ui.ch,
        child: Container(
          color: hazy ? null : Ui.bg,
          padding: EdgeInsets.symmetric(horizontal: hazy ? 0 : Ui.ch),
          child: Txt(title, color: palette.accent, ellipsis: false),
        ),
      ),
    ]);
    if (full) return SizedBox.expand(child: titled);
    return ConstrainedBox(constraints: BoxConstraints(maxWidth: widthCh * Ui.ch + 2), child: titled);
  }
}

/// A one-line text field in the UI font, with no decoration of its own.
class MonoField extends StatelessWidget {
  const MonoField({super.key, required this.controller, required this.focusNode, this.placeholder = '', this.maxLength, this.onChanged});

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final int? maxLength;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    return Stack(children: [
      ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => value.text.isEmpty ? Txt(placeholder, color: Ui.dim) : const SizedBox.shrink(),
      ),
      EditableText(
        controller: controller,
        focusNode: focusNode,
        style: Ui.text(color: Ui.bright),
        cursorColor: palette.accent,
        backgroundCursorColor: Ui.dim,
        selectionColor: palette.accent.withValues(alpha: 0.6),
        maxLines: 1,
        onChanged: onChanged,
        inputFormatters: maxLength == null ? null : [_MaxLength(maxLength!)],
        autocorrect: false,
        enableSuggestions: false,
        spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
        dragStartBehavior: DragStartBehavior.down,
        rendererIgnoresPointer: false,
      ),
    ]);
  }
}

class _MaxLength extends TextInputFormatter {
  _MaxLength(this.max);
  final int max;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.text.length <= max ? newValue : oldValue;
}

/// A prompt and a text field on a ruled line; the rule lights up while typing.
class SearchRow extends StatelessWidget {
  const SearchRow({super.key, required this.prompt, required this.field, required this.focusNode, this.padding});

  final String prompt;
  final Widget field;
  final FocusNode focusNode;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, _) {
        final focused = focusNode.hasFocus;
        return GestureDetector(
          onTap: focusNode.requestFocus,
          child: Container(
            padding: padding ?? EdgeInsets.fromLTRB(2 * Ui.ch, 9, 2 * Ui.ch, 6),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: focused ? palette.accent : Ui.rule))),
            child: Row(children: [
              Txt(prompt, color: focused ? palette.accent : Ui.dim, ellipsis: false),
              SizedBox(width: Ui.ch),
              Expanded(child: field),
            ]),
          ),
        );
      },
    );
  }
}

/// A line saying what just happened, in the accent colour; nothing when empty.
class StatusLine extends StatelessWidget {
  const StatusLine(this.text, {super.key, this.ruled = false});
  final String text;
  final bool ruled;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: EdgeInsets.fromLTRB(2 * Ui.ch, ruled ? 6 : 0, 2 * Ui.ch, 6),
      decoration: ruled ? const BoxDecoration(border: Border(top: BorderSide(color: Ui.rule))) : null,
      child: Txt(text, color: Palette.of(context).accent, ellipsis: false),
    );
  }
}

/// Keeps the [index]th child of a scroll view in sight.
void revealKey(GlobalKey key) {
  final context = key.currentContext;
  if (context == null) return;
  Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd, duration: Duration.zero);
  Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart, duration: Duration.zero);
}

String clockTime(double seconds) {
  final s = seconds.isFinite ? seconds.floor().clamp(0, 1 << 30) : 0;
  return '${'${s ~/ 60}'.padLeft(2, '0')}:${'${s % 60}'.padLeft(2, '0')}';
}

String plural(int count, String word) => '$count $word${count == 1 ? '' : 's'}';
