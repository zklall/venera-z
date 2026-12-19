import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/background_tasks.dart';
import 'package:venera/foundation/background_tasks.dart';
import 'package:venera/foundation/source_update_service.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_source/availability.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/comic_source/source_library.dart';
import 'package:venera/foundation/comic_source/mihon_source.dart';
import 'package:venera/foundation/comic_source/mihon_catalog.dart';
import 'package:venera/foundation/comic_source/source_catalog.dart';
import 'package:venera/pages/extension_catalog_page.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/network/cookie_jar.dart';
import 'package:venera/pages/webview.dart';
import 'package:venera/pages/source_binding_page.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/atomic_file.dart';
import 'package:venera/utils/translations.dart';

part 'source_check.dart';

typedef _CatalogSource = ({String version, String? url, String? fileName});

class ComicSourcePage extends StatelessWidget {
  const ComicSourcePage({super.key});

  static Future<bool> update(
    ComicSource source, [
    bool showLoading = true,
    String? candidateUrl,
    bool Function()? canApply,
  ]) async {
    if (!showLoading) {
      return _updateSource(
        source,
        candidateUrl: candidateUrl,
        canApply: canApply,
      );
    }
    final key = 'source-update:${source.key}';
    final future = BackgroundTasks.instance.run<bool>(
      key,
      '${"Update".tl}: ${source.name}',
      (task) async {
        if (task.cancelRequested) return false;
        task.update(total: 1, message: source.name);
        try {
          final updated = await _updateSource(
            source,
            candidateUrl: candidateUrl,
            task: task,
            canApply: canApply,
          );
          if (!updated && !task.cancelRequested) {
            task.addError("Update was not applied".tl);
          }
          task.update(
            completed: updated ? 1 : 0,
            message: updated ? "Updated".tl : "Update was not applied".tl,
          );
          return updated;
        } finally {
          task.onCancel = null;
          App.forceRebuild();
        }
      },
      cancellable: true,
    );
    unawaited(
      showBackgroundTask(
        App.rootContext,
        BackgroundTasks.instance.latest(key)!,
      ),
    );
    try {
      return await future;
    } catch (_) {
      // The task retains the failure even when its dialog has been minimized.
      return false;
    }
  }

  static Future<bool> _updateSource(
    ComicSource source, {
    String? candidateUrl,
    BackgroundTask? task,
    bool Function()? canApply,
  }) async {
    if (task?.cancelRequested == true) return false;
    final manager = ComicSourceManager();
    if (!manager.tryStartUpdate(source.key)) {
      Log.info("ComicSource", "Update already running: ${source.key}");
      return false;
    }
    // Only attach cancellation after acquiring this source's update lock.
    // A second job must not cancel a source owned by another update.
    if (task != null) {
      task.onCancel = () => manager.cancelUpdate(source.key);
    }
    final downloadUrl =
        candidateUrl ?? manager.updateUrlFor(source.key) ?? source.url;
    final initialProvenance = manager.provenanceFor(source.key);
    if (!isHttpSourceUrl(downloadUrl)) {
      if (task != null) task.onCancel = null;
      manager.finishUpdate(source.key);
      throw Exception("Invalid url config");
    }
    ComicSourceParser? parser;
    try {
      manager.setUpdateState(source.key, ComicSourceUpdateState.downloading);
      Log.info(
        "ComicSource",
        "Update start: ${source.key} v${source.version} ${MyLogInterceptor.safeUrl(source.url)}",
      );
      if (source is MihonSource) {
        final updated = await source.updateFromUrl(
          downloadUrl,
          canApply: () =>
              task?.cancelRequested != true &&
              !manager.isUpdateCancelled(source.key) &&
              canApply?.call() != false,
        );
        if (!updated) return false;
        for (final native in ComicSource.all().whereType<MihonSource>().where(
          (s) => s.packageName == source.packageName,
        )) {
          manager.removeAvailableUpdate(native.key);
        }
        manager.setUpdateState(source.key, ComicSourceUpdateState.success);
        return true;
      }
      // jsDelivr aggressively caches @main files. A cache-busting query is
      // required here because the source URL itself intentionally stays
      // stable for future updates.
      final selectedUri = Uri.parse(downloadUrl);
      var sourceUrl = selectedUri
          .replace(
            queryParameters: {
              ...selectedUri.queryParameters,
              "venera_update": DateTime.now().millisecondsSinceEpoch.toString(),
            },
          )
          .toString();
      // jsDelivr may serve a stale @main snapshot even with query params.
      // GitHub Raw reflects the current branch immediately.
      if (sourceUrl.startsWith("https://cdn.jsdelivr.net/gh/")) {
        sourceUrl = sourceUrl
            .replaceFirst(
              "https://cdn.jsdelivr.net/gh/",
              "https://raw.githubusercontent.com/",
            )
            .replaceFirst("@", "/");
      }
      Log.info(
        "ComicSource",
        "Fetching source content: ${MyLogInterceptor.safeUrl(sourceUrl)}",
      );
      var res = await AppDio().get<String>(
        sourceUrl,
        options: Options(
          responseType: ResponseType.plain,
          headers: {"cache-time": "no"},
        ),
      );
      Log.info(
        "ComicSource",
        "Downloaded ${source.key}: status=${res.statusCode}, bytes=${res.data?.length ?? 0}",
      );
      if (res.statusCode == null ||
          res.statusCode! < 200 ||
          res.statusCode! >= 300 ||
          res.data == null ||
          res.data!.trim().isEmpty) {
        throw Exception('Source download failed with status ${res.statusCode}');
      }
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      final target = io.File(source.filePath);
      final temp = io.File('${target.path}.update.tmp');
      final backup = io.File('${target.path}.update.bak');
      Log.info("ComicSource", "Parsing ${source.key}");
      manager.setUpdateState(source.key, ComicSourceUpdateState.parsing);
      final currentParser = ComicSourceParser();
      parser = currentParser;
      final candidate = await currentParser.parse(
        res.data!,
        source.filePath,
        allowExistingKey: true,
        registerSource: false,
      );
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      if (candidate.key != source.key) {
        throw ComicSourceParseException(
          'Source key changed from ${source.key} to ${candidate.key}',
        );
      }
      Log.info("ComicSource", "Writing ${source.key}: ${source.filePath}");
      manager.setUpdateState(source.key, ComicSourceUpdateState.writing);
      await temp.writeAsString(res.data!, flush: true);
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      final currentProvenance = manager.provenanceFor(source.key);
      if (canApply?.call() == false ||
          !identical(ComicSource.find(source.key), source) ||
          currentProvenance?.originId != initialProvenance?.originId ||
          currentProvenance?.sourceFileName !=
              initialProvenance?.sourceFileName) {
        throw StateError('Source or library binding changed while updating');
      }
      await atomicReplaceWithBackup(
        target: target,
        temporary: temp,
        backup: backup,
      );
      currentParser.registerParsedSource();
      SourceCheckManager.clearBoth(source.key);
      manager.replace(candidate);
      SourceCheckManager.checkBoth(candidate);
      manager.setUpdateUrl(source.key, downloadUrl);
      manager.removeAvailableUpdate(source.key);
      manager.setUpdateState(source.key, ComicSourceUpdateState.success);
      Log.info("ComicSource", "Update success: ${source.key}");
      return true;
    } catch (e) {
      Log.error("ComicSource", "Update failed: ${source.key}\n$e");
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      manager.setUpdateState(source.key, ComicSourceUpdateState.failed);
      rethrow;
    } finally {
      if (task != null) task.onCancel = null;
      parser?.discardParsedSource();
      if (source is! MihonSource) {
        await io.File('${source.filePath}.update.tmp').deleteIgnoreError();
      }
      manager.finishUpdate(source.key);
    }
  }

