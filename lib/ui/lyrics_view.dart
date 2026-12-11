import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../core/lyrics.dart';
import 'theme.dart';

/// Gaps longer than this between lines get a drawn interlude.
const _interludeSeconds = 5.0;
const _interludeCells = 16;

/// After the listener scrolls by hand, leave the view alone for this long.
const _handsOff = Duration(milliseconds: 3500);

/// How the lyrics are set: the normal view, or the large column of the cinema view.
class LyricsStyle {
  const LyricsStyle({
    required this.fontPx,
    required this.lineH,
    required this.bgFontPx,
    required this.bgLineH,
    required this.linePad,
    required this.padding,
    this.mask = false,
  });

  final double fontPx;
  final double lineH;
  final double bgFontPx;
  final double bgLineH;
  final double linePad;
  final EdgeInsets Function(Size window) padding;
  final bool mask;

  static final normal = LyricsStyle(
    fontPx: 17,
    lineH: 28,
    bgFontPx: 13,
    bgLineH: 20,
    linePad: 4,
    padding: (window) => EdgeInsets.fromLTRB(Ui.pad * 2, window.height * 0.34, Ui.pad * 2, window.height * 0.5),
  );

  static final cinema = LyricsStyle(
    fontPx: 24,
    lineH: 38,
    bgFontPx: 16,
    bgLineH: 24,
    linePad: 8,
    mask: true,
    padding: (window) => EdgeInsets.fromLTRB(0, window.height * 0.38, 4 * Ui.ch, window.height * 0.5),
  );

  static final cinemaNarrow = LyricsStyle(
    fontPx: 18,
    lineH: 28,
    bgFontPx: 16,
    bgLineH: 24,
    linePad: 8,
    mask: true,
    padding: (window) => EdgeInsets.fromLTRB(3 * Ui.ch, window.height * 0.12, 3 * Ui.ch, window.height * 0.3),
  );
}

class _Item {
  _Item(this.time, this.end, this.line);
  final double time;
  final double end;
  final LyricLine? line;
  final key = GlobalKey();
}

/// The full lyrics view: every line in a virtualized scrolling list, the current one lit and
/// filled in word by word as it is sung.
class LyricsView extends StatefulWidget {
  const LyricsView({
    super.key,
    required this.lyrics,
    required this.version,
    required this.emptyMessage,
    required this.time,
    required this.kick,
    required this.onSeek,
    required this.style,
    this.playing,
  });

  final Lyrics lyrics;
  final int version;
  final String emptyMessage;
  final double Function() time;
  final double Function() kick;
  final void Function(double seconds) onSeek;
  final bool Function()? playing;
  final LyricsStyle style;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  late final Ticker _ticker;
  List<_Item> _items = [];
  int _active = -2;
  DateTime _lastUserScroll = DateTime.fromMillisecondsSinceEpoch(0);
  double _lastTime = -1;

  /// The time and kick of the current frame, for the few lines that change every frame.
  final _frame = ValueNotifier<(double, double)>((0, 0));

  @override
  void initState() {
    super.initState();
    _build();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void didUpdateWidget(LyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.version != widget.version) {
      _build();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scroll.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _build() {
    _items = [];
    _active = -2;
    _lastTime = -1;
    if (!widget.lyrics.synced) {
      _items = [for (final line in widget.lyrics.lines) _Item(line.time, line.end, line)];
      return;
    }
    var previousEnd = 0.0;
    for (final line in widget.lyrics.lines) {
      if (!line.background && line.time - previousEnd > _interludeSeconds) _items.add(_Item(previousEnd, line.time, null));
      _items.add(_Item(line.time, line.end, line));
      if (!line.background) previousEnd = math.max(previousEnd, line.end);
    }
  }

  void _tick(Duration _) {
    if (!widget.lyrics.synced) return;
    final time = widget.time();
    final kick = widget.kick();
    final isPlaying = widget.playing?.call() ?? true;
    final index = lineAt(_items, (item) => item.time, time);
    if (!isPlaying && time == _lastTime && index == _active && kick < 0.01) return;
    _lastTime = time;
    _frame.value = (time, kick);
    if (index == _active) return;
    setState(() => _active = index);
    if (DateTime.now().difference(_lastUserScroll) > _handsOff) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo(math.max(0, index)));
    }
  }

