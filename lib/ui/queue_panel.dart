import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app/controller.dart';
import '../core/models.dart';
import 'theme.dart';
import 'widgets.dart';

/// The queue, down the right side: filter, rows with lazy cover thumbnails, drag & buttons to reorder.
class QueuePanel extends StatelessWidget {
  const QueuePanel(this.app, {super.key});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final queue = app.queue;
    final shownIndexes = [for (var n = 0; n < queue.length; n++) if (app.matches(queue[n])) n];
    final count = app.filter.isNotEmpty ? '${shownIndexes.length} of ${queue.length}' : '${queue.length}';
    final empty = queue.isEmpty
        ? (Ui.touch ? 'The queue is empty. Open files, or play an album from the library.' : 'The queue is empty. Press o to add files, or drop them on the window.')
        : shownIndexes.isEmpty
            ? 'No track matches that search.'
            : '';
    final hazy = palette.hazy;

    return Glass(
      border: Border(left: BorderSide(color: hazy ? c.fg.withValues(alpha: 0.18) : c.rule)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Ui.pad),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Txt('queue', color: palette.accent, ellipsis: false),
            Txt('$count track${queue.length == 1 ? '' : 's'}', color: c.dim, ellipsis: false),
          ]),
        ),
        Container(height: 1, color: c.rule),
        SearchRow(
          prompt: '/',
          focusNode: app.queueSearchFocus,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Ui.pad),
          field: MonoField(
            controller: app.queueSearch,
            focusNode: app.queueSearchFocus,
            placeholder: 'type to filter',
            onChanged: app.setFilter,
            onSubmitted: (_) {
              if (app.selected < app.queue.length && app.matches(app.queue[app.selected])) {
                unawaited(app.playIndex(app.selected));
              }
              app.queueSearchFocus.unfocus();
              app.rootFocus.requestFocus();
            },
          ),
        ),
        Expanded(
          child: empty.isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Ui.pad),
                  child: Txt(empty, color: c.dim, ellipsis: false),
                )
              : ListView.builder(
                  controller: app.queueScroll,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemExtent: AppController.queueRowHeight,
                  itemCount: shownIndexes.length,
                  itemBuilder: (context, n) => _QueueRow(app, shownIndexes[n]),
                ),
        ),
        ActionBar([
          ActionButton('play', keyName: 'enter', enabled: queue.isNotEmpty, onTap: () => unawaited(app.playIndex(app.selected))),
          ActionButton('↑', enabled: queue.isNotEmpty && app.selected > 0, onTap: () => app.moveItem(app.selected, app.selected - 1)),
          ActionButton('↓', enabled: queue.isNotEmpty && app.selected < queue.length - 1, onTap: () => app.moveItem(app.selected, app.selected + 1)),
          ActionButton('remove', keyName: 'del', enabled: queue.isNotEmpty, onTap: () => app.removeAt(app.selected)),
          ActionButton('clear', enabled: queue.isNotEmpty, onTap: app.clearQueue),
        ]),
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
    app.requestThumb(item.path);
    final palette = Palette.of(context);
    final c = palette.colors;
    final current = index == app.current;
    final selected = index == app.selected;
    final markColor = current ? palette.accent : c.dim;

    final row = Container(
      height: AppController.queueRowHeight,
      padding: const EdgeInsets.symmetric(horizontal: Ui.pad),
      decoration: BoxDecoration(
        color: selected ? palette.tint : (_hovered ? c.hover : null),
        border: Border(top: BorderSide(color: _dropping ? palette.accent : const Color(0x00000000))),
      ),
      foregroundDecoration: selected ? BoxDecoration(border: Border(left: BorderSide(color: palette.accent, width: 2))) : null,
      child: Row(children: [
        Txt('${current ? '>' : ' '} ${'${index + 1}'.padLeft(2, '0')}', color: markColor, ellipsis: false),
        SizedBox(width: Ui.ch),
        ListenableBuilder(
          listenable: app.thumbNotifier,
          builder: (context, _) {
            final thumb = app.thumbs[item.path];
            return SizedBox(
              width: 36,
              height: 36,
              child: thumb != null
                  ? RawImage(image: thumb, width: 36, height: 36, fit: BoxFit.fill, filterQuality: FilterQuality.none)
                  : Center(child: Txt('%#\n#%', color: c.rule, ellipsis: false, align: TextAlign.center)),
            );
          },
        ),
        SizedBox(width: Ui.ch),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Txt(item.title, color: current ? palette.accent : c.fg),
            Txt(item.artist.isEmpty ? ' ' : item.artist, color: c.dim),
          ]),
        ),
        SizedBox(width: Ui.ch),
        Txt(item.duration > 0 ? clockTime(item.duration) : '', color: c.dim, ellipsis: false),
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
          child: Txt(item.title, color: c.bright),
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
        app.moveItem(from, from < index ? index - 1 : index);
      },
      builder: (context, _, _) => interactive,
    );

    // A touch drag scrolls the list, so on touch screens a long press picks a row up to move it,
    // and a swipe to the left takes it out of the queue.
    if (!Ui.touch) {
      return Draggable<QueueItem>(data: item, feedback: feedback, childWhenDragging: Opacity(opacity: 0.4, child: target), child: target);
    }
    return Dismissible(
      key: ObjectKey(item),
      direction: DismissDirection.endToStart,
      background: Container(
        color: palette.tint,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: Ui.pad),
        child: Txt('remove', color: palette.colors.bright, ellipsis: false),
      ),
      onDismissed: (_) {
        final at = app.queue.indexOf(item);
        if (at >= 0) app.removeAt(at);
      },
      child: LongPressDraggable<QueueItem>(data: item, feedback: feedback, childWhenDragging: Opacity(opacity: 0.4, child: target), child: target),
    );
  }
}