  static Future<int> checkComicSourceUpdate({
    Future<List<dynamic>> Function(ComicSourceLibrary library)? loadCatalog,
  }) => BackgroundTasks.instance.run<int>(
    'source-check',
    "Check source libraries".tl,
    (task) async {
      final count = await _checkComicSourceUpdate(
        task,
        loadCatalog: loadCatalog,
      );
      task.update(
        message: count < 0
            ? "Network error".tl
            : '@n source updates available'.tlParams({'n': count}),
      );
      if (count > 0) {
        final updates = ComicSourceManager().availableUpdates;
        task.resultLabel = "Updates".tl;
        task.onOpenResult = () => showSourceUpdateDialog(updates);
      }
      return count;
    },
  );

  static Future<int> _checkComicSourceUpdate(
    BackgroundTask task, {
    Future<List<dynamic>> Function(ComicSourceLibrary library)? loadCatalog,
  }) async {
    ComicSourceManager().clearUpdateCandidates();
    ComicSourceLibraryManager.migrateLegacy();
    final libraries = ComicSourceLibraryManager.enabled();
    if (libraries.isEmpty) return 0;

    final catalogs = <String, Map<String, List<_CatalogSource>>>{};
    final offeredBy = <String, List<String>>{};
    final succeeded = <String>{};
    bool isCurrentLibrary(ComicSourceLibrary library) {
      final current = ComicSourceLibraryManager.find(library.id);
      return current?.enabled == true && current?.url == library.url;
    }

    task.update(total: libraries.length);
    var checked = 0;
    for (final library in libraries) {
      task.update(message: library.name);
      try {
        Log.info(
          "ComicSource",
          "Checking source library ${library.name}: "
              "${MyLogInterceptor.safeUrl(library.url)}",
        );
        final List<dynamic> raw;
        if (loadCatalog != null) {
          raw = await loadCatalog(library);
        } else {
          raw = await fetchCompatibleSourceCatalog(library.url);
        }
        if (!isCurrentLibrary(library)) {
          throw StateError('Source library settings changed while checking');
        }
        final catalog = <String, List<_CatalogSource>>{};
        for (final entry in raw.whereType<Map>()) {
          if (entry['_format'] == 'mihon') {
            for (final native
                in ComicSource.all().whereType<MihonSource>().where(
                  (s) => s.packageName == entry['key'],
                )) {
              final downloadUrl = entry['url']?.toString();
              (catalog[native.key] ??= <_CatalogSource>[]).add((
                version: entry['version']?.toString() ?? '',
                url: downloadUrl,
                fileName: downloadUrl == null
                    ? null
                    : Uri.parse(downloadUrl).pathSegments.last,
              ));
              (offeredBy[native.key] ??= <String>[]).add(library.id);
            }
            continue;
          }
          final rawKey = entry['key']?.toString();
          final key = rawKey == null
              ? null
              : resolveCatalogSourceKey(
                  rawKey,
                  ComicSource.all().map((source) => source.key),
                );
          final version = entry['version']?.toString();
          if (key == null || version == null) continue;
          final downloadUrl = resolveSourceDownloadUrl(
            url: entry['url']?.toString(),
            fileName: entry['fileName']?.toString(),
            listUrl: library.url,
          );
          final resolvedFileName = downloadUrl == null
              ? entry['fileName']?.toString()
              : Uri.tryParse(downloadUrl)?.pathSegments.lastOrNull;
          (catalog[key] ??= <_CatalogSource>[]).add((
            version: version,
            url: downloadUrl,
            fileName: resolvedFileName,
          ));
          final providers = offeredBy[key] ??= <String>[];
          if (!providers.contains(library.id)) providers.add(library.id);
        }
        catalogs[library.id] = catalog;
        succeeded.add(library.id);
        ComicSourceLibraryManager.markChecked(library.id);
      } catch (e, s) {
        Log.error("ComicSource", "${library.name}: $e", s);
        task.addError('${library.name}: $e');
      } finally {
        task.update(completed: ++checked);
      }
    }
    for (final library in libraries) {
      if (succeeded.contains(library.id) && !isCurrentLibrary(library)) {
        succeeded.remove(library.id);
        task.addError(
          '${library.name}: Source library settings changed while checking',
        );
      }
    }
    for (final providers in offeredBy.values) {
      providers.removeWhere((id) => !succeeded.contains(id));
    }
    if (succeeded.isEmpty) return -1;

    final manager = ComicSourceManager();
    final updates = <String, String>{};
    final provenanceUpdates = <String, SourceProvenance>{};
    for (final source in ComicSource.all()) {
      final provenance =
          manager.provenanceFor(source.key) ?? SourceProvenance();
      final origin = provenance.originId == null
          ? null
          : ComicSourceLibraryManager.find(provenance.originId!);
      String? updateLibraryId;
      if (origin != null &&
          succeeded.contains(origin.id) &&
          catalogs[origin.id]?.containsKey(source.key) == true) {
        updateLibraryId = origin.id;
      } else if (origin != null) {
        // Keep the source bound to its maintainer during a transient outage.
        updateLibraryId = null;
      } else {
        updateLibraryId = offeredBy[source.key]?.firstOrNull;
      }

      final offered = offeredBy[source.key];
      if (offered != null || succeeded.isNotEmpty) {
        final ids = <String>[];
        for (final id in provenance.libraryIds) {
          final library = ComicSourceLibraryManager.find(id);
          if (library != null && library.enabled && !ids.contains(id)) {
            ids.add(id);
          }
        }
        for (final id in offered ?? const <String>[]) {
          if (!ids.contains(id)) ids.add(id);
        }
        provenance.libraryIds = ids;
        provenance.updateLibraryId = updateLibraryId;
        provenanceUpdates[source.key] = provenance;
      }

      final candidates = updateLibraryId == null
          ? null
          : catalogs[updateLibraryId]?[source.key];
      final localFileName = io.File(source.filePath).uri.pathSegments.last;
      final preferredFileName = provenance.sourceFileName ?? localFileName;
      _CatalogSource? selected;
      if (candidates != null) {
        selected = candidates.firstWhereOrNull(
          (entry) => entry.fileName == preferredFileName,
        );
        if (selected == null &&
            (source is MihonSource || provenance.sourceFileName == null) &&
            candidates.isNotEmpty) {
          selected = candidates.first;
          for (final candidate in candidates.skip(1)) {
            try {
              if (compareSemVer(candidate.version, selected!.version)) {
                selected = candidate;
              }
            } catch (_) {
              // Keep the first valid catalog entry when versions are invalid.
            }
          }
        }
      }
      if (selected != null) {
        if (source is MihonSource && selected.fileName != null) {
          // Extension APK filenames include the version; package identity is stable.
          provenance.sourceFileName = selected.fileName;
          provenanceUpdates[source.key] = provenance;
        }
        if (selected.fileName == preferredFileName &&
            provenance.sourceFileName == null) {
          provenance.sourceFileName = preferredFileName;
          provenanceUpdates[source.key] = provenance;
        }
        if (selected.url != null) {
          manager.setUpdateUrl(source.key, selected.url!);
        }
        try {
          if (compareSemVer(selected.version, source.version)) {
            updates[source.key] = selected.version;
          }
        } catch (e) {
          Log.warning("ComicSource", "Invalid version for ${source.key}: $e");
          if (manager.isVisible(source.key)) task.addError('${source.name}: $e');
        }
      }
    }
    ComicSourceLibraryManager.setProvenanceBatch(provenanceUpdates);
    manager.setAvailableUpdates(updates);
    Log.info("ComicSource", "Source check complete: ${updates.length} updates");
    return updates.keys.where(manager.isVisible).length;
  }

  /// Startup checks share the same jobs as the manual controls.
  static Future<void> runStartupUpdates() async {
    try {
      await checkComicSourceUpdate();
      if (appdata.settings['autoUpdateComicSources'] == true &&
          automaticUpdateKeys().isNotEmpty) {
        await updateAll(automatic: true);
      }
    } catch (error, stack) {
      Log.error(
        'ComicSource',
        'Background source update failed: $error',
        stack,
      );
    }
  }

