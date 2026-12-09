import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../services/paths.dart';
import 'theme.dart';
import 'widgets.dart';

/// The queue, down the right side: filter, rows with cover thumbnails, drag to reorder.
class QueuePanel extends StatelessWidget {
  const QueuePanel(this.app, {super.key});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final queue = app.queue;
    final shownIndexes = [for (var n = 0; n < queue.length; n++) if (app.matches(queue[n])) n];
    final count = app.filter.isNotEmpty ? '${shownIndexes.length} of ${queue.length}' : '${queue.length}';
    final empty = queue.isEmpty
        ? 'The queue is empty. Press o to add files, or drop them on the window.'
        : shownIndexes.isEmpty
            ? 'No track matches that search.'
            : '';
    final hazy = palette.hazy;

    return Glass(
      border: Border(left: BorderSide(color: hazy ? Ui.fg.withValues(alpha: 0.18) : Ui.rule)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Ui.pad),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Txt('queue', color: palette.accent, ellipsis: false),
            Txt('$count track${queue.length == 1 ? '' : 's'}', color: Ui.dim, ellipsis: false),
          ]),
        ),
        Container(
          height: 1,
          color: Ui.rule,
        ),
        SearchRow(
          prompt: '/',
          focusNode: app.queueSearchFocus,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Ui.pad),
          field: MonoField(controller: app.queueSearch, focusNode: app.queueSearchFocus, placeholder: 'type to filter', onChanged: app.setFilter),
        ),
        Expanded(
          child: empty.isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Ui.pad),
                  child: Txt(empty, color: Ui.dim, ellipsis: false),
                )
              : ListView.builder(
                  controller: app.queueScroll,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemExtent: AppController.queueRowHeight,
                  itemCount: shownIndexes.length,
                  itemBuilder: (context, n) => _QueueRow(app, shownIndexes[n]),
                ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Ui.pad),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Ui.rule))),
          child: ClipRect(
            child: Row(children: [
              const KeyHint('enter', 'play'),
              SizedBox(width: 2 * Ui.ch),
              const KeyHint('del', 'remove'),
              SizedBox(width: 2 * Ui.ch),
              const Flexible(child: KeyHint('shift ↑↓', 'move')),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _QueueRow extends StatefulWidget {
  _QueueRow(this.app, this.index) : super(key: app.queueKey(app.queue[index]));
  final AppController app;
  final int index;

  @override
  State<_QueueRow> createState() => _QueueRowState();
}

class _QueueRowState extends State<_QueueRow> {
  bool _hovered = false;
  bool _dropping = false;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final index = widget.index;
    final item = app.queue[index];
    final palette = Palette.of(context);
    final current = index == app.current;
    final selected = index == app.selected;
    final thumb = app.thumbs[item.path];
    final markColor = current ? palette.accent : Ui.dim;

    final row = Container(
      height: AppController.queueRowHeight,
      padding: const EdgeInsets.symmetric(horizontal: Ui.pad),
      decoration: BoxDecoration(
        color: selected ? palette.tint : (_hovered ? Ui.hover : null),
        border: Border(top: BorderSide(color: _dropping ? palette.accent : const Color(0x00000000))),
      ),
      foregroundDecoration: selected ? BoxDecoration(border: Border(left: BorderSide(color: palette.accent, width: 2))) : null,
      child: Row(children: [
        Txt('${current ? '>' : ' '} ${'${index + 1}'.padLeft(2, '0')}', color: markColor, ellipsis: false),
        SizedBox(width: Ui.ch),
        // An 18px cover shown at twice its size, unsmoothed, so it reads as blocks like the art.
        SizedBox(
          width: 36,
          height: 36,
          child: thumb != null
              ? RawImage(image: thumb, width: 36, height: 36, fit: BoxFit.fill, filterQuality: FilterQuality.none)
              : const Center(child: Txt('%#\n#%', color: Ui.rule, ellipsis: false, align: TextAlign.center)),
        ),
        SizedBox(width: Ui.ch),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Txt(item.title, color: current ? palette.accent : Ui.fg),
            Txt(item.artist.isEmpty ? ' ' : item.artist, color: Ui.dim),
          ]),
        ),
        SizedBox(width: Ui.ch),
        Txt(item.duration > 0 ? clockTime(item.duration) : '', color: Ui.dim, ellipsis: false),
      ]),
    );

    final interactive = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(app.playIndex(index)),
        child: row,
      ),
    );

    final feedback = SizedBox(
      width: 40 * Ui.ch,
      child: Opacity(
        opacity: 0.85,
        child: Container(
          height: AppController.queueRowHeight,
          color: palette.tint,
          padding: const EdgeInsets.symmetric(horizontal: Ui.pad),
          alignment: Alignment.centerLeft,
          child: Txt(item.title, color: Ui.bright),
        ),
      ),
    );

    final target = DragTarget<QueueItem>(
      onWillAcceptWithDetails: (details) {
        final ok = details.data != item;
        if (ok != _dropping) setState(() => _dropping = ok);
        return ok;
      },
      onLeave: (_) => setState(() => _dropping = false),
      onAcceptWithDetails: (details) {
        setState(() => _dropping = false);
        final from = app.queue.indexOf(details.data);
        if (from < 0) return;
        // Dropping on a row puts the track just above it.
        app.moveItem(from, from < index ? index - 1 : index);
      },
      builder: (context, _, _) => interactive,
    );

    // A touch drag scrolls the list, so on phones a long press picks a row up.
    return isMobile
        ? LongPressDraggable<QueueItem>(data: item, feedback: feedback, childWhenDragging: Opacity(opacity: 0.4, child: target), child: target)
        : Draggable<QueueItem>(data: item, feedback: feedback, childWhenDragging: Opacity(opacity: 0.4, child: target), child: target);
  }
}
