import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart' show FileType;
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/controller.dart';
import '../../core/plugin_pack.dart';
import '../../core/theme_pack.dart' show newerVersion;
import '../../services/dialogs.dart' as dialogs;
import '../../services/marketplace.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

/// One row: an installed plugin, a marketplace listing, or both.
class PluginRow {
  PluginRow(this.pack, {this.listing});
  final PluginPack pack;
  final PluginListing? listing;
}

/// Installed marketplace plugins and community plugins from GitHub (`ascii-music-plugin`).
class PluginsPanel extends PanelModel {
  PluginsPanel(this.app);
  final AppController app;

  /// `'installed'` or `'browse'`.
  String tab = 'installed';
  int selected = 0;
  String status = '';
  String filter = '';
  bool filtering = false;
  bool loading = false;

  /// Shown the first time Browse is visited.
  bool notice = false;

  List<PluginListing> _listings = [];
  final Map<String, Uint8List?> _previews = {};
  final filterInput = TextEditingController();
  final filterFocus = FocusNode();

  @override
  void onOpen() {
    tab = PluginRegistry.all.isEmpty ? 'browse' : 'installed';
    selected = 0;
    filter = '';
    filterInput.clear();
    filtering = false;
    status = '';
    if (tab == 'browse') {
      if (!app.settings.marketNoticed) {
        notice = true;
      } else {
        unawaited(_browse());
      }
    }
  }

  @override
  void onClose() => _stopFilter();

  @override
  void dispose() {
    filterInput.dispose();
    filterFocus.dispose();
    super.dispose();
  }

  List<PluginRow> get rows {
    final needle = filter.toLowerCase();
    bool match(PluginPack pack) =>
        needle.isEmpty || '${pack.name} ${pack.author} ${pack.description} ${pack.id} ${pack.kind}'.toLowerCase().contains(needle);
    if (tab == 'installed') {
      return [for (final pack in PluginRegistry.all) if (match(pack)) PluginRow(pack, listing: _listingFor(pack.id))];
    }
    return [for (final listing in _listings) if (match(listing.pack)) PluginRow(listing.pack, listing: listing)];
  }

  PluginListing? _listingFor(String id) => _listings.where((listing) => listing.pack.id == id).firstOrNull;

  PluginRow? get current {
    final list = rows;
    return list.isEmpty ? null : list[selected.clamp(0, list.length - 1)];
  }

  bool isInstalled(String id) => PluginRegistry.has(id);
  bool isEnabled(String id) => PluginRegistry.isEnabled(id);

  bool hasUpdate(PluginRow row) {
    final installed = PluginRegistry.byId(row.pack.id);
    final listing = row.listing;
    return installed != null && listing != null && newerVersion(listing.pack.version, installed.version);
  }

  void _say(String text) {
    status = text;
    notifyListeners();
  }

  void switchTab([String? target]) {
    tab = target ?? (tab == 'installed' ? 'browse' : 'installed');
    selected = 0;
    if (tab == 'browse' && !app.settings.marketNoticed) {
      notice = true;
    } else if (tab == 'browse') {
      notice = false;
      unawaited(_browse());
    } else {
      notice = false;
    }
    notifyListeners();
  }

  void acceptNotice() {
    notice = false;
    app.settings.marketNoticed = true;
    app.applySettings();
    unawaited(_browse());
    notifyListeners();
  }

  void cancelNotice() {
    notice = false;
    tab = 'installed';
    notifyListeners();
  }

  Future<void> _browse({bool refresh = false}) async {
    if (loading) return;
    loading = true;
    _say(refresh ? 'Fetching the plugin list again…' : 'Fetching the plugin list…');
    final market = app.pluginMarketplace;
    _listings = await market.browse(refresh: refresh);
    loading = false;
    selected = 0;
    _say(market.problem.isNotEmpty
        ? market.problem
        : _listings.isEmpty
            ? 'No plugins found yet. See docs/plugins.md to publish one.'
            : '${_listings.length} plugin${_listings.length == 1 ? '' : 's'}.');
  }

  Future<void> installSelected({bool update = false}) async {
    final row = current;
    if (row == null) return;
    await _install(row, update: update);
  }

  Future<void> _install(PluginRow row, {bool update = false}) async {
    final listing = row.listing;
    if (listing == null) {
      _say('Imported from a local file; import the updated file to update it.');
      return;
    }
    if (isInstalled(row.pack.id) && !update) {
      if (hasUpdate(row)) {
        _say('Installed; press u to update to ${listing.pack.version}.');
      } else {
        openPlugin(row);
      }
      return;
    }
    _say('Installing ${row.pack.name}…');
    try {
      final preview = await PluginMarketplace.preview(listing);
      final pack = await app.pluginStore.install(listing.manifest, preview: preview, source: listing.source);
      _previews.remove('file:${pack.id}');
      app.refreshPlugins();
      _say(update ? 'Updated ${pack.name} to ${pack.version}.' : 'Installed ${pack.name}. Press Enter to open it.');
    } on PluginError catch (error) {
      _say('Refused: $error');
    } catch (_) {
      _say('Could not save the plugin.');
    }
  }