  static List<String> automaticUpdateKeys() {
    final manager = ComicSourceManager();
    return manager.availableUpdates.keys.where((key) {
      if (!manager.isVisible(key)) return false;
      final provenance = manager.provenanceFor(key);
      final origin = provenance?.originId;
      return origin != null &&
          provenance!.updateLibraryId == origin &&
          ComicSourceLibraryManager.find(origin)?.enabled == true;
    }).toList();
  }

  static Future<SourceUpdateResult> updateAll({bool automatic = false}) {
    final manager = ComicSourceManager();
    final packages = <String>{};
    final keys =
        (automatic
                ? automaticUpdateKeys()
                : manager.availableUpdates.keys.toList())
            .where((key) {
              if (!manager.isVisible(key)) return false;
              final source = ComicSource.find(key);
              return source is! MihonSource || packages.add(source.packageName);
            })
            .toList();
    final urls = {for (final key in keys) key: manager.updateUrlFor(key)};
    return runSourceUpdates(
      keys: keys,
      name: (key) => ComicSource.find(key)?.name ?? key,
      // The installer attaches cancellation once it owns the source lock.
      cancel: (_) {},
      update: (key) async {
        // Re-evaluate bindings because catalogs/settings may change while a
        // previous script is downloading. Auto-update never adopts a library.
        if (automatic &&
            (appdata.settings['autoUpdateComicSources'] != true ||
                !automaticUpdateKeys().contains(key))) {
          return false;
        }
        if (!manager.availableUpdates.containsKey(key) ||
            manager.updateUrlFor(key) != urls[key]) {
          throw StateError('Source update candidates changed; check again');
        }
        final source = ComicSource.find(key);
        if (source == null) throw StateError('Source is no longer available');
        return _updateSource(
          source,
          task: BackgroundTasks.instance.latest('source-update-all'),
          canApply: () {
            return manager.updateUrlFor(key) == urls[key] &&
                (!automatic ||
                    (appdata.settings['autoUpdateComicSources'] == true &&
                        automaticUpdateKeys().contains(key)));
          },
        );
      },
      onFinished: (result) async {
        final history = appdata.implicitData['comicSourceUpdateHistory'] is List
            ? List<dynamic>.from(
                appdata.implicitData['comicSourceUpdateHistory'],
              )
            : <dynamic>[];
        history.insert(0, {
          'time': DateTime.now().millisecondsSinceEpoch,
          'total': result.total,
          'success': result.succeeded,
          'failed': result.errors.length,
          'canceled': result.cancelled,
          'errors': result.errors,
        });
        if (history.length > 20) history.removeRange(20, history.length);
        appdata.implicitData['comicSourceUpdateHistory'] = history;
        appdata.writeImplicitData();
        App.forceRebuild();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: const _Body());
  }
}

class _Body extends StatefulWidget {
  const _Body();

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  var url = "";

  void updateUI() {
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    ComicSourceManager().addListener(updateUI);
    appdata.settings.addListener(updateUI);
  }

