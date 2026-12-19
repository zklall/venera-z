import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app_error.dart';
import 'package:venera/network/copy_manga_limit.dart';
import 'package:venera/utils/translations.dart';

const host = 'api.copy2000.online';
const error = 'Invalid status code: 210';

Response<String> limited({
  String path = 'comic2/hjsw?in_mainland=true&request_id&platform=3',
  String source = 'copyApp',
  String method = 'GET',
  String? retryAfter,
  String body = '{}',
  int status = 210,
}) => Response(
  requestOptions: RequestOptions(
    path: 'https://$host/api/v3/$path',
    headers: {'source': source},
    method: method,
  ),
  statusCode: status,
  headers: Headers.fromMap({
    if (retryAfter != null) 'retry-after': [retryAfter],
  }),
  data: body,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  late DateTime now;
  late List<Duration> waits;
  late CopyMangaLimit limit;

  setUp(() {
    now = DateTime.utc(2026);
    waits = [];
    limit = CopyMangaLimit(
      now: () => now,
      wait: (delay) async {
        waits.add(delay);
        now = now.add(delay);
      },
    );
  });

  test('short server wait rebuilds details once and recovers', () async {
    var attempts = 0;
    final value = await limit.load(host, () async {
      if (++attempts == 1) {
        limit.observe(
          limited(body: '{"message":"Expected available in 5 seconds."}'),
        );
        throw error;
      }
      return 'ok';
    });
    expect(value, 'ok');
    expect(attempts, 2);
    expect(waits, [const Duration(seconds: 5)]);
  });

  test('long wait and remaining seconds are respected across titles', () async {
    var attempts = 0;
    Future<void> fetch() async {
      attempts++;
      limit.observe(
        limited(
          retryAfter: '65',
          body: '{"message":"Expected available in 1 second."}',
        ),
      );
      throw error;
    }

    await expectLater(
      limit.load(host, fetch),
      throwsA(contains('retry-after=65')),
    );
    now = now.add(const Duration(seconds: 23));
    try {
      await limit.load(host, fetch);
      fail('Expected cooldown');
    } catch (e) {
      final info = AppErrorInfo.from(e);
      expect(info.retrySeconds, 42);
      expect(info.message, contains('42'));
      expect(info.message, isNot(contains('210')));
      expect(info.canAutoRetry, isFalse);
    }
    expect(attempts, 1);
    expect(waits, isEmpty);
    expect(await limit.load('other.invalid', () async => 'other'), 'other');
    now = now.add(const Duration(seconds: 43));
    expect(await limit.load(host, () async => 'ok'), 'ok');
  });

  test(
    'HTTP date is honored and a shorter response cannot remove cooldown',
    () async {
      limit.observe(
        limited(
          retryAfter: HttpDate.format(now.add(const Duration(minutes: 1))),
        ),
      );
      limit.observe(limited(retryAfter: '2'));
      await expectLater(
        limit.load(host, () async => 'ok'),
        throwsA(contains('retry-after=60')),
      );
    },
  );

  test(
    'unknown duration gives one bounded retry and a cooldown on failure',
    () async {
      var attempts = 0;
      Future<void> fetch() async {
        attempts++;
        limit.observe(limited(retryAfter: 'bad', body: 'invalid'));
        throw error;
      }

      await expectLater(
        limit.load(host, fetch),
        throwsA(contains('retry-after=30')),
      );
      await expectLater(
        limit.load(host, fetch),
        throwsA(contains('retry-after=30')),
      );
      expect(attempts, 2);
      expect(waits, [const Duration(seconds: 3)]);
    },
  );

  test('overlapping failures share one retry allowance', () async {
    final start = Completer<void>();
    final resume = Completer<void>();
    final limiter = CopyMangaLimit(
      now: () => now,
      wait: (d) async {
        start.complete();
        await resume.future;
        now = now.add(d);
      },
    );
    var attempts = 0;
    final result = limiter.load(host, () async {
      if (++attempts > 1) return 'ok';
      limiter.observe(limited(retryAfter: '3'));
      throw error;
    });
    await start.future;
    await expectLater(
      limiter.load(host, () async => 'unexpected'),
      throwsA(contains('retry-after=3')),
    );
    resume.complete();
    expect(await result, 'ok');
    expect(attempts, 2);
  });

  test('never retries unrelated operations or a different error', () async {
    for (final response in [
      limited(status: 200),
      limited(status: 402),
      limited(path: 'comic2/hjsw/query'),
      limited(path: 'search/comic'),
      limited(path: 'comic/hjsw/chapter2/123'),
      limited(method: 'POST'),
      limited(source: 'other'),
    ]) {
      limit.observe(response);
      await expectLater(
        limit.load(host, () async => throw error),
        throwsA(error),
      );
    }
    await expectLater(
      limit.load(host, () async {
        limit.observe(limited());
        throw 'HTTP 403';
      }),
      throwsA('HTTP 403'),
    );
    expect(waits, isEmpty);
  });
}