  Future<void> toggleSelected() async {
    final row = current;
    if (row == null || !isInstalled(row.pack.id)) return;
    final next = !isEnabled(row.pack.id);
    await app.pluginStore.setEnabled(row.pack.id, next);
    app.refreshPlugins();
    _say('${row.pack.name} ${next ? 'enabled' : 'disabled'}.');
  }

  Future<void> uninstallSelected() async {
    final row = current;
    if (row == null || !isInstalled(row.pack.id)) {
      _say('Not installed.');
      return;
    }
    await app.pluginStore.uninstall(row.pack.id);
    _previews.remove('file:${row.pack.id}');
    app.refreshPlugins();
    selected = selected.clamp(0, rows.isEmpty ? 0 : rows.length - 1);
    _say('Removed ${row.pack.name}.');
  }

  Future<void> importFile() async {
    final path = await dialogs.pickFilePath(title: 'Import a plugin ($pluginFileName)', type: FileType.custom, extensions: ['json']);
    if (path == null) return;
    try {
      final pack = await app.pluginStore.importFile(path);
      app.refreshPlugins();
      tab = 'installed';
      selected = rows.indexWhere((row) => row.pack.id == pack.id).clamp(0, 1 << 30);
      _say('Imported ${pack.name}.');
    } on PluginError catch (error) {
      _say('Refused: $error');
    } on FileSystemException {
      _say('Could not read that file.');
    }
  }

  void openPlugin([PluginRow? target]) {
    final row = target ?? current;
    if (row == null) return;
    if (!isInstalled(row.pack.id)) {
      unawaited(_install(row));
      return;
    }
    if (!isEnabled(row.pack.id)) {
      _say('${row.pack.name} is disabled. Enable it first.');
      return;
    }
    if (row.pack.kind == 'spotify') {
      app.show(app.spotifyPanel.open);
    }
  }

  void openGitHub() {
    final listing = current?.listing;
    if (listing != null) unawaited(launchUrl(listing.source.page, mode: LaunchMode.externalApplication));
  }

  void _startFilter() {
    filtering = true;
    filterInput.text = filter;
    WidgetsBinding.instance.addPostFrameCallback((_) => filterFocus.requestFocus());
    notifyListeners();
  }

  void _stopFilter() {
    if (!filtering) return;
    filtering = false;
    filterFocus.unfocus();
    app.rootFocus.requestFocus();
    notifyListeners();
  }

  void onFilter(String text) {
    filter = text.trim();
    selected = 0;
    notifyListeners();
  }

  void _move(int by) {
    final count = rows.length;
    if (count == 0) return;
    selected = (selected + by + count) % count;
    notifyListeners();
  }

  @override
  bool handleKey(Keypress key) {
    if (notice) {
      if (key.key == 'Enter') {
        acceptNotice();
      } else if (key.key == 'Escape') {
        cancelNotice();
      }
      return true;
    }
    if (filtering) {
      if (key.key == 'Enter' || key.key == 'Escape' || key.key == 'ArrowDown' || key.key == 'ArrowUp') {
        if (key.key == 'Escape') onFilter(filterInput.text = '');
        _stopFilter();
        return true;
      }
      if (!filterFocus.hasFocus) filterFocus.requestFocus();
      return false;
    }
    final row = current;
    switch (key.of) {
      case 'ArrowUp':
        _move(-1);
      case 'ArrowDown':
        _move(1);
      case 'Tab' || 'ArrowLeft' || 'ArrowRight':
        switchTab();
      case 'Enter':
        openPlugin(row);
      case ' ':
        unawaited(toggleSelected());
      case 'i':
        unawaited(installSelected());
      case 'u':
        if (row != null && hasUpdate(row)) {
          unawaited(installSelected(update: true));
        } else {
          _say('No update for this plugin.');
        }
      case 'Delete' || 'Backspace':
        unawaited(uninstallSelected());
      case 'o':
        unawaited(importFile());
      case 'r':
        if (tab == 'browse') unawaited(_browse(refresh: true));
      case 'g':
        openGitHub();
      case '/' || 'f':
        _startFilter();
      case 'Escape':
        close();
      default:
        return false;
    }
    return true;
  }

  void tap(int n) {
    final same = selected == n;
    selected = n;
    if (same) openPlugin();
    notifyListeners();
  }
}