  @override
  void dispose() {
    super.dispose();
    ComicSourceManager().removeListener(updateUI);
    appdata.settings.removeListener(updateUI);
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(
          title: Text('Comic Source'.tl),
          style: AppbarStyle.shadow,
          actions: [
            PopupMenuButton<String>(
              tooltip: 'More'.tl,
              onSelected: (value) {
                switch (value) {
                  case 'reorder':
                    _showReorderDialog(context);
                  case 'sort':
                    ComicSourceManager().sortByName();
                  case 'bind':
                    context.to(() => const SourceBindingPage());
                  case 'auto':
                    appdata.settings['autoUpdateComicSources'] =
                        appdata.settings['autoUpdateComicSources'] != true;
                    unawaited(appdata.saveData());
                    setState(() {});
                  case 'help':
                    help();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'reorder', child: Text('Reorder'.tl)),
                PopupMenuItem(value: 'sort', child: Text('Sort by name'.tl)),
                CheckedPopupMenuItem(
                  value: 'auto',
                  checked: appdata.settings['autoUpdateComicSources'] == true,
                  child: Text('Automatically update comic sources'.tl),
                ),
                PopupMenuItem(value: 'bind', child: Text('Manual binding'.tl)),
                PopupMenuItem(value: 'help', child: Text('Help'.tl)),
              ],
            ),
          ],
        ),
        buildCard(context),
        for (var source in ComicSource.visible())
          _SliverComicSource(
            key: ValueKey(source.key),
            source: source,
            edit: edit,
            update: update,
            delete: delete,
          ),
        SliverPadding(padding: EdgeInsets.only(bottom: context.padding.bottom)),
      ],
    );
  }

  void _showReorderDialog(BuildContext context) {
    final allKeys = ComicSourceManager()
        .all()
        .map((source) => source.key)
        .toList();
    var keys = ComicSource.visible().map((source) => source.key).toList();
    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Reorder comic sources'.tl),
          content: SizedBox(
            width: 420,
            height: 420,
            child: ReorderableListView.builder(
              itemCount: keys.length,
              onReorder: (oldIndex, newIndex) {
                if (newIndex > oldIndex) newIndex--;
                setState(() {
                  final key = keys.removeAt(oldIndex);
                  keys.insert(newIndex, key);
                });
              },
              itemBuilder: (context, index) {
                final source = ComicSource.find(keys[index]);
                return ListTile(
                  key: ValueKey(keys[index]),
                  leading: const Icon(Icons.drag_handle),
                  title: Text(source?.name ?? keys[index]),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              onPressed: () async {
                final visibleKeys = keys.iterator;
                final ordered = <String>[];
                for (final key in allKeys) {
                  if (!ComicSourceManager().isVisible(key)) {
                    ordered.add(key);
                  } else if (visibleKeys.moveNext()) {
                    ordered.add(visibleKeys.current);
                  }
                }
                await ComicSourceManager().setOrder(ordered);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: Text('Confirm'.tl),
            ),
          ],
        ),
      ),
    );
  }

  void delete(ComicSource source) {
    if (source is MihonSource) {
      showConfirmDialog(
        context: context,
        title: 'Uninstall extension'.tl,
        content:
            '${source.packageName}\n${'All sources in this extension will be removed.'.tl}',
        onConfirm: () async {
          try {
            await MihonSource.uninstallPackage(source.packageName);
            final removed = ComicSource.all()
                .whereType<MihonSource>()
                .where((s) => s.packageName == source.packageName)
                .toList();
            for (final item in removed) {
              ComicSourceManager().remove(item.key);
              SourceCheckManager.clearBoth(item.key);
            }
            appdata.settings['searchSources'] =
                (appdata.settings['searchSources'] as List)
                    .where((key) => !removed.any((s) => s.key == key))
                    .toList();
            _validatePages();
            App.forceRebuild();
          } catch (error) {
            if (context.mounted) context.showError(error: error);
          }
        },
      );
      return;
    }
    showConfirmDialog(
      context: App.rootContext,
      title: "Delete".tl,
      content: "Delete comic source '@n' ?".tlParams({"n": source.name}),
      btnColor: context.colorScheme.error,
      onConfirm: () {
        var file = File(source.filePath);
        file.delete();
        ComicSourceManager().remove(source.key);
        SourceCheckManager.clearBoth(source.key);
        _validatePages();
        App.forceRebuild();
      },
    );
  }

  void edit(ComicSource source) async {
    if (source is MihonSource) {
      try {
        await MihonSource.channel.invokeMethod('settings', {
          'id': source.nativeId,
        });
      } catch (error) {
        if (context.mounted) context.showError(error: error);
      }
      return;
    }
    if (App.isDesktop) {
      try {
        await Process.run("code", [source.filePath], runInShell: true);
        await showDialog(
          context: App.rootContext,
          builder: (context) => AlertDialog(
            title: const Text("Reload Configs"),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("cancel"),
              ),
              TextButton(
                onPressed: () async {
                  SourceCheckManager.clearBoth(source.key);
                  await ComicSourceManager().reload();
                  App.forceRebuild();
                },
                child: const Text("continue"),
              ),
            ],
          ),
        );
        return;
      } catch (e) {
        //
      }
    }
    context.to(
      () => _EditFilePage(source.filePath, () async {
        SourceCheckManager.clearBoth(source.key);
        await ComicSourceManager().reload();
        if (mounted) setState(() {});
      }),
    );
  }

  void update(ComicSource source, [bool showLoading = true]) async {
    if (source is MihonSource &&
        ComicSourceManager().updateUrlFor(source.key) == null) {
      try {
        await ComicSourcePage.checkComicSourceUpdate();
        if (!mounted) return;
        if (ComicSourceManager().updateUrlFor(source.key) == null) {
          context.showMessage(message: 'No update repository is linked'.tl);
          return;
        }
      } catch (error) {
        if (mounted) context.showError(error: error);
        return;
      }
    }
    await ComicSourcePage.update(source, showLoading);
  }

  Future<void> _addLink() async {
    var value = '';
    final link = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Add from link'.tl),
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Source or repository link'.tl,
            border: const OutlineInputBorder(),
          ),
          onChanged: (text) => value = text.trim(),
          onSubmitted: (text) => Navigator.pop(dialog, text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, value),
            child: Text('Add'.tl),
          ),
        ],
      ),
    );
    if (link != null && link.isNotEmpty) await handleAddSource(link);
  }

  Widget buildCard(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Add sources'.tl, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _addLink,
                icon: const Icon(Icons.add_link),
                label: Text('Add from link'.tl),
              ),
              OutlinedButton.icon(
                onPressed: _selectFile,
                icon: const Icon(Icons.file_open_outlined),
                label: Text('Import file'.tl),
              ),
            ],
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.library_books_outlined),
            title: Text('Source libraries'.tl),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.to(() => const SourceLibrariesPage()),
          ),
          const Divider(),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Installed sources'.tl,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (ComicSource.visible().isNotEmpty) const _CheckAllSourcesButton(),
              const _CheckUpdatesButton(),
            ],
          ),
          if (ComicSourceManager().availableUpdates.keys.any(ComicSourceManager().isVisible))
            TextButton.icon(
              onPressed: showSourceUpdateDialog,
              icon: const Icon(Icons.system_update_alt),
              label: Text('Update all'.tl),
            ),
        ],
      ),
    ),
  );

  void _selectFile() async {
    final file = await selectFile(
      ext: App.isAndroid ? ["js", "apk", "json"] : ["js"],
    );
    if (file == null) return;
    try {
      if (file.path.toLowerCase().endsWith('.apk')) {
        final directory = await Directory.systemTemp.createTemp(
          'source-import-',
        );
        try {
          final path = '${directory.path}/extension.apk';
          await file.saveTo(path);
          if (mounted) {
            await context.to(() => ExtensionCatalogPage(initialApkPath: path));
          }
        } finally {
          await directory.delete(recursive: true);
        }
        return;
      }
      if (file.path.toLowerCase().endsWith('.json')) {
        final data = jsonDecode(utf8.decode(await file.readAsBytes()));
        final address = data is Map
            ? data['index_v2'] ?? data['index_v1']
            : null;
        if (address is String) {
          await handleAddSource(address);
          return;
        }
        throw const FormatException('Source list without repository link');
      }
      var fileName = file.name;
      var bytes = await file.readAsBytes();
      var content = utf8.decode(bytes);
      await addSource(content, fileName);
    } catch (e, s) {
      App.rootContext.showError(error: e.toString());
      Log.error("Add comic source", "$e\n$s");
    }
  }

  void help() {
    launchUrlString(
      "https://github.com/venera-app/venera/blob/master/doc/comic_source.md",
    );
  }

  Future<void> handleAddSource(String url, {String? originLibraryId}) async {
    if (url.isEmpty) {
      return;
    }
    final uri = Uri.tryParse(url.trim());
    final last = uri?.pathSegments.lastOrNull ?? '';
    if (App.isAndroid &&
        (last.endsWith('.json') || last.endsWith('.pb') || last == 'repo')) {
      final library = ComicSourceLibraryManager.add('', url.trim());
      context.to(() => _LibraryCatalogPage(library: library));
      return;
    }
    var splits = url.split("/");
    splits.removeWhere((element) => element == "");
    var fileName = splits.last;
    bool cancel = false;
    var controller = showLoadingDialog(
      App.rootContext,
      onCancel: () => cancel = true,
      barrierDismissible: false,
      allowBackground: true,
      message: "Add comic source".tl,
    );
    try {
      var res = await AppDio().get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: {"cache-time": "no"},
        ),
      );
      if (cancel) return;
      await addSource(res.data!, fileName, originLibraryId: originLibraryId);
    } catch (e, s) {
      if (cancel) return;
      controller.fail(e);
      App.rootContext.showError(error: e.toString());
      Log.error("Add comic source", "$e\n$s");
    } finally {
      controller.close();
    }
  }

  Future<void> addSource(
    String js,
    String fileName, {
    String? originLibraryId,
  }) async {
    var comicSource = await ComicSourceParser().createAndParse(js, fileName);
    ComicSourceManager().add(
      comicSource,
      originLibraryId: originLibraryId,
      sourceFileName: fileName,
    );
    _addAllPagesWithComicSource(comicSource);
    SourceCheckManager.checkBoth(comicSource);
    await appdata.saveData();
    App.forceRebuild();
  }
}

Future<void> _installSourceFromLibrary(String url, String libraryId) async {
  final controller = showLoadingDialog(
    App.rootContext,
    barrierDismissible: false,
    allowBackground: true,
    message: "Add comic source".tl,
  );
  try {
    final response = await AppDio().get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {"cache-time": "no"},
      ),
    );
    if (response.statusCode == null ||
        response.statusCode! < 200 ||
        response.statusCode! >= 300 ||
        response.data == null) {
      throw Exception(
        'Source download failed with status ${response.statusCode}',
      );
    }
    final fileName = Uri.parse(url).pathSegments.last;
    final source = await ComicSourceParser().createAndParse(
      response.data!,
      fileName,
    );
    ComicSourceManager().add(
      source,
      originLibraryId: libraryId,
      sourceFileName: fileName,
    );
    _addAllPagesWithComicSource(source);
    SourceCheckManager.checkBoth(source);
    await appdata.saveData();
    App.forceRebuild();
  } catch (e, s) {
    controller.fail(e);
    Log.error("Install comic source", "$e\n$s");
    App.rootContext.showError(error: e.toString());
  } finally {
    controller.close();
  }
}

