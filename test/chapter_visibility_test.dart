import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/utils/chapter_visibility.dart';

void main() {
  test('Komiic volumes and sparse serials keep their source IDs and order', () {
    const chapters = ComicChapters({
      'a': '卷01',
      'b': '00',
      'c': '卷110',
      'd': '879.3',
      'e': '1109',
      'f': '1119',
    });
    final sections = ChapterSections.split(chapters, [0, 1, 2, 3, 4, 5])!;
    expect(sections.volumes, [0, 2]);
    expect(sections.serials, [1, 3, 4, 5]);
    expect(sections.containing(2), ChapterSection.volumes);
    expect(sections.containing(4), ChapterSection.serials);
    expect(sections.containing(null), ChapterSection.volumes);
    expect(chapters.ids.elementAt(sections.serials.last), 'f');
    expect(chapters.titles.elementAt(sections.volumes.last), '卷110');
    expect(ChapterSections.split(chapters, [2, 5])!.serials, [5]);
  });

  test('a volume reference on a serial is not a standalone volume', () {
    const chapters = ComicChapters({
      'v': '第十二卷',
      'v2': 'Vol. 2',
      'c': '第23話',
      'c2': '第1卷 第1话',
      'c3': 'Vol. 2 Chapter 5',
      'extra': '番外',
    });
    final sections = ChapterSections.split(chapters, [0, 1, 2, 3, 4, 5])!;
    expect(sections.volumes, [0, 1]);
    expect(sections.serials, [2, 3, 4, 5]);
  });

  test('leave single-format, unrecognised and source-grouped lists alone', () {
    for (final chapters in [
      const ComicChapters({'a': '卷01', 'b': '卷02'}),
      const ComicChapters({'a': '卷01', 'b': '后记'}),
      const ComicChapters({'a': '1', 'b': '第2话'}),
      const ComicChapters.grouped({
        'books': {'a': '卷01'},
        'episodes': {'b': '1'},
      }),
    ]) {
      expect(ChapterSections.split(chapters, [0, 1]), isNull);
    }
  });

  test('maps grouped duplicate chapters to their original indexes', () {
    const chapters = ComicChapters.grouped({
      'volume-1': {'same-id': ' Bonus '},
      'volume-2': {'same-id': 'bonus'},
    });

    expect(ChapterVisibility.grouped(chapters, hideDuplicates: true), [
      [0],
      <int>[],
    ]);
    expect(ChapterVisibility.grouped(chapters, hideDuplicates: false), [
      [0],
      [0],
    ]);
  });
}
