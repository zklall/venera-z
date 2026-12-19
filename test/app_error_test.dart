import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/res.dart';
import 'support/test_translations.dart';

class _LoadFixture extends StatefulWidget {
  const _LoadFixture(this.failure, this.called, {this.throwInstead = false});
  final String failure;
  final VoidCallback called;
  final bool throwInstead;
  @override
  State<_LoadFixture> createState() => _LoadFixtureState();
}

class _LoadFixtureState extends LoadingState<_LoadFixture, String> {
  @override
  Future<Res<String>> loadData() async {
    widget.called();
    if (widget.throwInstead) throw StateError(widget.failure);
    return Res.error(widget.failure);
  }

  @override
  Widget buildContent(BuildContext context, String data) => Text(data);
}

void main() {
  setUpAll(ensureTestTranslations);
  setUp(() => appdata.settings['language'] = 'en-US');
  test(
    'HTTP failures provide recovery advice without inventing site policy',
    () {
      for (final code in [210, 401, 402, 403, 404, 429, 500, 503]) {
        final typed = AppErrorInfo.from(
          DioException(
            requestOptions: RequestOptions(path: '/comic'),
            response: Response(
              requestOptions: RequestOptions(path: '/comic'),
              statusCode: code,
            ),
          ),
        );
        final string = AppErrorInfo.from('Invalid Status Code: $code');
        expect(typed.title, string.title);
        expect(typed.message, isNot(contains('$code')));
        expect(typed.canAutoRetry, isFalse);
      }
      expect(
        AppErrorInfo.from('Invalid status code: 210').message,
        isNot(contains('40')),
      );
      expect(
        AppErrorInfo.from('Invalid status code: 402').message,
        isNot(contains('pay')),
      );
      expect(
        AppErrorInfo.from('SocketException: failed host lookup').canAutoRetry,
        isTrue,
      );
      expect(
        AppErrorInfo.from('https://example.org/book/402').title,
        'Operation could not be completed',
      );
    },
  );
  test(
    'local file, source and sync errors have distinct actionable messages',
    () {
      expect(
        AppErrorInfo.from('FileSystemException: No space left on device').title,
        'Not enough storage',
      );
      expect(
        AppErrorInfo.from('FileSystemException: Permission denied').title,
        'Cannot access this folder',
      );
      expect(
        AppErrorInfo.from(
          'TypeError: cannot read property name of undefined',
        ).title,
        'The source could not read the website data',
      );
      expect(
        AppErrorInfo.from('key(Komiic) already exists').message,
        contains('Switch source library'),
      );
      expect(
        AppErrorInfo.from('Invalid WebDAV configuration').message,
        contains('WebDAV'),
      );
      expect(
        AppErrorInfo.from('FormatException: Update checksum mismatch').message,
        contains('APK'),
      );
      expect(
        AppErrorInfo.from('PlatformException(secret internal stack)').message,
        isNot(contains('secret')),
      );
    },
  );
  test('unknown failures never echo source data or credentials', () {
    for (final raw in [
      'private marker',
      'Authorization: Bearer private-marker',
      '{"code":402,"message":"private-marker"}',
      '<html>private-marker</html>',
      'CopyManga HTTP 210 retry-after=9876543210987654321 private-marker',
      'file:///data/private-marker',
    ]) {
      final info = AppErrorInfo.from(raw);
      expect(info.summary, isNot(contains('private')));
      expect(info.summary, isNot(contains('987654')));
    }
    expect(
      AppErrorInfo.from('{"code":402}').title,
      'Access restricted by the website',
    );
    expect(
      AppErrorInfo.from('HTTP/1.1 429 Too Many Requests').title,
      'Too many requests',
    );
    expect(AppErrorInfo.from('状态码：403').title, 'The website refused access');
    expect(AppErrorInfo.from('TimeoutException').title, 'Connection timed out');
    expect(
      AppErrorInfo.from('Invalid image data').title,
      'This image could not be displayed',
    );
    expect(
      AppErrorInfo.from('invalid catalog URL').title,
      'Cannot add this source library',
    );
  });

  test(
    'storage and backup failures explain recovery without disclosing paths',
    () {
      expect(
        AppErrorInfo.from('Directory is not empty').title,
        'Cannot use this folder',
      );
      final backup = AppErrorInfo.from(
        'FormatException: Backup is missing /private/db',
      );
      expect(backup.title, 'The backup is incomplete or damaged');
      expect(backup.summary, isNot(contains('/private/db')));
      expect(
        AppErrorInfo.from('Bad state: No sample comics found.').title,
        'No sample comic found',
      );
      expect(AppErrorInfo.statusCode('402/800'), isNull);
    },
  );

  testWidgets('details contain advice without the server response', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showAppErrorDetails(context, 'status=403 body: secret'),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('The website refused access'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('empty sources offer setup without a network error', (
    tester,
  ) async {
    var configured = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SourceSetupPrompt(
          title: 'No Search Sources',
          hasSources: false,
          onConfigure: () => configured = true,
        ),
      ),
    );
    expect(find.text('No Search Sources'), findsOneWidget);
    await tester.tap(find.text('Add sources'));
    expect(configured, isTrue);
  });

  testWidgets('raw errors are absent from the recovery page', (tester) async {
    const raw =
        'TypeError: cannot read property name of undefined\nat loadInfo (CopyManga:717:35)';
    var retries = 0;
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: NetworkError(
          message: raw,
          withAppbar: false,
          retry: () => retries++,
        ),
      ),
    );
    expect(find.text(raw), findsNothing);
    expect(
      find.text('The source could not read the website data'),
      findsOneWidget,
    );
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
    expect(find.text('Diagnostic details'), findsNothing);
    expect(find.text(raw), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'verification keeps a working Verify entry instead of generic Retry',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NetworkError(
            message: 'CloudflareException: https://example.test/chapter',
            withAppbar: false,
            retry: () {},
          ),
        ),
      );
      expect(find.text('Verify'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.textContaining('https://'), findsNothing);
    },
  );
  testWidgets(
    'unexpected thrown failure exits loading and keeps diagnostics hidden',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: _LoadFixture(
            'internal diagnostic',
            () => calls++,
            throwInstead: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Operation could not be completed'), findsOneWidget);
      expect(find.textContaining('internal diagnostic'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('large text can scroll to recovery actions on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: NetworkError(
          message: 'Invalid status code: 402',
          withAppbar: false,
          retry: () {},
        ),
      ),
    );
    await tester.ensureVisible(find.text('Retry'));
    expect(find.text('Diagnostic details'), findsNothing);
    expect(find.text('Export logs'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('disposing during a network retry stops further requests', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: _LoadFixture(
          'SocketException: failed host lookup',
          () => calls++,
        ),
      ),
    );
    await tester.pump();
    expect(calls, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });
  for (final error in [
    'Invalid status code: 210',
    'Invalid Status Code: 402',
    'CloudflareException: https://example.test',
    'Login expired',
    'TypeError: cannot read property name of undefined',
  ]) {
    testWidgets('does not rapidly retry $error', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(home: _LoadFixture(error, () => calls++)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