Future<void> _switchSourceLibrary({
  required ComicSource source,
  required ComicSourceLibrary library,
  required String url,
}) async {
  final confirmed = await showDialog<bool>(
    context: App.rootContext,
    builder: (context) => AlertDialog(
      title: Text("Switch source library".tl),
      content: Text(
        "Switch '@source' to the version provided by '@library'?".tlParams({
          "source": source.name,
          "library": library.name,
        }),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text("Cancel".tl),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text("Confirm".tl),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  final manager = ComicSourceManager();
  if (!await ComicSourcePage.update(source, true, url, () {
    final current = ComicSourceLibraryManager.find(library.id);
    return current != null && current.url == library.url;
  })) {
    return;
  }

  final provenance = manager.provenanceFor(source.key) ?? SourceProvenance();
  if (!provenance.libraryIds.contains(library.id)) {
    provenance.libraryIds.add(library.id);
  }
  provenance.originId = library.id;
  provenance.updateLibraryId = library.id;
  provenance.sourceFileName = Uri.parse(url).pathSegments.last;
  manager.updateProvenance(source.key, provenance);
  App.rootContext.showMessage(message: "Source library switched".tl);
}

class SourceLibrariesPage extends StatefulWidget {
  const SourceLibrariesPage({super.key});

  @override
  State<SourceLibrariesPage> createState() => _SourceLibrariesPageState();
}

class _SourceLibrariesPageState extends State<SourceLibrariesPage> {
  List<ComicSourceLibrary> get libraries => ComicSourceLibraryManager.all();

  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_changed);
    super.dispose();
  }

  void _addLibrary() {
    _editLibrary();
  }

  void _editLibrary([ComicSourceLibrary? library]) {
    var name = library?.name ?? '';
    var url = library?.url ?? '';
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(library == null ? "Add library".tl : "Edit library".tl),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              decoration: InputDecoration(labelText: "Library name".tl),
              initialValue: name,
              onChanged: (value) => name = value,
            ),
            TextFormField(
              decoration: const InputDecoration(
                labelText: "URL",
                hintText: "index.json",
              ),
              initialValue: url,
              onChanged: (value) => url = value,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text("Cancel".tl),
          ),
          FilledButton(
            onPressed: () {
              final existing = findLibraryByUrl(libraries, url);
              if (!isHttpSourceUrl(url) ||
                  (library != null &&
                      existing != null &&
                      existing.id != library.id)) {
                context.showMessage(message: "Invalid URL".tl);
                return;
              }
              if (library == null) {
                ComicSourceLibraryManager.add(name, url);
              } else {
                ComicSourceLibraryManager.edit(
                  library.id,
                  name: name,
                  url: url,
                );
              }
              Navigator.pop(dialogContext);
              setState(() {});
            },
            child: Text("Confirm".tl),
          ),
        ],
      ),
    );
  }

  void _removeLibrary(ComicSourceLibrary library) {
    showConfirmDialog(
      context: context,
      title: "Delete library".tl,
      content: "Delete library '@n'? Installed sources are kept.".tlParams({
        "n": library.name,
      }),
      onConfirm: () {
        ComicSourceLibraryManager.remove(library.id);
        setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = libraries;
    return Scaffold(
      appBar: AppBar(
        title: Text("Source libraries".tl),
        actions: [
          const _CheckUpdatesButton(),
          IconButton(
            tooltip: "Add library".tl,
            icon: const Icon(Icons.add),
            onPressed: _addLibrary,
          ),
        ],
      ),
      body: items.isEmpty
          ? Center(child: Text("No source libraries".tl))
          : ReorderableListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              onReorder: (oldIndex, newIndex) {
                if (newIndex > oldIndex) newIndex--;
                ComicSourceLibraryManager.reorder(oldIndex, newIndex);
                setState(() {});
              },
              itemBuilder: (context, index) {
                final library = items[index];
                return ListTile(
                  key: ValueKey(library.id),
                  leading: ReorderableDragStartListener(
                    index: index,
                    child: const Icon(Icons.drag_handle),
                  ),
                  title: Text(library.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(library.url),
                      Text(
                        library.lastChecked == null
                            ? "Never checked".tl
                            : 'Last checked: @time'.tlParams({
                                'time': DateTime.fromMillisecondsSinceEpoch(
                                  library.lastChecked!,
                                ).toLocal().toString().split('.').first,
                              }),
                      ),
                    ],
                  ),
                  onTap: () =>
                      context.to(() => _LibraryCatalogPage(library: library)),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'toggle') {
                        ComicSourceLibraryManager.setEnabled(
                          library.id,
                          !library.enabled,
                        );
                        setState(() {});
                      } else if (value == 'edit') {
                        _editLibrary(library);
                      } else if (value == 'delete') {
                        _removeLibrary(library);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'toggle',
                        child: Text(
                          library.enabled ? "Disable".tl : "Enable".tl,
                        ),
                      ),
                      PopupMenuItem(value: 'edit', child: Text("Edit".tl)),
                      PopupMenuItem(value: 'delete', child: Text("Delete".tl)),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

Future<List<Map<String, dynamic>>> loadSourceLibraryCatalog(
  ComicSourceLibrary library,
) {
  return BackgroundTasks.instance.run<List<Map<String, dynamic>>>(
    'source-catalog:${library.id}',
    library.name,
    (task) async {
      final entries = await fetchCompatibleSourceCatalog(library.url);
      final current = ComicSourceLibraryManager.find(library.id);
      if (current == null || current.url != library.url) {
        throw StateError('Source library settings changed while checking');
      }
      ComicSourceLibraryManager.markChecked(library.id);
      task.update(message: '@n sources'.tlParams({'n': entries.length}));
      task.resultLabel = "View source catalog".tl;
      task.onOpenResult = () => App.rootContext.to(
        () => _LibraryCatalogPage(library: library, initialEntries: entries),
      );
      return entries;
    },
  );
}

class _LibraryCatalogPage extends StatefulWidget {
  const _LibraryCatalogPage({required this.library, this.initialEntries});

  final ComicSourceLibrary library;
  final List<Map<String, dynamic>>? initialEntries;

  @override
  State<_LibraryCatalogPage> createState() => _LibraryCatalogPageState();
}

class _LibraryCatalogPageState extends State<_LibraryCatalogPage> {
  List<Map<String, dynamic>>? entries;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    entries = widget.initialEntries;
    loading = entries == null;
    if (loading) _load();
  }

  Future<void> _load() async {
    if (isExtensionRepository(widget.library.url)) {
      setState(() => loading = false);
      return;
    }
    try {
      final result = await loadSourceLibraryCatalog(widget.library);
      if (mounted) {
        setState(() {
          entries = result;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          entries = [];
          loading = false;
        });
        context.showError(error: e.toString());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isExtensionRepository(widget.library.url) ||
        (entries?.any((e) => e['_format'] == 'mihon') ?? false)) {
      return ExtensionCatalogPage(
        repository: widget.library.url,
        title: widget.library.name,
      );
    }
    if (loading) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.library.name)),
        body: Center(
          child: TextButton.icon(
            icon: const CircularProgressIndicator(),
            label: Text("View task".tl),
            onPressed: () => showBackgroundTask(
              context,
              BackgroundTasks.instance.latest(
                'source-catalog:${widget.library.id}',
              )!,
            ),
          ),
        ),
      );
    }
    final installed = ComicSource.all().map((source) => source.key).toSet();
    final visibleEntries = entries!.where((entry) {
      final key = resolveCatalogSourceKey(
        entry['key']?.toString() ?? '',
        installed,
      );
      return ComicSourceManager().isVisible(key);
    }).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.library.name)),
      body: ListView.builder(
        itemCount: visibleEntries.length,
        itemBuilder: (context, index) {
          final entry = visibleEntries[index];
          final key = resolveCatalogSourceKey(
            entry['key']?.toString() ?? '',
            installed,
          );
          final source = ComicSource.find(key);
          final provenance = source == null
              ? null
              : ComicSourceManager().provenanceFor(key);
          final url = resolveSourceDownloadUrl(
            url: entry['url']?.toString(),
            fileName: entry['fileName']?.toString(),
            listUrl: widget.library.url,
          );
          final entryFileName = url == null
              ? null
              : Uri.tryParse(url)?.pathSegments.lastOrNull;
          final currentFileName = source == null
              ? null
              : provenance?.sourceFileName ??
                    io.File(source.filePath).uri.pathSegments.last;
          final isCurrentVariant =
              provenance?.originId == widget.library.id &&
              entryFileName == currentFileName;
          return ListTile(
            title: Text(entry['name']?.toString() ?? key),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry['version']?.toString() ?? ''),
                if (entry['description']?.toString().trim().isNotEmpty == true)
                  Text(entry['description'].toString().trim()),
              ],
            ),
            trailing: installed.contains(key)
                ? isCurrentVariant
                      ? const Icon(Icons.check)
                      : IconButton(
                          tooltip: "Switch source library".tl,
                          icon: const Icon(Icons.swap_horiz),
                          onPressed: source == null || url == null
                              ? null
                              : () async {
                                  await _switchSourceLibrary(
                                    source: source,
                                    library: widget.library,
                                    url: url,
                                  );
                                  if (mounted) setState(() {});
                                },
                        )
                : IconButton(
                    tooltip: "Add".tl,
                    icon: const Icon(Icons.add),
                    onPressed: url == null
                        ? null
                        : () async {
                            await _installSourceFromLibrary(
                              url,
                              widget.library.id,
                            );
                            if (mounted) setState(() {});
                          },
                  ),
          );
        },
      ),
    );
  }
}

