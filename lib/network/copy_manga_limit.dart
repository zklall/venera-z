import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../foundation/app_error.dart';

/// Copy's older JS sources discard the response body on a detail-page 210.
/// Keep only the retry deadline, never the response, credentials or comic ID.
class CopyMangaLimit {
  CopyMangaLimit({
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
  }) : _now = now ?? DateTime.now,
       _wait = wait ?? Future<void>.delayed;

  static final instance = CopyMangaLimit();
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;
  final _until = <String, DateTime>{};
  final _retrying = <String>{};

  static final _detail = RegExp(r'^/api/v3/comic2/[^/]+/?$');
  static final _seconds = RegExp(
    r'(?:available in|retry in|wait|请等待|請等待|请于|請於)\s*(\d+)\s*(?:seconds?|秒)',
    caseSensitive: false,
  );

  int? _delay(Response response) {
    final header = response.headers['retry-after']?.firstOrNull?.trim();
    if (header != null) {
      final seconds = int.tryParse(header);
      if (seconds != null && seconds >= 0) return seconds;
      try {
        return (HttpDate.parse(header).difference(_now()).inMilliseconds / 1000)
            .ceil();
      } on HttpException {
        // Fall through to the site's JSON message.
      }
    }
    final body = response.data;
    if (body is! String || body.length > 8192) return null;
    try {
      final data = jsonDecode(body);
      if (data is! Map) return null;
      final match = _seconds.firstMatch('${data['message'] ?? data['detail']}');
      return int.tryParse(match?.group(1) ?? '');
    } on FormatException {
      return null;
    }
  }

  void observe(Response response) {
    final request = response.requestOptions;
    if (response.statusCode != 210 ||
        request.method != 'GET' ||
        request.headers['source'] != 'copyApp' ||
        !_detail.hasMatch(request.uri.path)) {
      return;
    }
    final host = request.uri.authority;
    final seconds = _delay(response) ?? (_retrying.contains(host) ? 30 : 3);
    final now = _now();
    _until.removeWhere((_, until) => !until.isAfter(now));
    final until = now.add(Duration(seconds: seconds.clamp(1, 86400)));
    if (_until[host]?.isAfter(until) != true) _until[host] = until;
  }

  Duration _remaining(String host) =>
      _until[host]?.difference(_now()) ?? Duration.zero;

  Never _limited(Duration remaining) {
    final seconds = (remaining.inMilliseconds / 1000).ceil().clamp(1, 86400);
    throw 'CopyManga HTTP 210 retry-after=$seconds';
  }

  /// Retry the JS callback so that time-sensitive headers are rebuilt.
  /// A second caller must not issue another request during the same wait.
  Future<T> load<T>(String host, Future<T> Function() request) async {
    final remaining = _remaining(host);
    if (remaining > Duration.zero) _limited(remaining);
    try {
      return await request();
    } catch (error) {
      final delay = _remaining(host);
      if (AppErrorInfo.statusCode(error) != 210 || delay <= Duration.zero) {
        rethrow;
      }
      if (delay > const Duration(seconds: 8) || !_retrying.add(host)) {
        _limited(delay);
      }
      try {
        // Dart timers truncate fractional milliseconds.
        await _wait(
          Duration(milliseconds: (delay.inMicroseconds / 1000).ceil()),
        );
        final rest = _remaining(host);
        if (rest > Duration.zero) _limited(rest);
        try {
          return await request();
        } catch (second) {
          final next = _remaining(host);
          if (AppErrorInfo.statusCode(second) == 210 && next > Duration.zero) {
            _limited(next);
          }
          rethrow;
        }
      } finally {
        _retrying.remove(host);
      }
    }
  }
}
