import 'dart:async';
import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/background_tasks.dart';
import 'package:venera/foundation/comic_source/availability.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_source/search.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/translations.dart';

import 'support/source_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  test(
    'failed full title retries once and keeps filters and page metadata',
    () async {
      const title = '复仇者联盟:时间耗尽';
      final calls = <String>[];
      final data = SearchPageData(null, (query, page, filters) async {
        calls.add('$query-$page-${filters.single}');
        if (query == title) return const Res.error('Search failed: 404');
        return Res([comicFixture('1')], subData: 4);
      }, null);
      final search = SourceSearch(data, title, ['zh']);
      expect((await search.first()).subData, 4);
      expect((await search.loadPage(2)).success, isTrue);
      expect(calls, ['$title-1-zh', '复仇者联盟时间耗尽-1-zh', '复仇者联盟时间耗尽-2-zh']);
      expect(search.keyword, title);
    },
  );

  test('cursor pagination retains fallback after a thrown error', () async {
    final calls = <String>[];
    final data = SearchPageData(null, null, (query, next, filters) async {
      calls.add('$query/$next');
      if (query.contains('：')) throw 'Invalid status code: 404';
      return Res([comicFixture('1')], subData: 'next');
    });
    final search = SourceSearch(data, '【标题】：  第二部！');
    final result = await search.first();
    await search.loadNext(result.subData);
    expect(calls, ['【标题】：  第二部！/null', '标题 第二部/null', '标题 第二部/next']);
  });

  test(
    'no retry for successful empty results, unsafe or unchanged queries',
    () async {
      for (final (keyword, error) in [
        ('标题：1', null),
        ('标题', '404'),
        ('：!★', '404'),
        ('作者:名字', '404'),
        ('language:chinese', '404'),
        ('标题：1', 'HTTP 429'),
        ('标题：1', 'Search failed: 429'),
        ('标题：1', '210'),
        ('标题：1', '210：请求受限'),
        ('标题：1', 'HTTP 210'),
        ('标题：1', 'CloudflareException'),
        ('标题：1', 'HTTP 402'),
      ]) {
        var count = 0;
        final search = SourceSearch(
          SearchPageData(null, (q, p, o) async {
            count++;
            return error == null ? const Res([]) : Res.error(error);
          }, null),
          keyword,
        );
        expect((await search.first()).errorMessage, error);
        expect(count, 1, reason: '$keyword $error');
      }
    },
  );

  test('failed retry stops and later pages never switch query', () async {
    final calls = <String>[];
    final search = SourceSearch(
      SearchPageData(null, (q, p, o) async {
        calls.add(q);
        return const Res.error('404');
      }, null),
      'A:B',
    );
    expect((await search.first()).error, isTrue);
    await search.loadPage(2);
    expect(calls, ['A:B', 'AB', 'A:B']);
  });

  test(
    'independent tasks can report readable and failed search together',
    () async {
      final tasks = BackgroundTasks();
      final checker = SourceAvailabilityChecker(
        loadImage: (_, _, _, _) async {},
      );
      final reading = SourceCheckManager(tasks: tasks, checker: checker);
      final search = SourceCheckManager(
        tasks: tasks,
        checker: checker,
        forSearch: true,
      );
      addTearDown(tasks.dispose);
      addTearDown(search.dispose);
      addTearDown(reading.dispose);
      final pending = Completer<Res<List<Comic>>>();
      final source = sourceFixture(
        details: (id) async => Res(detailsFixture(id)),
        pages: (_, _) async => const Res(['image']),
        search: SearchPageData(null, (q, p, o) => pending.future, null),
      );
      final checking = search.check(source);
      expect(search.check(source), same(checking));
      expect((await reading.check(source, comicId: '1')).readable, isTrue);
      expect(search.isChecking(source.key), isTrue);
      pending.complete(const Res.error('Invalid status code: 404'));
      expect((await checking).passed, isFalse);
      expect(
        tasks.latest('source-search:${source.key}')!.status,
        BackgroundTaskStatus.failed,
      );
      expect(reading.resultFor(source)!.readable, isTrue);
      expect(search.resultFor(source)!.stage, SourceCheckStage.search);
      search.clear(source.key);
      expect(search.resultFor(source), isNull);
      expect(reading.resultFor(source), isNotNull);
    },
  );

  test(
    'search check uses defaults and reports retry and empty response separately',
    () async {
      final calls = <String>[];
      final source = sourceFixture(
        search: SearchPageData(
          [
            SearchOptions(
              LinkedHashMap.of({'all': 'All'}),
              'sort',
              'select',
              null,
            ),
          ],
          null,
          (q, cursor, filters) async {
            calls.add('$q-${filters.single}');
            if (q.contains(':')) return const Res.error('404');
            return const Res([]);
          },
        ),
      );
      final checker = SourceAvailabilityChecker();
      final result = await checker.checkSearch(source, '标题:1');
      expect(calls, ['标题:1-all', '标题1-all']);
      expect(result.effectiveKeyword, '标题1');
      expect(result.resultCount, 0);
      expect(result.readable, isFalse);
      expect(result.passed, isTrue);
      expect((await checker.check(source)).passed, isFalse);
      expect((await checker.checkSearch(sourceFixture(), 'a')).passed, isFalse);
    },
  );

  test('search check times out independently', () async {
    final source = sourceFixture(
      search: SearchPageData(
        null,
        (_, _, _) => Completer<Res<List<Comic>>>().future,
        null,
      ),
    );
    final result = await SourceAvailabilityChecker(
      timeout: const Duration(milliseconds: 5),
    ).checkSearch(source, 'test');
    expect(result.passed, isFalse);
    expect(result.error, contains('TimeoutException'));
  });
}