void _validatePages() {
  List explorePages = appdata.settings['explore_pages'];
  List categoryPages = appdata.settings['categories'];
  List networkFavorites = appdata.settings['favorites'];

  var totalExplorePages = ComicSource.all()
      .map((e) => e.explorePages.map((e) => e.title))
      .expand((element) => element)
      .toList();
  var totalCategoryPages = ComicSource.all()
      .map((e) => e.categoryData?.key)
      .where((element) => element != null)
      .map((e) => e!)
      .toList();
  var totalNetworkFavorites = ComicSource.all()
      .map((e) => e.favoriteData?.key)
      .where((element) => element != null)
      .map((e) => e!)
      .toList();

  for (var page in List.from(explorePages)) {
    if (!totalExplorePages.contains(page)) {
      explorePages.remove(page);
    }
  }
  for (var page in List.from(categoryPages)) {
    if (!totalCategoryPages.contains(page)) {
      categoryPages.remove(page);
    }
  }
  for (var page in List.from(networkFavorites)) {
    if (!totalNetworkFavorites.contains(page)) {
      networkFavorites.remove(page);
    }
  }

  appdata.settings['explore_pages'] = explorePages.toSet().toList();
  appdata.settings['categories'] = categoryPages.toSet().toList();
  appdata.settings['favorites'] = networkFavorites.toSet().toList();

  appdata.saveData();
}

void _addAllPagesWithComicSource(ComicSource source) {
  var explorePages = appdata.settings['explore_pages'];
  var categoryPages = appdata.settings['categories'];
  var networkFavorites = appdata.settings['favorites'];
  var searchPages = appdata.settings['searchSources'];

  if (source.explorePages.isNotEmpty) {
    for (var page in source.explorePages) {
      if (!explorePages.contains(page.title)) {
        explorePages.add(page.title);
      }
    }
  }
  if (source.categoryData != null &&
      !categoryPages.contains(source.categoryData!.key)) {
    categoryPages.add(source.categoryData!.key);
  }
  if (source.favoriteData != null &&
      !networkFavorites.contains(source.favoriteData!.key)) {
    networkFavorites.add(source.favoriteData!.key);
  }
  if (source.searchPageData != null && !searchPages.contains(source.key)) {
    searchPages.add(source.key);
  }

  appdata.settings['explore_pages'] = explorePages.toSet().toList();
  appdata.settings['categories'] = categoryPages.toSet().toList();
  appdata.settings['favorites'] = networkFavorites.toSet().toList();
  appdata.settings['searchSources'] = searchPages.toSet().toList();

  appdata.saveData();
}

class _EditFilePage extends StatefulWidget {
  const _EditFilePage(this.path, this.onExit);

  final String path;

  final void Function() onExit;

  @override
  State<_EditFilePage> createState() => __EditFilePageState();
}

class __EditFilePageState extends State<_EditFilePage> {
  var current = '';

  @override
  void initState() {
    super.initState();
    current = File(widget.path).readAsStringSync();
  }

  @override
  void dispose() {
    File(widget.path).writeAsStringSync(current);
    widget.onExit();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: Appbar(title: Text("Edit".tl)),
      body: Column(
        children: [
          Container(height: 0.6, color: context.colorScheme.outlineVariant),
          Expanded(
            child: CodeEditor(
              initialValue: current,
              onChanged: (value) => current = value,
            ),
          ),
        ],
      ),
    );
  }
}

void showSourceUpdateDialog([Map<String, String>? checkedUpdates]) {
  final current = ComicSourceManager().availableUpdates;
  final updates = Map<String, String>.fromEntries(
    (checkedUpdates ?? current).entries.where(
      (entry) => ComicSourceManager().isVisible(entry.key),
    ),
  );
  final visibleCurrent = current.keys.where(ComicSourceManager().isVisible).toSet();
  final stillCurrent = updates.length == visibleCurrent.length &&
      updates.entries.every((entry) => current[entry.key] == entry.value);
  final text = updates.entries
      .map(
        (entry) =>
            '${ComicSource.find(entry.key)?.name ?? entry.key}: ${entry.value}',
      )
      .join('\n');
  showDialog<void>(
    context: App.rootContext,
    builder: (context) => ContentDialog(
      title: "Updates".tl,
      content: Text(
        text.isEmpty ? "No updates".tl : text,
      ).paddingHorizontal(16),
      actions: [
        if (updates.isNotEmpty && stillCurrent)
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              final future = ComicSourcePage.updateAll();
              unawaited(
                future.catchError((Object error, StackTrace stack) {
                  Log.error('ComicSource', error, stack);
                  return SourceUpdateResult(0, 0, [error.toString()], false);
                }),
              );
              unawaited(
                showBackgroundTask(
                  App.rootContext,
                  BackgroundTasks.instance.latest('source-update-all')!,
                ),
              );
            },
            child: Text("Update all".tl),
          ),
      ],
    ),
  );
}

class _CheckUpdatesButton extends StatelessWidget {
  const _CheckUpdatesButton();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BackgroundTasks.instance,
      builder: (context, _) {
        final running =
            BackgroundTasks.instance.latest('source-check')?.isRunning == true;
        return FilledButton.tonalIcon(
          icon: const Icon(Icons.update),
          label: Text(running ? "Checking".tl : "Check updates".tl),
          onPressed: () {
            final future = ComicSourcePage.checkComicSourceUpdate();
            unawaited(
              future.catchError((Object error, StackTrace stack) {
                Log.error('ComicSource', error, stack);
                return -1;
              }),
            );
            unawaited(
              showBackgroundTask(
                context,
                BackgroundTasks.instance.latest('source-check')!,
              ),
            );
          },
        );
      },
    );
  }
}

class _CallbackSetting extends StatefulWidget {
  const _CallbackSetting({required this.setting, required this.sourceKey});

  final MapEntry<String, Map<String, dynamic>> setting;

  final String sourceKey;

  @override
  State<_CallbackSetting> createState() => _CallbackSettingState();
}

class _CallbackSettingState extends State<_CallbackSetting> {
  String get key => widget.setting.key;

  String get buttonText => widget.setting.value['buttonText'] ?? "Click";

  String get title => widget.setting.value['title'] ?? key;

  bool isLoading = false;

  Future<void> onClick() async {
    if (isLoading) return;
    setState(() => isLoading = true);
    try {
      await Future.sync(() => widget.setting.value['callback']([]));
      final source = ComicSource.find(widget.sourceKey);
      await source?.saveData();
      if (mounted) {
        context.showMessage(
          message:
              (key == 'clear_device_info'
                      ? 'Device information cleared'
                      : 'Operation completed')
                  .tl,
        );
      }
    } catch (e) {
      if (mounted) context.showError(error: e);
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title.ts(widget.sourceKey)),
      trailing: Button.normal(
        onPressed: onClick,
        isLoading: isLoading,
        child: Text(buttonText.ts(widget.sourceKey)),
      ).fixHeight(32),
    );
  }
}

class _SliverComicSource extends StatefulWidget {
  const _SliverComicSource({
    super.key,
    required this.source,
    required this.edit,
    required this.update,
    required this.delete,
  });

  final ComicSource source;

  final void Function(ComicSource source) edit;
  final void Function(ComicSource source) update;
  final void Function(ComicSource source) delete;

  @override
  State<_SliverComicSource> createState() => _SliverComicSourceState();
}

class _SliverComicSourceState extends State<_SliverComicSource> {
  bool expanded = false;
  ComicSource get source => widget.source;