class PluginsBox extends StatelessWidget {
  const PluginsBox(this.panel, {super.key});
  final PluginsPanel panel;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    if (panel.notice) {
      return BoxFrame(title: 'plugins', widthCh: 66, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, Ui.row, 2 * Ui.ch, Ui.row / 2),
          child: const Txt(
            'Browsing asks GitHub for repositories tagged "$pluginTopic" (api.github.com) and downloads '
            'plugin manifests from $indexRepo (raw.githubusercontent.com).\n\n'
            'Plugins in ascii-music are declarative manifests that unlock built-in capabilities (such as '
            'in-app Spotify login) and show their network hosts before you install them.',
            ellipsis: false,
          ),
        ),
        ActionBar([
          ActionButton('browse plugins', keyName: 'enter', primary: true, onTap: panel.acceptNotice),
          ActionButton('back', keyName: 'esc', onTap: panel.cancelNotice),
        ]),
      ]);
    }
    final rows = panel.rows;
    final row = panel.current;
    final installed = row != null && panel.isInstalled(row.pack.id);
    final enabled = row != null && panel.isEnabled(row.pack.id);
    return BoxFrame(title: 'plugins', widthCh: 78, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(2 * Ui.ch, Ui.row / 2, 2 * Ui.ch, 0),
        child: Row(children: [
          for (final name in ['installed', 'browse']) ...[
            Hover(
              onTap: name == panel.tab ? null : () => panel.switchTab(name),
              marker: false,
              padding: EdgeInsets.symmetric(horizontal: Ui.ch),
              child: Txt(name, color: name == panel.tab ? palette.accent : c.dim),
            ),
            SizedBox(width: Ui.ch),
          ],
          const Spacer(),
          if (panel.filter.isNotEmpty && !panel.filtering) Txt('filter: ${panel.filter}', color: c.dim),
        ]),
      ),
      if (panel.filtering)
        SearchRow(
          prompt: 'filter',
          focusNode: panel.filterFocus,
          field: MonoField(
            controller: panel.filterInput,
            focusNode: panel.filterFocus,
            maxLength: 40,
            onChanged: panel.onFilter,
            onSubmitted: (_) => panel._stopFilter(),
            placeholder: 'name, author or capability',
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          height: 8 * Ui.row,
          child: rows.isEmpty
              ? Center(
                  child: Txt(
                    panel.loading
                        ? 'Fetching…'
                        : (panel.tab == 'browse' ? 'Nothing to show.' : 'No plugins installed. Open Browse to install one.'),
                    color: c.dim,
                  ),
                )
              : ListView.builder(
                  itemCount: rows.length,
                  itemExtent: Ui.row,
                  itemBuilder: (context, n) {
                    final item = rows[n];
                    final isInst = panel.isInstalled(item.pack.id);
                    final isOn = panel.isEnabled(item.pack.id);
                    final tags = [
                      if (isInst) (isOn ? 'enabled' : 'disabled'),
                      if (panel.hasUpdate(item)) 'update ${item.listing!.pack.version}',
                      if (item.listing?.featured ?? false) 'featured',
                    ].join(', ');
                    return Hover(
                      selected: n == panel.selected,
                      onTap: () => panel.tap(n),
                      padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                      child: Row(children: [
                        Txt(isInst ? (isOn ? '*' : '-') : ' ', color: isOn ? palette.accent : c.dim, ellipsis: false),
                        SizedBox(width: Ui.ch),
                        Expanded(child: Txt(item.pack.name, color: n == panel.selected ? c.bright : c.fg)),
                        Txt(tags, color: c.dim),
                      ]),
                    );
                  },
                ),
        ),
      ),
      if (row != null)
        Container(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, 6, 2 * Ui.ch, 9),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.rule))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Txt([row.pack.name, if (row.pack.author.isNotEmpty) 'by ${row.pack.author}', 'v${row.pack.version}'].join('  '), color: c.bright),
            if (row.pack.description.isNotEmpty) Txt(row.pack.description, color: c.fg, ellipsis: false),
            Txt('capabilities: ${row.pack.capabilities.join(', ')}', color: c.dim, ellipsis: false),
            if (row.pack.permissions.isNotEmpty) Txt('hosts: ${row.pack.permissions.join(', ')}', color: c.dim, ellipsis: false),
            if (row.listing != null) Txt(row.listing!.source.page.toString().replaceFirst('https://', ''), color: c.dim),
          ]),
        ),
      StatusLine(panel.status, ruled: true),
      ActionBar([
        if (installed && enabled) ActionButton('open', keyName: 'enter', primary: true, onTap: panel.openPlugin),
        if (!installed && row?.listing != null) ActionButton('install', keyName: 'i', primary: true, onTap: () => unawaited(panel.installSelected())),
        if (installed) ActionButton(enabled ? 'disable' : 'enable', keyName: 'space', onTap: () => unawaited(panel.toggleSelected())),
        if (row != null && panel.hasUpdate(row)) ActionButton('update', keyName: 'u', onTap: () => unawaited(panel.installSelected(update: true))),
        if (installed) ActionButton('remove', keyName: 'del', onTap: () => unawaited(panel.uninstallSelected())),
        ActionButton('import file', keyName: 'o', onTap: () => unawaited(panel.importFile())),
        if (panel.tab == 'browse') ActionButton('refresh', keyName: 'r', onTap: () => unawaited(panel._browse(refresh: true))),
        ActionButton('filter', keyName: '/', onTap: panel._startFilter),
        if (row?.listing != null) ActionButton('github', keyName: 'g', onTap: panel.openGitHub),
        ActionButton('close', keyName: 'esc', onTap: panel.close),
      ]),
    ]);
  }
}
