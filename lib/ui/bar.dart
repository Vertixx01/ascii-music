import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../app/controller.dart';
import 'theme.dart';
import 'widgets.dart';

const _volumeCells = 10;

/// A bar drawn in box characters, `━` for what has played and `─` for the rest. Click or drag to seek.
class TextProgress extends StatefulWidget {
  const TextProgress({super.key, required this.fraction, required this.onSeek, this.restColor});

  /// 0..1 of the way through.
  final double fraction;
  final ValueChanged<double> onSeek;
  final Color? restColor;

  @override
  State<TextProgress> createState() => _TextProgressState();
}

class _TextProgressState extends State<TextProgress> {
  bool _hovered = false;
  double? _dragging;
  DateTime _lastSeek = DateTime.fromMillisecondsSinceEpoch(0);

  void _report(Offset local, double width, {bool force = false}) {
    final f = width > 0 ? (local.dx / width).clamp(0.0, 1.0) : 0.0;
    setState(() => _dragging = f);
    final now = DateTime.now();
    if (force || now.difference(_lastSeek).inMilliseconds >= 70) {
      _lastSeek = now;
      widget.onSeek(f);
    }
  }

  void _endDrag() {
    final f = _dragging;
    setState(() => _dragging = null);
    if (f != null) widget.onSeek(f);
  }

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final accent = palette.accent;
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final cells = (width / Ui.ch).floor().clamp(0, 2000);
      final shown = (_dragging ?? widget.fraction).clamp(0.0, 1.0);
      final done = (shown * cells).round();
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => _report(details.localPosition, width, force: true),
          onTapUp: (_) => setState(() => _dragging = null),
          onTapCancel: () => setState(() => _dragging = null),
          onHorizontalDragStart: (details) => _report(details.localPosition, width, force: true),
          onHorizontalDragUpdate: (details) => _report(details.localPosition, width),
          onHorizontalDragEnd: (_) => _endDrag(),
          onHorizontalDragCancel: () => setState(() => _dragging = null),
          // Touch screens get a taller strip to hit, and a handle showing where the finger can grab.
          child: SizedBox(
            height: Ui.touch ? 36 : Ui.barRow,
            child: Stack(alignment: Alignment.centerLeft, children: [
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: '━' * done, style: Ui.text(color: accent)),
                  TextSpan(text: '─' * (cells - done), style: Ui.text(color: _hovered ? c.fg : (widget.restColor ?? c.dim))),
                ]),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
              ),
              if (Ui.touch)
                Positioned(
                  left: (done * Ui.ch - 5).clamp(0.0, math.max(0.0, width - 10)),
                  child: Container(
                    width: 10,
                    height: 18,
                    decoration: BoxDecoration(color: accent, border: Border.all(color: c.bg)),
                  ),
                ),
            ]),
          ),
        ),
      );
    });
  }
}

/// A word on the grid that acts as a button. Toggles carry their shortcut key, which lights up when on.
class BarButton extends StatefulWidget {
  const BarButton({super.key, required this.label, required this.onTap, this.keyName, this.sym = false, this.on = false, this.narrow = false});

  final String label;
  final String? keyName;
  final VoidCallback onTap;

  /// Transport symbols: brighter, a little wider, never inverted when on.
  final bool sym;
  final bool on;

  /// Narrow windows drop the key hints; a lit toggle inverts instead.
  final bool narrow;

  @override
  State<BarButton> createState() => _BarButtonState();
}