  String? _provenanceText() {
    final provenance = ComicSourceManager().provenanceFor(source.key);
    if (provenance == null) return null;
    if (provenance.originId != null) {
      final origin = ComicSourceLibraryManager.find(provenance.originId!);
      if (origin == null) return "Source library removed".tl;
      final others = provenance.libraryIds
          .where((id) => id != provenance.originId)
          .length;
      return others == 0
          ? "From @lib".tlParams({"lib": origin.name})
          : "From @lib and @n more".tlParams({"lib": origin.name, "n": others});
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    var newVersion = ComicSourceManager().availableUpdates[source.key];
    bool hasUpdate =
        newVersion != null && compareSemVer(newVersion, source.version);
    final updateState = ComicSourceManager().updateStates[source.key];
    final stateLabel = switch (updateState) {
      ComicSourceUpdateState.downloading => 'Downloading'.tl,
      ComicSourceUpdateState.parsing => 'Parsing'.tl,
      ComicSourceUpdateState.writing => 'Writing'.tl,
      ComicSourceUpdateState.success => 'Updated'.tl,
      ComicSourceUpdateState.failed => 'Update failed'.tl,
      ComicSourceUpdateState.canceled => 'Canceled'.tl,
      ComicSourceUpdateState.waiting => 'Waiting'.tl,
      null => null,
    };

    return SliverMainAxisGroup(
      slivers: [
        SliverPadding(padding: const EdgeInsets.only(top: 4)),
        SliverToBoxAdapter(
          child: ListTile(
            key: ValueKey('source-header-${source.key}'),
            onTap: () => setState(() => expanded = !expanded),
            title: LayoutBuilder(
              builder: (context, constraints) {
                return Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth,
                      ),
                      child: Text(
                        source.name,
                        style: ts.s18,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: context.colorScheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        source.version,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    if (hasUpdate)
                      Tooltip(
                        message: newVersion,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: context.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            "New Version".tl,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    if (stateLabel != null)
                      Text(
                        stateLabel,
                        style: TextStyle(
                          fontSize: 12,
                          color: updateState == ComicSourceUpdateState.failed
                              ? context.colorScheme.error
                              : context.colorScheme.primary,
                        ),
                      ),
                  ],
                );
              },
            ),
            subtitle: _provenanceText() == null
                ? null
                : Text(
                    _provenanceText()!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<String>(
                  tooltip: 'More'.tl,
                  onSelected: (value) {
                    switch (value) {
                      case 'settings':
                        setState(() => expanded = true);
                      case 'edit':
                        widget.edit(source);
                      case 'update':
                        widget.update(source);
                      case 'privacy':
                        unawaited(
                          ComicSourceManager().setIncognitoOnly(
                            source.key,
                            !ComicSourceManager().isIncognitoOnly(source.key),
                          ),
                        );
                      case 'delete':
                        widget.delete(source);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'settings',
                      child: Text('Source settings'.tl),
                    ),
                    if (source is! MihonSource)
                      PopupMenuItem(
                        value: 'edit',
                        enabled: updateState == null,
                        child: Text('Edit config'.tl),
                      ),
                    PopupMenuItem(value: 'update', child: Text('Update'.tl)),
                    PopupMenuItem(
                      value: 'privacy',
                      child: Text(
                        ComicSourceManager().isIncognitoOnly(source.key)
                            ? 'Show in all modes'.tl
                            : 'Show only in incognito mode'.tl,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      enabled: updateState == null,
                      child: Text('Delete'.tl),
                    ),
                  ],
                ),
                IconButton(
                  tooltip: (expanded ? 'Collapse' : 'Source settings').tl,
                  icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
                  onPressed: () => setState(() => expanded = !expanded),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _SourceStatusBadge(source: source, manager: SourceCheckManager.search),
                _SourceStatusBadge(source: source, manager: SourceCheckManager.instance),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: context.colorScheme.outlineVariant,
                  width: 0.6,
                ),
              ),
            ),
          ),
        ),
        if (expanded) ...[
          _section('Source settings'.tl, Icons.tune, buildSourceSettings()),
          _section('Availability checks'.tl, Icons.fact_check_outlined, [
            for (final manager in [SourceCheckManager.search, SourceCheckManager.instance])
              if (manager.supports(source)) _SourceCheckTile(source: source, manager: manager),
          ]),
          _section('Account'.tl, Icons.person_outline, _buildAccount()),
        ],
      ],
    );
  }

  Widget _section(String title, IconData icon, Iterable<Widget> children) {
    final items = children.toList();
    if (items.isEmpty) return const SliverToBoxAdapter();
    return SliverToBoxAdapter(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(children: [
            Icon(icon, size: 18, color: context.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Semantics(header: true, child: Text(title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(color: context.colorScheme.primary),
            ))),
          ]),
        ),
        ...items,
      ]),
    );
  }

  Iterable<Widget> buildSourceSettings() sync* {
    // Try to get dynamic settings first (for getters), fall back to cached settings
    var settingsMap = source.getSettingsDynamic() ?? source.settings;

    if (settingsMap == null) {
      return;
    } else if (source.data['settings'] == null) {
      source.data['settings'] = {};
    }
    for (var item in settingsMap.entries) {
      var key = item.key;
      String type = item.value['type'];
      try {
        if (type == "select") {
          var current = source.data['settings'][key];
          if (current == null) {
            var d = item.value['default'];
            for (var option in item.value['options']) {
              if (option['value'] == d) {
                current = option['text'] ?? option['value'];
                break;
              }
            }
          } else {
            current =
                item.value['options'].firstWhere(
                  (e) => e['value'] == current,
                  orElse: () => <String, dynamic>{},
                )['text'] ??
                current;
          }
          yield ListTile(
            title: Text((item.value['title'] as String).ts(source.key)),
            trailing: Select(
              current: current?.toString().ts(source.key),
              values: (item.value['options'] as List)
                  .map<String>(
                    (e) => ((e['text'] ?? e['value']) as String).ts(source.key),
                  )
                  .toList(),
              onTap: (i) {
                source.data['settings'][key] =
                    item.value['options'][i]['value'];
                source.saveData();
                setState(() {});
              },
            ),
          );
        } else if (type == "switch") {
          var current = source.data['settings'][key] ?? item.value['default'];
          yield ListTile(
            title: Text((item.value['title'] as String).ts(source.key)),
            trailing: Switch(
              value: current,
              onChanged: (v) {
                source.data['settings'][key] = v;
                source.saveData();
                setState(() {});
              },
            ),
          );
        } else if (type == "input") {
          var current =
              source.data['settings'][key] ?? item.value['default'] ?? '';
          yield ListTile(
            title: Text((item.value['title'] as String).ts(source.key)),
            subtitle: Text(
              current,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () {
                showInputDialog(
                  context: context,
                  title: (item.value['title'] as String).ts(source.key),
                  initialValue: current,
                  inputValidator: item.value['validator'] == null
                      ? null
                      : RegExp(item.value['validator']),
                  onConfirm: (value) {
                    source.data['settings'][key] = value;
                    source.saveData();
                    setState(() {});
                    return null;
                  },
                );
              },
            ),
          );
        } else if (type == "callback") {
          yield _CallbackSetting(setting: item, sourceKey: source.key);
        }
      } catch (e, s) {
        Log.error("ComicSourcePage", "Failed to build a setting\n$e\n$s");
      }
    }
  }

  final _reLogin = <String, bool>{};

  Iterable<Widget> _buildAccount() sync* {
    if (source.account == null) return;
    final bool logged = source.isLogged;
    if (!logged) {
      yield ListTile(
        title: Text("Log in".tl),
        trailing: const Icon(Icons.arrow_right),
        onTap: () async {
          await context.to(
            () => _LoginPage(config: source.account!, source: source),
          );
          source.saveData();
          setState(() {});
        },
      );
    }
    if (logged) {
      for (var item in source.account!.infoItems) {
        if (item.builder != null) {
          yield item.builder!(context);
        } else {
          yield ListTile(
            title: Text(item.title.tl),
            subtitle: item.data == null ? null : Text(item.data!()),
            onTap: item.onTap,
          );
        }
      }
      if (source.data["account"] is List) {
        bool loading = _reLogin[source.key] == true;
        yield ListTile(
          title: Text("Re-login".tl),
          onTap: () async {
            if (source.data["account"] == null) {
              context.showMessage(message: "No data".tl);
              return;
            }
            setState(() {
              _reLogin[source.key] = true;
            });
            final List account = source.data["account"];
            var res = await source.account!.login!(account[0], account[1]);
            if (res.error) {
              context.showError(error: res.errorMessage!);
            } else {
              context.showMessage(message: "Success".tl);
            }
            setState(() {
              _reLogin[source.key] = false;
            });
          },
          trailing: loading
              ? const SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        );
      }
      yield ListTile(
        title: Text("Log out".tl),
        onTap: () {
          source.data["account"] = null;
          source.account?.logout();
          source.saveData();
          ComicSourceManager().notifyStateChange();
          setState(() {});
        },
        trailing: const Icon(Icons.logout),
      );
    }
  }
}

