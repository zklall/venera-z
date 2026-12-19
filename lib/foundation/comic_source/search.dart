import 'dart:convert';

import '../app_error.dart';
import '../res.dart';
import 'comic_source.dart';

/// One source and one set of filters. Keep the successful queries for pagination.
class SourceSearch {
  SourceSearch(this.source, this.keyword, [List<String>? filters])
    : options = List.unmodifiable(
        filters ??
            source.searchOptions?.map((option) => option.defaultValue) ??
            const <String>[],
      );

  final SearchPageData source;
  final String keyword;
  final List<String> options;
  String? _fallback;
  final _parts = <String>[];
  final _lastPage = <String, int>{};
  final _seenOn = <(String, String), Object>{};

  String get effectiveKeyword =>
      _parts.isEmpty ? _fallback ?? keyword : _parts.join(' / ');

  static final _symbols = RegExp(r'[\p{P}\p{S}]+', unicode: true);
  static final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final _separator = RegExp(r'[:：—–]+|\s+-\s+');
  static final _filter = RegExp(
    r'://|(^|\s)-?(?:language|artist|author|group|parody|character|female|male|tag|category|creator|series|作者|分类|标签|语言)[:：](?=\S)',
    caseSensitive: false,
  );

  static String? cleanedKeyword(String text) {
    // Preserve source-specific tag syntax, including auto-added language filters.
    if (!_symbols.hasMatch(text) || _filter.hasMatch(text)) return null;
    final cleaned = text
        .replaceAll(_symbols, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return _word.hasMatch(cleaned) ? cleaned : null;
  }

  static bool _stopRetry(String error) {
    final status = AppErrorInfo.statusCode(error);
    return const {210, 401, 402, 403, 429}.contains(status) ||
        RegExp(
          r'cloudflare|login (?:expired|required)|not logged in|not login|too many requests|cancelled|canceled|风控|频繁|限流|登录|\b210[:：]',
          caseSensitive: false,
        ).hasMatch(error);
  }

  Future<Res<List<Comic>>> first() =>
      source.loadPage == null ? loadNext(null) : loadPage(1);

  Future<Res<List<Comic>>> loadPage(int page) => _load(page, null);

  Future<Res<List<Comic>>> loadNext(String? cursor) => _load(null, cursor);

  Future<Res<List<Comic>>> _request(
    String query,
    int? page,
    String? cursor,
  ) async {
    try {
      return page == null
          ? await source.loadNext!(query, cursor, options)
          : await source.loadPage!(query, page, options);
    } catch (error) {
      return Res.error(error.toString());
    }
  }

  Future<Res<List<Comic>>> _load(int? page, String? cursor) async {
    if (cursor != null || (page != null && page != 1)) {
      return _parts.isEmpty
          ? _request(_fallback ?? keyword, page, cursor)
          : _loadParts(page, cursor);
    }

    _parts.clear();
    _lastPage.clear();
    _seenOn.clear();
    _fallback = null;
    var result = await _request(keyword, page, null);
    if (result.error) {
      if (_stopRetry(result.errorMessage!)) return result;
      final cleaned = cleanedKeyword(keyword);
      if (cleaned == null) return result;
      result = await _request(cleaned, page, null);
      if (result.success) _fallback = cleaned;
      if (result.error && _stopRetry(result.errorMessage!)) return result;
    }
    if (result.dataOrNull?.isNotEmpty == true || _filter.hasMatch(keyword)) {
      return result;
    }

    // An empty response also warrants a split, even without an HTTP error.
    final separator = _separator.firstMatch(keyword);
    if (separator == null) return result;
    final main = keyword.substring(0, separator.start).trim();
    final subtitle = keyword.substring(separator.end).trim();
    if (!_word.hasMatch(main) || !_word.hasMatch(subtitle)) return result;
    _parts.addAll({main, subtitle});
    final split = await _loadParts(page, null);
    if (split.error) {
      _parts.clear();
      if (result.success && !_stopRetry(split.errorMessage!)) return result;
    }
    return split;
  }

  Future<Res<List<Comic>>> _loadParts(int? page, String? cursor) async {
    // Each source cursor belongs to exactly one query, even if both tokens match.
    final cursors = cursor == null
        ? null
        : (jsonDecode(cursor) as Map).cast<String, String>();
    final next = <String, String>{};
    final comics = <(String, String), Comic>{};
    final pageKey = page ?? cursor ?? 1;
    Res<List<Comic>>? failure;
    var responded = false;
    for (final part in _parts) {
      if (page != null && page > (_lastPage[part] ?? page)) continue;
      if (cursors != null && !cursors.containsKey(part)) continue;
      final result = await _request(part, page, cursors?[part]);
      if (result.error) {
        failure = result;
        if (page == 1) _lastPage[part] = 0;
        if (_stopRetry(result.errorMessage!)) {
          if (comics.isEmpty) return result;
          break;
        }
        continue;
      }
      responded = true;
      for (final comic in result.data) {
        final id = (comic.sourceKey, comic.id);
        if ((_seenOn[id] ?? pageKey) == pageKey) {
          comics.putIfAbsent(id, () => comic);
        }
      }
      if (page == null) {
        if (result.subData is String) next[part] = result.subData;
      } else if (result.data.isEmpty) {
        _lastPage[part] = page;
      } else if (result.subData is int) {
        _lastPage[part] = result.subData;
      }
    }
    if (!responded && failure != null) return failure;
    for (final id in comics.keys) {
      _seenOn[id] = pageKey;
    }
    final Object? more;
    if (page == null) {
      more = next.isEmpty ? null : jsonEncode(next);
    } else {
      more = _lastPage.length == _parts.length
          ? _lastPage.values.reduce((a, b) => a > b ? a : b)
          : null;
    }
    return Res(comics.values.toList(), subData: more);
  }
}
