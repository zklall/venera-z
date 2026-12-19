import '../app_error.dart';
import '../res.dart';
import 'comic_source.dart';

/// One source and one set of filters. Keep the successful query for pagination.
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

  String get effectiveKeyword => _fallback ?? keyword;

  static final _symbols = RegExp(r'[\p{P}\p{S}]+', unicode: true);
  static final _filter = RegExp(
    r'(^|\s)-?(?:language|artist|author|group|parody|character|female|male|tag|category|creator|series|作者|分类|标签|语言):(?=\S)',
    caseSensitive: false,
  );

  static String? cleanedKeyword(String text) {
    // Preserve source-specific tag syntax, including auto-added language filters.
    if (!_symbols.hasMatch(text) || _filter.hasMatch(text)) return null;
    final cleaned = text
        .replaceAll(_symbols, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(cleaned)) return null;
    return cleaned;
  }

  Future<Res<List<Comic>>> first() =>
      source.loadPage == null ? loadNext(null) : loadPage(1);

  Future<Res<List<Comic>>> loadPage(int page) =>
      _load((q) => source.loadPage!(q, page, options), page == 1);

  Future<Res<List<Comic>>> loadNext(String? cursor) =>
      _load((q) => source.loadNext!(q, cursor, options), cursor == null);

  Future<Res<List<Comic>>> _load(
    Future<Res<List<Comic>>> Function(String) request,
    bool firstPage,
  ) async {
    Future<Res<List<Comic>>> attempt(String query) async {
      try {
        return await request(query);
      } catch (error) {
        return Res.error(error.toString());
      }
    }

    final result = await attempt(effectiveKeyword);
    if (!firstPage || result.success || _fallback != null) return result;
    final cleaned = cleanedKeyword(keyword);
    if (cleaned == null) return result;
    final error = result.errorMessage!;
    final status = AppErrorInfo.statusCode(error);
    if (const {210, 401, 402, 403, 429}.contains(status) ||
        RegExp(
          r'cloudflare|login (?:expired|required)|too many requests|cancelled|canceled|风控|频繁|限流|登录|\b210[:：]',
          caseSensitive: false,
        ).hasMatch(error)) {
      return result;
    }
    final retry = await attempt(cleaned);
    if (retry.success) _fallback = cleaned;
    return retry;
  }
}
