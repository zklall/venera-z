import 'dart:async';
import 'dart:ui' show TargetImageSize;

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/background_tasks.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/image_codec.dart';
import 'package:venera/utils/translations.dart';

import 'comic_source.dart';
import 'search.dart';

enum SourceCheckStage { catalog, details, pages, image, search }

extension SourceCheckStageLabel on SourceCheckStage {
  String get label => switch (this) {
    SourceCheckStage.search => 'Search'.tl,
    SourceCheckStage.catalog => 'Comic list'.tl,
    SourceCheckStage.details => 'Comic details'.tl,
    SourceCheckStage.pages => 'Chapter pages'.tl,
    SourceCheckStage.image => 'Comic image'.tl,
  };
}

class SourceCheckResult {
  const SourceCheckResult({
    required this.stage,
    this.error,
    this.comic,
    this.episode,
    this.imageKey,
    this.resultCount,
    this.noSample = false,
    this.keyword,
    this.effectiveKeyword,
  });

  final SourceCheckStage stage;
  final String? error;
  final Comic? comic;
  final String? episode;
  final String? imageKey;
  final int? resultCount;
  final bool noSample;
  final String? keyword;
  final String? effectiveKeyword;
  bool get passed => error == null && (readable || resultCount != null);
  String get summary {
    if (error != null) {
      return 'Check failed at @stage'.tlParams({'stage': stage.label});
    }
    if (stage == SourceCheckStage.search) {
      return resultCount == 0
          ? 'Search responded, no matches'.tl
          : 'Search returned @count results'.tlParams({'count': resultCount!});
    }
    return 'Readable'.tl;
  }

  bool get readable => stage == SourceCheckStage.image && error == null;
}

typedef SourceCheckImageLoader =
    Future<void> Function(
      String imageKey,
      String sourceKey,
      String comicId,
      String episode,
    );

/// Exercises the same source callbacks and image processing as the reader.
/// A catalog or a cover alone cannot establish that a comic is readable.
class SourceAvailabilityChecker {
  SourceAvailabilityChecker({
    SourceCheckImageLoader? loadImage,
    this.timeout = const Duration(seconds: 15),
  }) : _loadImage = loadImage ?? _checkImage;

  final SourceCheckImageLoader _loadImage;
  final Duration timeout;

  static Future<void> _checkImage(
    String key,
    String source,
    String cid,
    String eid,
  ) async {
    Uint8List? bytes;
    await for (final event in ImageDownloader.loadComicImageUnwrapped(
      key,
      source,
      cid,
      eid,
      useCache: false,
    )) {
      if (event.imageBytes != null) {
        bytes = event.imageBytes;
        break;
      }
    }
    if (bytes == null) throw StateError('Empty image response');
    await validateImageBytes(bytes);
  }

  static Future<void> validateImageBytes(Uint8List bytes) async {
    if (bytes.isEmpty) throw StateError('Empty image response');
    final codec = await decodeImageBytes(
      bytes,
      getTargetSize: (w, h) {
        return const TargetImageSize(width: 512);
      },
    );
    try {
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } finally {
      codec.dispose();
    }
  }