  void _scrollTo(int index) {
    if (index >= _items.length || !_scroll.hasClients) return;
    final object = _items[index].key.currentContext?.findRenderObject();
    if (object == null) {
      final position = _scroll.position;
      if (position.maxScrollExtent > 0 && _items.isNotEmpty) {
        final approx = (index / _items.length) * position.maxScrollExtent;
        _scroll.animateTo(approx.clamp(position.minScrollExtent, position.maxScrollExtent), duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(object);
    if (viewport == null) return;
    final top = viewport.getOffsetToReveal(object, 0).offset;
    final position = _scroll.position;
    final target = (top - position.viewportDimension * 0.36).clamp(position.minScrollExtent, position.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 450), curve: Curves.easeInOut);
  }

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    final style = widget.style;
    final window = MediaQuery.sizeOf(context);
    final kind = widget.lyrics.kind;
    Widget list;

    if (kind == LyricKind.none) {
      list = SingleChildScrollView(
        controller: _scroll,
        padding: style.padding(window),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 52 * Ui.ch),
            child: Text(widget.emptyMessage, style: Ui.text(color: c.dim)),
          ),
        ),
      );
    } else if (kind == LyricKind.static) {
      final base = style.padding(window);
      final padding = EdgeInsets.fromLTRB(base.left, 54, base.right, 40);
      list = ListView.builder(
        controller: _scroll,
        padding: padding,
        itemCount: _items.length,
        itemBuilder: (context, n) {
          final line = _items[n].line!;
          return Text(
            line.text.isEmpty ? ' ' : line.text,
            textAlign: line.right ? TextAlign.right : TextAlign.left,
            style: Ui.text(color: c.fg, size: 14, height: 22),
          );
        },
      );
    } else {
      list = ListView.builder(
        controller: _scroll,
        padding: style.padding(window),
        cacheExtent: 300,
        itemCount: _items.length,
        itemBuilder: (context, n) => _line(context, n),
      );
    }

    list = NotificationListener<ScrollStartNotification>(
      onNotification: (notification) {
        if (notification.dragDetails != null) _lastUserScroll = DateTime.now();
        return false;
      },
      child: Listener(
        onPointerSignal: (_) => _lastUserScroll = DateTime.now(),
        onPointerDown: (_) => _lastUserScroll = DateTime.now(),
        child: ScrollConfiguration(behavior: const _NoScrollbar(), child: list),
      ),
    );
    if (style.mask) {
      list = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xff000000), Color(0xff000000), Color(0x00000000)],
          stops: [0, 0.2, 0.75, 1],
        ).createShader(bounds),
        child: list,
      );
    }
    return list;
  }

  Widget _line(BuildContext context, int n) {
    final c = Palette.of(context).colors;
    final palette = Palette.of(context);
    final item = _items[n];
    final style = widget.style;
    final line = item.line;
    final active = n == _active;
    if (line == null) {
      if (!active) return SizedBox(key: item.key);
      return Padding(
        key: item.key,
        padding: EdgeInsets.symmetric(vertical: style.linePad),
        child: ValueListenableBuilder(
          valueListenable: _frame,
          builder: (context, frame, _) {
            final filled = (math.min(1.0, (frame.$1 - item.time) / (item.end - item.time)) * _interludeCells).round().clamp(0, _interludeCells);
            final text = '[${'=' * filled}${filled < _interludeCells ? '>' : ''}${' ' * math.max(0, _interludeCells - filled - 1)}]';
            return Text(text, softWrap: false, style: Ui.text(color: palette.accent, size: style.fontPx, height: style.lineH));
          },
        ),
      );
    }
    final distance = (n - _active).abs();
    final near = n >= _active - 2 && n <= _active + 1;
    final fontPx = line.background ? style.bgFontPx : style.fontPx;
    final lineH = line.background ? style.bgLineH : style.lineH;
    return _LineRow(
      key: item.key,
      onTap: () => widget.onSeek(line.time),
      padding: EdgeInsets.only(top: line.background ? 0 : style.linePad, bottom: style.linePad),
      opacity: active ? 1 : math.max(0.22, 0.62 - 0.1 * distance),
      builder: (hovered) {
        if (!near) {
          final color = n < _active ? c.fg : (hovered ? c.fg : c.dim);
          return Text(line.text, textAlign: line.right ? TextAlign.right : TextAlign.left, style: Ui.text(color: color, size: fontPx, height: lineH));
        }
        return ValueListenableBuilder(
          valueListenable: _frame,
          builder: (context, frame, _) => _words(context, line, frame.$1, active ? frame.$2 : null, n < _active, hovered, fontPx, lineH),
        );
      },
    );
  }

  Widget _words(BuildContext context, LyricLine line, double time, double? kick, bool past, bool hovered, double fontPx, double lineH) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final accent = palette.accent;
    final active = kick != null;
    final base = active ? c.dim : (past || hovered ? c.fg : c.dim);
    final shadows = active ? [Shadow(color: accent.withValues(alpha: 0.7), blurRadius: 4 + 14 * kick)] : null;
    TextStyle styled(Color color) => Ui.text(color: color, size: fontPx, height: lineH).copyWith(shadows: shadows);
    final spans = <TextSpan>[];
    for (final word in line.words) {
      if (!active || time < word.time) {
        spans.add(TextSpan(text: word.text, style: styled(base)));
      } else if (time >= word.end) {
        spans.add(TextSpan(text: word.text, style: styled(c.bright)));
      } else {
        final steps = math.max(1, word.text.trimRight().length);
        final sung = (((time - word.time) / math.max(0.01, word.end - word.time)) * steps).ceil().clamp(0, word.text.length);
        spans.add(TextSpan(text: word.text.substring(0, sung), style: styled(accent)));
        spans.add(TextSpan(text: word.text.substring(sung), style: styled(c.dim)));
      }
    }
    return Text.rich(TextSpan(children: spans), textAlign: line.right ? TextAlign.right : TextAlign.left);
  }
}

class _LineRow extends StatefulWidget {
  const _LineRow({super.key, required this.onTap, required this.padding, required this.opacity, required this.builder});
  final VoidCallback onTap;
  final EdgeInsets padding;
  final double opacity;
  final Widget Function(bool hovered) builder;

  @override
  State<_LineRow> createState() => _LineRowState();
}

class _LineRowState extends State<_LineRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedOpacity(
            opacity: widget.opacity,
            duration: const Duration(milliseconds: 400),
            child: Padding(padding: widget.padding, child: widget.builder(_hovered)),
          ),
        ),
      );
}

class _NoScrollbar extends ScrollBehavior {
  const _NoScrollbar();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Set<PointerDeviceKind> get dragDevices => {PointerDeviceKind.touch, PointerDeviceKind.trackpad, PointerDeviceKind.stylus};
}