class _BarButtonState extends State<BarButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final accent = palette.accent;
    final inverted = _pressed || (widget.narrow && widget.on && !widget.sym);
    final showKey = widget.keyName != null && !widget.narrow;
    final labelColor = inverted
        ? c.bg
        : widget.on
            ? accent
            : _hovered
                ? c.bright
                : (widget.sym || Ui.touch ? c.fg : c.dim);
    final keyLit = widget.on || _pressed;
    final pad = widget.sym ? (Ui.touch ? 1.75 * Ui.ch : Ui.ch) : (Ui.touch ? Ui.ch : Ui.ch / 2);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: Container(
          height: Ui.touch ? Ui.buttonRow : Ui.row,
          padding: EdgeInsets.only(left: showKey ? 0 : pad, right: pad),
          color: inverted ? accent : (_hovered ? c.hover : null),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (showKey) ...[
              Container(
                padding: EdgeInsets.symmetric(horizontal: Ui.ch / 2),
                color: keyLit ? accent : null,
                child: Text(widget.keyName!, style: Ui.text(color: keyLit ? c.bg : c.fg)),
              ),
              SizedBox(width: Ui.ch / 2),
            ],
            Text(widget.label, softWrap: false, style: Ui.text(color: labelColor)),
          ]),
        ),
      ),
    );
  }
}

/// The volume as ten text cells. Click or drag to set it.
class _VolumeBar extends StatefulWidget {
  const _VolumeBar(this.app);
  final AppController app;

  @override
  State<_VolumeBar> createState() => _VolumeBarState();
}

class _VolumeBarState extends State<_VolumeBar> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    final player = widget.app.player;
    final level = (player.volume * _volumeCells).round();
    final filled = player.muted ? 0 : level;
    final width = _volumeCells * Ui.ch;
    void report(Offset local) => widget.app.setVolume((local.dx / width).clamp(0.0, 1.0));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) => report(details.localPosition),
        onHorizontalDragUpdate: (details) => report(details.localPosition),
        child: SizedBox(
          width: width,
          height: Ui.barRow,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '█' * filled, style: Ui.text(color: _hovered ? c.bright : c.fg)),
              TextSpan(text: '░' * (_volumeCells - filled), style: Ui.text(color: c.dim)),
            ])),
          ),
        ),
      ),
    );
  }
}

