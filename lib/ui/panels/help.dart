import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

const _sections = <(String, List<(String, String)>)>[
  ('playback', [
    ('space', 'play or pause'),
    ('← →', 'seek 5 seconds'),
    ('↑ ↓', 'volume (or scroll)'),
    ('n  p', 'next, previous track'),
    ('s', 'shuffle'),
    ('r', 'repeat: off, all, one'),
    ('m', 'mute'),
    ('q', 'equalizer'),
    ('z', 'sleep timer: 15 to 60 min, end of track'),
  ]),
  ('queue', [
    ('l', 'show or hide the queue'),
    ('/', 'filter the queue'),
    ('enter', 'play the selected track'),
    ('del', 'remove the selected track'),
    ('shift ↑ ↓', 'move the selected track'),
    ('o  f', 'open files, open a folder'),
    ('d', 'search online, or paste a link'),
    ('j', 'library: albums in the music folder'),
    ('u', 'playlists'),
  ]),
  ('view', [
    ('v', 'visual mode (auto picks one)'),
    ('t', 'colour theme'),
    ('shift t', 'themes and the theme marketplace'),
    ('shift p', 'plugins and Spotify login'),
    ('w', 'window style: terminal, hazy'),
    ('+  -', 'glyph size'),
    ('x', 'effect strength'),
    ('g', 'background glow'),
    ('y', 'lyrics view'),
    ('b', 'ambient mode'),
    ('k', 'cinema view'),
    ('h', 'show or hide track info'),
    ('i', 'mini mode'),
    ('a', 'always on top'),
  ]),
  ('export', [
    ('e', 'save the art as a PNG'),
    ('c', 'copy the art as text'),
    ('.', 'record a clip of the art'),
    ('tab', 'menu: month recap card, connections'),
  ]),
  ('help', [
    ('tab', 'menu'),
    (',', 'settings'),
    ('?', 'this list'),
  ]),
];

/// The touch screen's version: what fingers do, and where the rest lives.
const _touchSections = <(String, List<(String, String)>)>[
  ('on the art', [('double tap', 'play or pause'), ('swipe left', 'next track'), ('swipe right', 'previous track'), ('swipe up', 'queue'), ('swipe down', 'lyrics view'), ('hold', 'menu')]),
  (
    'the controls',
    [
      ('|<  >|', 'previous, next track'),
      ('play', 'play or pause'),
      ('shuffle', 'shuffle the queue'),
      ('repeat', 'off, all, one'),
      ('time bar', 'tap or drag to jump'),
      ('lyrics', 'all the lyrics; tap a line to jump to it'),
      ('queue', 'what plays next'),
      ('ambient', 'the art fills the screen; tap for controls'),
      ('menu', 'files, library, playlists, search, equalizer, themes, settings'),
    ],
  ),
  ('lists', [('tap', 'play or open a row'), ('hold', 'select a row, for the buttons below it'), ('swipe left', 'remove a track from the queue'), ('hold, drag', 'move a track in the queue')]),
  ('anywhere', [('back', 'close what is open, one step at a time; on the player it leaves the music playing'), ('tap outside', 'close a box')]),
];

/// Every shortcut, in sections that flow into two columns when the window is wide enough.
class HelpPanel extends PanelModel {
  HelpPanel(this.app);
  final AppController app;
  final scroll = ScrollController();

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  bool handleKey(Keypress key) {
    // The list can be taller than a small window: arrows scroll it, anything else closes it.
    final lines = const {'ArrowUp': -3, 'ArrowDown': 3, 'PageUp': -12, 'PageDown': 12}[key.key];
    if (lines != null && scroll.hasClients) {
      scroll.jumpTo((scroll.offset + lines * Ui.row).clamp(0, scroll.position.maxScrollExtent));
    } else if (lines == null) {
      close();
    }
    return true;
  }
}

class HelpBox extends StatelessWidget {
  const HelpBox(this.help, {super.key});
  final HelpPanel help;

  Widget _section(BuildContext context, (String, List<(String, String)>) section) {
    final c = Palette.of(context).colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Section(section.$1),
        for (final (keys, what) in section.$2)
          Padding(
            padding: EdgeInsets.only(left: 4 * Ui.ch, right: 2 * Ui.ch),
            child: Row(children: [
              SizedBox(width: (Ui.touch ? 12 : 10) * Ui.ch, child: Txt(keys, color: c.bright)),
              SizedBox(width: Ui.ch),
              // Touch descriptions are longer and may wrap; the shortcut list is kept to one line each.
              Expanded(child: Txt(what, ellipsis: !Ui.touch)),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    final sections = Ui.touch ? _touchSections : _sections;
    return BoxFrame(title: Ui.touch ? 'gestures' : 'shortcuts', widthCh: 88, children: [
      Flexible(
        child: LayoutBuilder(builder: (context, constraints) {
          final twoColumns = constraints.maxWidth >= 84 * Ui.ch;
          Widget body;
          if (twoColumns) {
            final heights = [for (final (_, rows) in sections) rows.length + 2];
            final total = heights.fold(0, (a, b) => a + b);
            var split = 1;
            var best = 1 << 30;
            var run = 0;
            for (var n = 0; n < heights.length - 1; n++) {
              run += heights[n];
              final worst = run > total - run ? run : total - run;
              if (worst < best) {
                best = worst;
                split = n + 1;
              }
            }
            body = IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: Column(children: [for (final section in sections.take(split)) _section(context, section)])),
                Container(width: 1, color: c.rule),
                Expanded(child: Column(children: [for (final section in sections.skip(split)) _section(context, section)])),
              ]),
            );
          } else {
            body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final section in sections) _section(context, section)]);
          }
          return SingleChildScrollView(controller: help.scroll, padding: const EdgeInsets.only(top: 9, bottom: 6), child: body);
        }),
      ),
      ActionBar([
        ActionButton('close', keyName: 'esc', onTap: help.close),
      ]),
    ]);
  }
}