class _LoginPage extends StatefulWidget {
  const _LoginPage({required this.config, required this.source});

  final AccountConfig config;

  final ComicSource source;

  @override
  State<_LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<_LoginPage> {
  String username = "";
  String password = "";
  bool loading = false;

  final Map<String, String> _cookies = {};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const Appbar(title: Text('')),
      body: Center(
        child: Container(
          padding: const EdgeInsets.all(16),
          constraints: const BoxConstraints(maxWidth: 400),
          child: AutofillGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text("Login".tl, style: const TextStyle(fontSize: 24)),
                const SizedBox(height: 32),
                if (widget.config.cookieFields == null)
                  TextField(
                    decoration: InputDecoration(
                      labelText: "Username".tl,
                      border: const OutlineInputBorder(),
                    ),
                    enabled: widget.config.login != null,
                    onChanged: (s) {
                      username = s;
                    },
                    autofillHints: const [AutofillHints.username],
                  ).paddingBottom(16),
                if (widget.config.cookieFields == null)
                  TextField(
                    decoration: InputDecoration(
                      labelText: "Password".tl,
                      border: const OutlineInputBorder(),
                    ),
                    obscureText: true,
                    enabled: widget.config.login != null,
                    onChanged: (s) {
                      password = s;
                    },
                    onSubmitted: (s) => login(),
                    autofillHints: const [AutofillHints.password],
                  ).paddingBottom(16),
                for (var field in widget.config.cookieFields ?? <String>[])
                  TextField(
                    decoration: InputDecoration(
                      labelText: field,
                      border: const OutlineInputBorder(),
                    ),
                    obscureText: true,
                    enabled: widget.config.validateCookies != null,
                    onChanged: (s) {
                      _cookies[field] = s;
                    },
                  ).paddingBottom(16),
                if (widget.config.login == null &&
                    widget.config.cookieFields == null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline),
                      const SizedBox(width: 8),
                      Text("Login with password is disabled".tl),
                    ],
                  )
                else
                  Button.filled(
                    isLoading: loading,
                    onPressed: login,
                    child: Text("Continue".tl),
                  ),
                const SizedBox(height: 24),
                if (widget.config.loginWebsite != null)
                  TextButton(
                    onPressed: () {
                      if (App.isLinux) {
                        loginWithWebview2();
                      } else {
                        loginWithWebview();
                      }
                    },
                    child: Text("Login with webview".tl),
                  ),
                const SizedBox(height: 8),
                if (widget.config.registerWebsite != null)
                  TextButton(
                    onPressed: () =>
                        launchUrlString(widget.config.registerWebsite!),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.link),
                        const SizedBox(width: 8),
                        Text("Create Account".tl),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void login() {
    if (widget.config.login != null) {
      if (username.isEmpty || password.isEmpty) {
        showToast(
          message: "Cannot be empty".tl,
          icon: const Icon(Icons.error_outline),
          context: context,
        );
        return;
      }
      setState(() {
        loading = true;
      });
      widget.config.login!(username, password).then((value) {
        if (value.error) {
          context.showError(error: value.errorMessage!);
          setState(() {
            loading = false;
          });
        } else {
          if (mounted) {
            context.pop();
          }
        }
      });
    } else if (widget.config.validateCookies != null) {
      setState(() {
        loading = true;
      });
      var cookies = widget.config.cookieFields!
          .map((e) => _cookies[e] ?? '')
          .toList();
      widget.config.validateCookies!(cookies).then((value) {
        if (value) {
          widget.source.data['account'] = 'ok';
          widget.source.saveData();
          context.pop();
        } else {
          context.showMessage(message: "Invalid cookies".tl);
          setState(() {
            loading = false;
          });
        }
      });
    }
  }

  void loginWithWebview() async {
    var url = widget.config.loginWebsite!;
    var title = '';
    bool success = false;

    void validate(InAppWebViewController c) async {
      if (widget.config.checkLoginStatus != null &&
          widget.config.checkLoginStatus!(url, title)) {
        var cookies = (await c.getCookies(url)) ?? [];
        var localStorageItems = await c.webStorage.localStorage.getItems();
        var mappedLocalStorage = <String, dynamic>{};
        for (var item in localStorageItems) {
          if (item.key != null) {
            mappedLocalStorage[item.key!] = item.value;
          }
        }
        widget.source.data['_localStorage'] = mappedLocalStorage;
        await widget.source.saveData();
        SingleInstanceCookieJar.instance?.saveFromResponse(
          Uri.parse(url),
          cookies,
        );
        success = true;
        widget.config.onLoginWithWebviewSuccess?.call();
        App.mainNavigatorKey?.currentContext?.pop();
      }
    }

    await context.to(
      () => AppWebview(
        initialUrl: widget.config.loginWebsite!,
        onNavigation: (u, c) {
          url = u;
          validate(c);
          return false;
        },
        onTitleChange: (t, c) {
          title = t;
          validate(c);
        },
      ),
    );
    if (success) {
      widget.source.data['account'] = 'ok';
      widget.source.saveData();
      context.pop();
    }
  }

  // for linux
  void loginWithWebview2() async {
    if (!await DesktopWebview.isAvailable()) {
      context.showMessage(message: "Webview is not available".tl);
    }

    var url = widget.config.loginWebsite!;
    var title = '';
    bool success = false;

    void onClose() {
      if (success) {
        widget.source.data['account'] = 'ok';
        widget.source.saveData();
        context.pop();
      }
    }

    void validate(DesktopWebview webview) async {
      if (widget.config.checkLoginStatus != null &&
          widget.config.checkLoginStatus!(url, title)) {
        var cookiesMap = await webview.getCookies(url);
        var cookies = <io.Cookie>[];
        cookiesMap.forEach((key, value) {
          cookies.add(io.Cookie(key, value));
        });
        SingleInstanceCookieJar.instance?.saveFromResponse(
          Uri.parse(url),
          cookies,
        );
        var localStorageJson = await webview.evaluateJavascript(
          "JSON.stringify(window.localStorage);",
        );
        var localStorage = <String, dynamic>{};
        try {
          var decoded = jsonDecode(localStorageJson ?? '');
          if (decoded is Map<String, dynamic>) {
            localStorage = decoded;
          }
        } catch (e) {
          Log.error("ComicSourcePage", "Failed to parse localStorage JSON\n$e");
        }
        widget.source.data['_localStorage'] = localStorage;
        await widget.source.saveData();
        success = true;
        widget.config.onLoginWithWebviewSuccess?.call();
        webview.close();
        onClose();
      }
    }

    var webview = DesktopWebview(
      initialUrl: widget.config.loginWebsite!,
      onTitleChange: (t, webview) {
        title = t;
        validate(webview);
      },
      onNavigation: (u, webview) {
        url = u;
        validate(webview);
      },
      onClose: onClose,
    );

    webview.open();
  }
}
