import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'theme.dart';

/// One line of text in the UI font.
class Txt extends StatelessWidget {
  const Txt(this.text, {super.key, this.color, this.size = Ui.fontPx, this.height, this.ellipsis = true, this.align, this.background, this.shadows});

  final String text;
  final Color? color;
  final double size;
  final double? height;
  final bool ellipsis;
  final TextAlign? align;
  final Color? background;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    return Text(
      text,
      maxLines: ellipsis ? 1 : null,
      softWrap: !ellipsis,
      overflow: ellipsis ? TextOverflow.ellipsis : TextOverflow.visible,
      textAlign: align,
      style: Ui.text(color: color ?? c.fg, size: size, height: height).copyWith(backgroundColor: background, shadows: shadows),
    );
  }
}

/// A solid block over the art, or frosted glass in the hazy window style.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding, this.solid, this.glass = 0.58, this.border, this.radius = 0});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? solid;

  /// Opacity of the dark layer in the hazy style (kept high enough to preserve legibility).
  final double glass;
  final Border? border;

  /// Corner radius, for the rounded border style.
  final double radius;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final hazy = palette.hazy;
    final bg = palette.colors.bg;
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: hazy ? bg.withValues(alpha: glass) : solid ?? bg,
        border: border,
        borderRadius: radius > 0 ? BorderRadius.circular(radius) : null,
      ),
      child: child,
    );
    if (!hazy) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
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
  const Hover({super.key, required this.child, this.onTap, this.onDoubleTap, this.selected = false, this.marker = true, this.padding, this.hoverColor, this.onEnter, this.builder});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final bool selected;

  /// Draw the accent bar on the left edge of a selected row.
  final bool marker;
  final EdgeInsetsGeometry? padding;
  final Color? hoverColor;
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
    final color = widget.selected ? palette.tint : (_hovered ? (widget.hoverColor ?? palette.colors.hover) : null);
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

/// Clickable terminal action button (`[label]` or `key label`) for touch & mouse parity.
class ActionButton extends StatefulWidget {
  const ActionButton(this.label, {super.key, this.keyName, required this.onTap, this.primary = false, this.enabled = true});

  final String label;
  final String? keyName;
  final VoidCallback? onTap;
  final bool primary;
  final bool enabled;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final active = widget.enabled && widget.onTap != null;
    final bg = !active
        ? null
        : widget.primary
            ? (_hovered ? c.bright : palette.accent)
            : (_hovered ? c.hover : null);
    final fg = !active
        ? c.dim
        : widget.primary
            ? c.bg
            : (_hovered ? c.bright : palette.accent);
    return MouseRegion(
      cursor: active ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? widget.onTap : null,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: Ui.ch, vertical: 2),
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: active ? (widget.primary ? palette.accent : c.rule) : c.rule),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.keyName != null && widget.keyName!.isNotEmpty) ...[
              Text(widget.keyName!, style: Ui.text(color: widget.primary ? c.bg : c.bright)),
              SizedBox(width: Ui.ch * 0.75),
            ],
            Text(widget.label, style: Ui.text(color: fg)),
          ]),
        ),
      ),
    );
  }
}

/// A wrapped row of clickable terminal buttons inside a panel footer/toolbar.
class ActionBar extends StatelessWidget {
  const ActionBar(this.children, {super.key, this.ruled = true});
  final List<Widget> children;
  final bool ruled;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(vertical: 6, horizontal: 2 * Ui.ch),
      decoration: ruled ? BoxDecoration(border: Border(top: BorderSide(color: c.rule))) : null,
      child: Wrap(spacing: Ui.ch, runSpacing: 6, children: children),
    );
  }
}

/// A key name followed by what it does, as the boxes' footers show them.
class KeyHint extends StatelessWidget {
  const KeyHint(this.keys, this.action, {super.key, this.onTap});
  final String keys;
  final String action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    final text = Text.rich(
      TextSpan(children: [
        TextSpan(text: keys, style: Ui.text(color: c.bright)),
        TextSpan(text: keys.isEmpty ? action : ' $action', style: Ui.text(color: onTap != null ? c.fg : c.dim)),
      ]),
      maxLines: 1,
      softWrap: false,
    );
    if (onTap == null) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: text),
    );
  }
}

