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
    ('v', 'visual mode'),
    ('t', 'colour theme'),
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
  ]),
  ('help', [
    ('tab', 'menu'),
    (',', 'settings'),
    ('?', 'this list'),
  ]),
];

/// Every shortcut, in sections that flow into two columns when the window is wide enough.
class HelpPanel extends PanelModel {
  HelpPanel(this.app);
  final AppController app;
  final scroll = ScrollController();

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

  Widget _section((String, List<(String, String)>) section) => Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Section(section.$1),
          for (final (keys, what) in section.$2)
            Padding(
              padding: EdgeInsets.only(left: 4 * Ui.ch, right: 2 * Ui.ch),
              child: Row(children: [
                SizedBox(width: 10 * Ui.ch, child: Txt(keys, color: Ui.bright)),
                SizedBox(width: Ui.ch),
                Expanded(child: Txt(what)),
              ]),
            ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return BoxFrame(title: 'shortcuts', widthCh: 88, children: [
      Flexible(
        child: LayoutBuilder(builder: (context, constraints) {
          final twoColumns = constraints.maxWidth >= 84 * Ui.ch;
          Widget body;
          if (twoColumns) {
            // Split where the two halves come out closest to even, like CSS columns do.
            final heights = [for (final (_, rows) in _sections) rows.length + 2];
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
                Expanded(child: Column(children: [for (final section in _sections.take(split)) _section(section)])),
                Container(width: 1, color: Ui.rule),
                Expanded(child: Column(children: [for (final section in _sections.skip(split)) _section(section)])),
              ]),
            );
          } else {
            body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final section in _sections) _section(section)]);
          }
          return SingleChildScrollView(controller: help.scroll, padding: const EdgeInsets.only(top: 9, bottom: 6), child: body);
        }),
      ),
      const Hints([('↑↓', 'scroll'), ('', 'any other key closes')]),
    ]);
  }
}
