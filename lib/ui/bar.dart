import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../app/controller.dart';
import 'theme.dart';
import 'widgets.dart';

const _volumeCells = 10;

/// A bar drawn in box characters, `━` for what has played and `─` for the rest. Click or drag to seek.
class TextProgress extends StatefulWidget {
  const TextProgress({super.key, required this.fraction, required this.onSeek, this.restColor = Ui.dim});

  /// 0..1 of the way through.
  final double fraction;
  final ValueChanged<double> onSeek;
  final Color restColor;

  @override
  State<TextProgress> createState() => _TextProgressState();
}

class _TextProgressState extends State<TextProgress> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = Palette.of(context).accent;
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final cells = (width / Ui.ch).floor().clamp(0, 2000);
      final done = (widget.fraction.clamp(0.0, 1.0) * cells).round();
      void report(Offset local) => widget.onSeek((local.dx / width).clamp(0.0, 1.0));
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => report(details.localPosition),
          onHorizontalDragStart: (details) => report(details.localPosition),
          onHorizontalDragUpdate: (details) => report(details.localPosition),
          child: SizedBox(
            height: Ui.barRow,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: '━' * done, style: Ui.text(color: accent)),
                  TextSpan(text: '─' * (cells - done), style: Ui.text(color: _hovered ? Ui.fg : widget.restColor)),
                ]),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
              ),
            ),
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
    final accent = Palette.of(context).accent;
    final inverted = _pressed || (widget.narrow && widget.on && !widget.sym);
    final showKey = widget.keyName != null && !widget.narrow;
    final labelColor = inverted
        ? Ui.bg
        : widget.on
            ? accent
            : _hovered
                ? Ui.bright
                : (widget.sym ? Ui.fg : Ui.dim);
    final keyLit = widget.on || _pressed;
    final pad = widget.sym ? Ui.ch : Ui.ch / 2;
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
          height: Ui.row,
          padding: EdgeInsets.only(left: showKey ? 0 : pad, right: pad),
          color: inverted ? accent : (_hovered ? Ui.hover : null),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (showKey) ...[
              Container(
                padding: EdgeInsets.symmetric(horizontal: Ui.ch / 2),
                color: keyLit ? accent : null,
                child: Text(widget.keyName!, style: Ui.text(color: keyLit ? Ui.bg : Ui.fg)),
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
              TextSpan(text: '█' * filled, style: Ui.text(color: _hovered ? Ui.bright : Ui.fg)),
              TextSpan(text: '░' * (_volumeCells - filled), style: Ui.text(color: Ui.dim)),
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
    // The window's own border takes a pixel or two; breakpoints follow the window's size, as CSS did.
    final width = MediaQuery.sizeOf(context).width + 4;
    final narrow = width < 640;
    final hazy = Palette.of(context).hazy;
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
        final gap = narrow ? Ui.ch : 1.5 * Ui.ch;
        final groupGap = narrow ? 2 * Ui.ch : 3 * Ui.ch;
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
                  TextSpan(text: clockTime(time), style: Ui.text(color: Ui.bright)),
                  TextSpan(text: ' / ${clockTime(duration)}', style: Ui.text(color: Ui.dim)),
                ])),
                SizedBox(width: 2 * Ui.ch),
                const Txt('vol', color: Ui.dim),
                if (!narrow) ...[SizedBox(width: Ui.ch), _VolumeBar(app)],
                SizedBox(width: Ui.ch),
                Txt(player.muted ? 'mute' : '${(player.volume * 100).round()}%'.padLeft(4), color: Ui.bright),
              ]),
            ),
            SizedBox(
              height: Ui.barRow,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  maxWidth: double.infinity,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    spaced(transport, gap),
                    SizedBox(width: groupGap),
                    spaced([
                      BarButton(label: 'shuf', keyName: 's', on: app.settings.shuffle, narrow: narrow, onTap: app.toggleShuffle),
                      BarButton(label: repeat == 'off' ? 'rep' : 'rep ${repeat == 'one' ? '1' : 'all'}', keyName: 'r', on: repeat != 'off', narrow: narrow, onTap: app.cycleRepeat),
                    ], gap),
                    if (width >= 500) ...[
                      SizedBox(width: groupGap),
                      spaced([
                        BarButton(label: 'vis', keyName: 'v', narrow: narrow, onTap: app.cycleVisual),
                        if (width >= 700) BarButton(label: 'thm', keyName: 't', narrow: narrow, onTap: app.cycleTheme),
                      ], gap),
                    ],
                    SizedBox(width: groupGap),
                    spaced([
                      BarButton(label: 'lyr', keyName: 'y', on: app.lyricsOpen, narrow: narrow, onTap: app.toggleLyrics),
                      BarButton(label: 'amb', keyName: 'b', on: app.ambient, narrow: narrow, onTap: app.toggleAmbient),
                      if (width >= 560) BarButton(label: 'cin', keyName: 'k', on: app.cinema, narrow: narrow, onTap: app.toggleCinema),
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
            ),
          ]);
        }
        return Glass(
          border: Border(top: BorderSide(color: hazy ? Ui.fg.withValues(alpha: 0.18) : Ui.rule)),
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: Ui.pad),
          child: content,
        );
      },
    );
  }
}

/// Turns the mouse wheel into volume steps.
void wheelVolume(PointerSignalEvent event, AppController app) {
  if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
  app.setVolume(app.player.volume - event.scrollDelta.dy.sign * 0.05);
}
