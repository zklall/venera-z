import 'package:venera/foundation/comic_source/comic_source.dart';

ComicSource sourceFixture({
  String key = 'availability-fixture',
  String version = '1',
  List<ExplorePageData> explore = const [],
  SearchPageData? search,
  LoadComicFunc? details,
  LoadComicPagesFunc? pages,
}) => ComicSource(
  'Fixture',
  key,
  null,
  null,
  null,
  null,
  explore,
  search,
  null,
  details,
  null,
  pages,
  null,
  null,
  '',
  '',
  version,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  false,
  false,
  null,
  null,
);

ComicDetails detailsFixture(
  String id, {
  Object? chapters = const {'ep': 'Chapter'},
}) => ComicDetails.fromJson({
  'title': 'Sample $id',
  'cover': '',
  'tags': <String, List<String>>{},
  'comicId': id,
  'sourceKey': 'availability-fixture',
  'chapters': chapters,
});

Comic comicFixture(String id) =>
    Comic(id, '', id, null, null, '', 'availability-fixture', null, null);