/// The bottom bar: progress, time and volume on top, the buttons underneath. In mini mode, one row.
class Bar extends StatelessWidget {
  const Bar({super.key, required this.app, required this.frame});
  final AppController app;
  final Listenable frame;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width + 4;
    final touch = Ui.touch;
    final narrow = width < 640 || touch;
    final palette = Palette.of(context);
    final c = palette.colors;
    final hazy = palette.hazy;
    return ListenableBuilder(
      listenable: frame,
      builder: (context, _) {
        final player = app.player;
        final time = player.time;
        final duration = player.duration;
        final progress = Expanded(
          child: TextProgress(
            fraction: duration > 0 ? time / duration : 0,
            onSeek: (at) => player.seek(at * duration),
          ),
        );
        final play = BarButton(label: player.playing ? '> ' : '||', sym: true, on: player.playing, onTap: app.togglePlay);
        final transport = [
          BarButton(label: '<<', sym: true, onTap: app.previous),
          play,
          BarButton(label: '>>', sym: true, onTap: app.next),
        ];
        final gap = narrow ? Ui.ch * 0.75 : 1.5 * Ui.ch;
        final groupGap = narrow ? 1.5 * Ui.ch : 3 * Ui.ch;
        Widget spaced(List<Widget> items, double space) => Row(mainAxisSize: MainAxisSize.min, children: [
              for (var n = 0; n < items.length; n++) ...[if (n > 0) SizedBox(width: space), items[n]],
            ]);

        final Widget content;
        if (app.mini) {
          content = SizedBox(
            height: Ui.barRow,
            child: Row(children: [spaced(transport, Ui.ch), SizedBox(width: Ui.ch), progress]),
          );
        } else {
          final repeat = app.settings.repeat;
          content = Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              height: Ui.barRow,
              child: Row(children: [
                progress,
                SizedBox(width: 2 * Ui.ch),
                Text.rich(TextSpan(children: [
                  TextSpan(text: clockTime(time), style: Ui.text(color: c.bright)),
                  TextSpan(text: ' / ${clockTime(duration)}', style: Ui.text(color: c.dim)),
                ])),
                // Phones have volume keys of their own.
                if (!touch) ...[
                  SizedBox(width: 2 * Ui.ch),
                  Txt('vol', color: c.dim),
                  if (!narrow) ...[SizedBox(width: Ui.ch), _VolumeBar(app)],
                  SizedBox(width: Ui.ch),
                  GestureDetector(
                    onTap: () {
                      app.player.toggleMute();
                      app.changed();
                    },
                    child: Txt(player.muted ? 'mute' : '${(player.volume * 100).round()}%'.padLeft(4), color: c.bright),
                  ),
                ],
              ]),
            ),
            if (touch)
              SizedBox(height: Ui.buttonRow, child: _touchButtons(width, transport))
            else
              SizedBox(
              height: Ui.barRow,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  spaced(transport, gap),
                  SizedBox(width: groupGap),
                  spaced([
                    BarButton(label: 'shuf', keyName: 's', on: app.settings.shuffle, narrow: narrow, onTap: app.toggleShuffle),
                    BarButton(label: repeat == 'off' ? 'rep' : 'rep ${repeat == 'one' ? '1' : 'all'}', keyName: 'r', on: repeat != 'off', narrow: narrow, onTap: app.cycleRepeat),
                  ], gap),
                  SizedBox(width: groupGap),
                  spaced([
                    BarButton(label: 'vis', keyName: 'v', narrow: narrow, onTap: app.cycleVisual),
                    BarButton(label: 'thm', keyName: 't', narrow: narrow, onTap: app.cycleTheme),
                  ], gap),
                  SizedBox(width: groupGap),
                  spaced([
                    BarButton(label: 'lyr', keyName: 'y', on: app.lyricsOpen, narrow: narrow, onTap: app.toggleLyrics),
                    BarButton(label: 'amb', keyName: 'b', on: app.ambient, narrow: narrow, onTap: app.toggleAmbient),
                    BarButton(label: 'cin', keyName: 'k', on: app.cinema, narrow: narrow, onTap: app.toggleCinema),
                    BarButton(label: 'que', keyName: 'l', on: app.queueOpen, narrow: narrow, onTap: app.toggleQueue),
                    BarButton(
                      label: 'menu',
                      keyName: 'tab',
                      narrow: narrow,
                      onTap: () => app.menu.isOpen ? app.closePanels() : app.show(app.menu.open),
                    ),
                  ], gap),
                ]),
              ),
            ),
          ]);
        }
        return Glass(
          border: Border(top: BorderSide(color: hazy ? c.fg.withValues(alpha: 0.18) : c.rule)),
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: Ui.pad),
          child: content,
        );
      },
    );
  }

  /// The touch screen's button row: big transport buttons, then the views, as many as fit.
  Widget _touchButtons(double width, List<Widget> transport) {
    final room = width / Ui.ch;
    final repeat = app.settings.repeat;
    final views = [
      BarButton(label: 'lyr', on: app.lyricsOpen, narrow: true, onTap: app.toggleLyrics),
      BarButton(label: 'cin', on: app.cinema, narrow: true, onTap: app.toggleCinema),
      if (room >= 52) BarButton(label: 'amb', on: app.ambient, narrow: true, onTap: app.toggleAmbient),
      BarButton(label: 'que', on: app.queueOpen, narrow: true, onTap: app.toggleQueue),
      BarButton(label: 'menu', narrow: true, onTap: () => app.menu.isOpen ? app.closePanels() : app.show(app.menu.open)),
    ];
    final modes = [
      BarButton(label: 'shuf', on: app.settings.shuffle, narrow: true, onTap: app.toggleShuffle),
      BarButton(label: repeat == 'off' ? 'rep' : 'rep ${repeat == 'one' ? '1' : 'all'}', on: repeat != 'off', narrow: true, onTap: app.cycleRepeat),
    ];
    return Row(
      children: [
        ...transport,
        const Spacer(),
        if (room >= 60) ...[...modes, SizedBox(width: Ui.ch)],
        ...views,
      ],
    );
  }
}

/// Turns the mouse wheel into volume steps.
void wheelVolume(PointerSignalEvent event, AppController app) {
  if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
  app.setVolume(app.player.volume - event.scrollDelta.dy.sign * 0.05);
}