/// The row of key hints along the bottom of a box.
class Hints extends StatelessWidget {
  const Hints(this.pairs, {super.key});
  final List<(String, String)> pairs;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(vertical: 6, horizontal: 2 * Ui.ch),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.rule))),
      child: Wrap(spacing: 2 * Ui.ch, runSpacing: 2, children: [for (final (keys, action) in pairs) KeyHint(keys, action)]),
    );
  }
}

/// A section name followed by a rule running to the edge.
class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.padding});
  final String title;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    return Padding(
      padding: padding ?? EdgeInsets.fromLTRB(2 * Ui.ch, 9, 2 * Ui.ch, 0),
      child: Row(children: [
        Txt(title, color: c.dim, ellipsis: false),
        SizedBox(width: Ui.ch),
        Expanded(child: Container(height: 1, color: c.rule)),
      ]),
    );
  }
}

/// The darkened area a box sits in. A click outside the box closes it.
class OverlayArea extends StatelessWidget {
  const OverlayArea({super.key, required this.child, required this.onClose, this.onTapInside});

  final Widget child;
  final VoidCallback onClose;
  final VoidCallback? onTapInside;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      child: Container(
        color: palette.colors.bg.withValues(alpha: palette.hazy ? 0.45 : 0.74),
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
    final c = palette.colors;
    final hazy = palette.hazy;
    final line = hazy ? c.fg.withValues(alpha: 0.3) : c.dim;
    final style = palette.borders;
    final content = Column(mainAxisSize: full ? MainAxisSize.max : MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    final Widget box = Glass(
      border: Border.all(color: line, width: style == 'heavy' ? 2 : 1),
      radius: style == 'rounded' ? 6 : 0,
      padding: EdgeInsets.only(top: hazy ? Ui.row : 0),
      // A double border: a second line two pixels inside the first.
      child: style == 'double'
          ? Container(
              margin: const EdgeInsets.all(2),
              decoration: BoxDecoration(border: Border.all(color: line)),
              child: content,
            )
          : content,
    );
    final titled = Stack(clipBehavior: Clip.none, children: [
      if (full) Positioned.fill(child: box) else box,
      Positioned(
        top: hazy ? 2 : -Ui.row / 2 - 1,
        left: hazy ? 2 * Ui.ch : Ui.ch,
        child: Container(
          color: hazy ? null : c.bg,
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
  const MonoField({
    super.key,
    required this.controller,
    required this.focusNode,
    this.placeholder = '',
    this.maxLength,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final int? maxLength;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    return Stack(children: [
      ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => value.text.isEmpty ? Txt(placeholder, color: c.dim) : const SizedBox.shrink(),
      ),
      EditableText(
        controller: controller,
        focusNode: focusNode,
        style: Ui.text(color: c.bright),
        cursorColor: palette.accent,
        backgroundCursorColor: c.dim,
        selectionColor: palette.accent.withValues(alpha: 0.6),
        maxLines: 1,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textInputAction: textInputAction ?? (onSubmitted != null ? TextInputAction.search : TextInputAction.done),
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
  const SearchRow({super.key, required this.prompt, required this.field, required this.focusNode, this.padding, this.trailing});

  final String prompt;
  final Widget field;
  final FocusNode focusNode;
  final EdgeInsetsGeometry? padding;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, _) {
        final focused = focusNode.hasFocus;
        return GestureDetector(
          onTap: focusNode.requestFocus,
          child: Container(
            padding: padding ?? EdgeInsets.fromLTRB(2 * Ui.ch, 9, 2 * Ui.ch, 6),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: focused ? palette.accent : c.rule))),
            child: Row(children: [
              Txt(prompt, color: focused ? palette.accent : c.dim, ellipsis: false),
              SizedBox(width: Ui.ch),
              Expanded(child: field),
              if (trailing != null) ...[SizedBox(width: Ui.ch), trailing!],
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
    final palette = Palette.of(context);
    return Container(
      padding: EdgeInsets.fromLTRB(2 * Ui.ch, ruled ? 6 : 0, 2 * Ui.ch, 6),
      decoration: ruled ? BoxDecoration(border: Border(top: BorderSide(color: palette.colors.rule))) : null,
      child: Txt(text, color: palette.accent, ellipsis: false),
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