  Future<List<Comic>> _catalog(ComicSource source) async {
    Object? lastError;
    for (final page in source.explorePages.take(3)) {
      try {
        final comics = await _catalogPage(page).timeout(timeout);
        if (comics.isNotEmpty) return comics;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    return const [];
  }

  Future<List<Comic>> _catalogPage(ExplorePageData page) async {
    if (page.loadPage != null) return (await page.loadPage!(1)).data;
    if (page.loadNext != null) return (await page.loadNext!(null)).data;
    if (page.loadMultiPart != null) {
      return (await page.loadMultiPart!()).data
          .expand((part) => part.comics)
          .toList();
    }
    if (page.loadMixed != null) {
      return (await page.loadMixed!(1)).data.expand<Comic>((part) {
        if (part is ExplorePagePart) return part.comics;
        if (part is List<Comic>) return part;
        return const <Comic>[];
      }).toList();
    }
    return const [];
  }

  // A timeout stops waiting, but source callbacks and image downloads do not
  // expose cancellation here. Do not advertise this check as cancellable.
  Future<SourceCheckResult> checkSearch(
    ComicSource source,
    String keyword,
  ) async {
    final data = source.searchPageData;
    if (data == null || (data.loadPage == null && data.loadNext == null)) {
      return SourceCheckResult(
        stage: SourceCheckStage.search,
        error: 'Search is not supported'.tl,
      );
    }
    final search = SourceSearch(data, keyword);
    try {
      final result = await search.first().timeout(timeout);
      return SourceCheckResult(
        stage: SourceCheckStage.search,
        keyword: keyword,
        effectiveKeyword: search.effectiveKeyword,
        error: result.errorMessage,
        resultCount: result.error ? null : result.data.length,
      );
    } catch (error) {
      return SourceCheckResult(
        stage: SourceCheckStage.search,
        keyword: keyword,
        error: error.toString(),
      );
    }
  }

  Future<SourceCheckResult> check(
    ComicSource source, {
    String? comicId,
    ValueChanged<SourceCheckStage>? onStage,
  }) async {
    var stage = SourceCheckStage.catalog;
    Comic? sample;
    String? episode;
    String? imageKey;
    try {
      onStage?.call(stage);
      final id = comicId?.trim();
      final samples = id != null && id.isNotEmpty
          ? [Comic(id, '', id, null, null, '', source.key, null, null)]
          : await _catalog(source);
      if (samples.isEmpty) {
        return SourceCheckResult(
          stage: stage,
          noSample: true,
          error: 'No sample comics found. Enter a comic ID to check.',
        );
      }
      if (source.loadComicInfo == null || source.loadComicPages == null) {
        throw StateError('This source does not support online reading');
      }
      SourceCheckResult? failure;
      // A removed or restricted first title must not condemn the whole source.
      for (final comic in samples.take(3)) {
        sample = comic;
        episode = null;
        imageKey = null;
        try {
          stage = SourceCheckStage.details;
          onStage?.call(stage);
          final Res<ComicDetails> details = await source
              .loadComicInfo!(comic.id)
              .timeout(timeout);
          final info = details.data;
          sample = Comic(
            info.title,
            info.cover,
            comic.id,
            info.subTitle,
            null,
            '',
            source.key,
            info.maxPage,
            null,
          );
          stage = SourceCheckStage.pages;
          onStage?.call(stage);
          episode = info.chapters?.ids.firstOrNull;
          if (info.chapters != null && episode == null) {
            throw StateError('No readable chapters found');
          }
          final pages = await source.loadComicPages!(comic.id, episode).timeout(
            timeout,
          );
          imageKey = pages.data.firstOrNull;
          if (imageKey == null) throw StateError('No comic pages found');
          stage = SourceCheckStage.image;
          onStage?.call(stage);
          await _loadImage(
            imageKey,
            source.key,
            comic.id,
            episode ?? '0',
          ).timeout(timeout);
          return SourceCheckResult(
            stage: stage,
            comic: sample,
            episode: episode,
            imageKey: imageKey,
          );
        } catch (e) {
          final result = SourceCheckResult(
            stage: stage,
            error: e.toString(),
            comic: sample,
            episode: episode,
            imageKey: imageKey,
          );
          if (failure == null || stage.index >= failure.stage.index) {
            failure = result;
          }
        }
      }
      return failure!;
    } catch (e) {
      return SourceCheckResult(
        stage: stage,
        error: e.toString(),
        comic: sample,
        episode: episode,
        imageKey: imageKey,
      );
    }
  }
}

enum SourceCheckStatus { passed, noMatches, noSample, failed }

class SourceCheckSnapshot {
  const SourceCheckSnapshot(this.status, this.time);
  final SourceCheckStatus status;
  final DateTime time;
}

/// Store just the outcome, source version and time. Full results (including
/// sample pages and custom queries) are only available in the current session.
class SourceCheckHistory {
  static final local = SourceCheckHistory();
  Map<String, dynamic> _records = {};
  VoidCallback? _persist;

  void configure(Map<String, dynamic> records, VoidCallback persist) {
    _records = records;
    _persist = persist;
  }

  SourceCheckSnapshot? read(String key, String version) {
    final record = _records[key];
    if (record is! Map || record['version'] != version) return null;
    final time = record['time'];
    if (time is! int || time <= 0 || time > 8640000000000000) return null;
    for (final status in SourceCheckStatus.values) {
      if (status.name == record['status']) {
        return SourceCheckSnapshot(
          status,
          DateTime.fromMillisecondsSinceEpoch(time),
        );
      }
    }
    return null;
  }

  void save(String key, String version, SourceCheckResult result) {
    final status = result.passed
        ? (result.resultCount == 0
              ? SourceCheckStatus.noMatches
              : SourceCheckStatus.passed)
        : result.noSample
        ? SourceCheckStatus.noSample
        : SourceCheckStatus.failed;
    _records[key] = {
      'status': status.name,
      'version': version,
      'time': DateTime.now().millisecondsSinceEpoch,
    };
    _persist?.call();
  }

  void remove(String key) {
    if (_records.remove(key) != null) _persist?.call();
  }
}

class SourceCheckManager extends ChangeNotifier {
  SourceCheckManager({
    BackgroundTasks? tasks,
    SourceAvailabilityChecker? checker,
    this.forSearch = false,
    SourceCheckHistory? history,
  }) : _history = history ?? SourceCheckHistory(),
       _tasks = tasks ?? BackgroundTasks.instance,
       _checker = checker ?? SourceAvailabilityChecker();

  static final instance = SourceCheckManager(history: SourceCheckHistory.local);
  static final search = SourceCheckManager(
    forSearch: true,
    history: SourceCheckHistory.local,
  );
  final SourceCheckHistory _history;

  bool supports(ComicSource source) {
    if (!forSearch) {
      return source.loadComicInfo != null && source.loadComicPages != null;
    }
    final data = source.searchPageData;
    return data?.loadPage != null || data?.loadNext != null;
  }

  String _key(String key) => forSearch ? 'source-search:$key' : taskKey(key);

  SourceCheckSnapshot? lastCheck(ComicSource source) =>
      _history.read(_key(source.key), source.version);

  static void clearBoth(String key) {
    instance.clear(key);
    search.clear(key);
  }

  static const defaultKeyword = 'One Piece';
  final bool forSearch;
  String get title => forSearch ? 'Check search'.tl : 'Check readability'.tl;
  String get progress =>
      forSearch ? 'Checking search…'.tl : 'Checking readability…'.tl;

  static void checkBoth(ComicSource source) {
    if (instance.supports(source)) unawaited(instance.check(source));
    if (search.supports(source)) unawaited(search.check(source));
  }

  final BackgroundTasks _tasks;
  final SourceAvailabilityChecker _checker;
  final _results = <String, SourceCheckResult>{};
  final _checkedSources = <String, ComicSource>{};
  final _activeSources = <String, ComicSource>{};
  final _stages = <String, SourceCheckStage>{};
  final _generations = <String, int>{};

  static String taskKey(String sourceKey) => 'source-readability:$sourceKey';

  SourceCheckStage? stageFor(String key) => _stages[key];

  SourceCheckResult? resultFor(ComicSource source) =>
      identical(_checkedSources[source.key], source)
      ? _results[source.key]
      : null;

  void clear(String key) {
    _history.remove(_key(key));
    _results.remove(key);
    _checkedSources.remove(key);
    // Invalidate the result without forgetting the in-flight network work.
    // Removing the running entry would allow another check with the same key.
    _generations[key] = (_generations[key] ?? 0) + 1;
    notifyListeners();
  }

  final _running = <String, Future<SourceCheckResult>>{};

  bool isChecking(String key) => _running.containsKey(key);

  Future<SourceCheckResult> check(
    ComicSource source, {
    String? comicId,
    String? keyword,
    bool inBatch = false,
  }) {
    final running = _running[source.key];
    if (running != null) {
      if (identical(_activeSources[source.key], source)) return running;
      final generation = _generations[source.key] ?? 0;
      // An updated source needs its own check, after the old one finishes.
      return running.then((result) {
        if ((_generations[source.key] ?? 0) != generation) return result;
        return check(
          source,
          comicId: comicId,
          keyword: keyword,
          inBatch: inBatch,
        );
      });
    }
    _activeSources[source.key] = source;
    final query = keyword?.trim() ?? "";
    return _running[source.key] = _run(
      source,
      forSearch ? (query.isEmpty ? defaultKeyword : query) : comicId,
      _generations[source.key] ?? 0,
      inBatch,
    );
  }

  Future<SourceCheckResult> _run(
    ComicSource source,
    String? input,
    int generation,
    bool inBatch,
  ) async {
    // Yield so the active future is registered before listeners rebuild.
    await Future<void>.delayed(Duration.zero);
    notifyListeners();
    Future<SourceCheckResult> perform(BackgroundTask? task) async {
      SourceCheckResult result;
      try {
        result = forSearch
            ? await _checker.checkSearch(source, input!)
            : await _checker.check(
                source,
                comicId: input,
                onStage: (stage) {
                  _stages[source.key] = stage;
                  task?.update(message: stage.label);
                  notifyListeners();
                },
              );
      } catch (error) {
        result = SourceCheckResult(
          stage: forSearch
              ? SourceCheckStage.search
              : _stages[source.key] ?? SourceCheckStage.catalog,
          error: error.toString(),
        );
      }
      task?.update(message: result.summary);
      if (!result.passed) {
        task?.addError('${result.summary}\n${result.error ?? ""}');
      }
      return result;
    }

    try {
      final result = inBatch
          ? await perform(null)
          : await _tasks.run<SourceCheckResult>(
              _key(source.key),
              '$title · ${source.name}',
              perform,
            );
      if ((_generations[source.key] ?? 0) == generation) {
        _checkedSources[source.key] = source;
        _results[source.key] = result;
        _history.save(_key(source.key), source.version, result);
      }
      return result;
    } finally {
      _running.remove(source.key);
      _activeSources.remove(source.key);
      _stages.remove(source.key);
      notifyListeners();
    }
  }
}

/// One background task for the queue. Limit parallelism across sources and
/// issue checks serially within each source to avoid bursts on the same site.
class SourceCheckBatch {
  SourceCheckBatch({
    required this.tasks,
    required this.search,
    required this.reading,
  });

  static const taskKey = 'source-availability-all';
  static final instance = SourceCheckBatch(
    tasks: BackgroundTasks.instance,
    search: SourceCheckManager.search,
    reading: SourceCheckManager.instance,
  );

  final BackgroundTasks tasks;
  final SourceCheckManager search;
  final SourceCheckManager reading;

  Future<void> start() {
    final sources = ComicSource.visible();
    if (sources.isEmpty) return Future.value();
    return tasks.run<void>(taskKey, 'Check all sources'.tl, (task) async {
      task.update(total: sources.length);
      var next = 0;
      var finished = 0;
      var failed = 0;
      var unverified = 0;

      Future<void> worker() async {
        while (!task.cancelRequested && next < sources.length) {
          final source = sources[next++];
          var hasFailure = false;
          var verified = false;
          var needsSample = false;
          for (final manager in [search, reading]) {
            if (task.cancelRequested) return;
            if (!identical(ComicSource.find(source.key), source) ||
                !ComicSourceManager().isVisible(source.key)) {
              break;
            }
            if (!manager.supports(source)) continue;
            final result = await manager.check(source, inBatch: true);
            verified = true;
            needsSample |= result.noSample;
            hasFailure |= !result.passed && !result.noSample;
          }
          if (hasFailure) {
            failed++;
          } else if (needsSample || !verified) {
            unverified++;
          }
          task.update(completed: ++finished);
        }
      }

      await Future.wait(List.generate(3, (_) => worker()));
      if (!task.cancelRequested) {
        task.update(
          message: 'Checked @total · @failed with errors · @pending unverified'
              .tlParams({
                'total': finished,
                'failed': failed,
                'pending': unverified,
              }),
        );
      }
    }, cancellable: true);
  }
}
