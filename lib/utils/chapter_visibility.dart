import 'package:venera/foundation/comic_source/comic_source.dart';

abstract final class ChapterVisibility {
  static String _normalize(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static bool _isDuplicate(Set<String> seen, String id, String title) {
    return !seen.add('$id\u0000${_normalize(title)}');
  }

  static List<int> flat(
    ComicChapters chapters, {
    required bool hideDuplicates,
  }) {
    final ids = chapters.ids.toList();
    final titles = chapters.titles.toList();
    final seen = <String>{};
    return [
      for (var i = 0; i < ids.length; i++)
        if (!hideDuplicates || !_isDuplicate(seen, ids[i], titles[i])) i,
    ];
  }

  static List<List<int>> grouped(
    ComicChapters chapters, {
    required bool hideDuplicates,
  }) {
    final seen = <String>{};
    return [
      for (var groupIndex = 0; groupIndex < chapters.groupCount; groupIndex++)
        [
          for (var i = 0; i < chapters.getGroupByIndex(groupIndex).length; i++)
            if (!hideDuplicates ||
                !_isDuplicate(
                  seen,
                  chapters.getGroupByIndex(groupIndex).keys.elementAt(i),
                  chapters.getGroupByIndex(groupIndex).values.elementAt(i),
                ))
              i,
        ],
    ];
  }
}

/// A view of a flat directory. All entries keep their original zero-based
/// indexes, including interleaved volumes and chapters.
class ChapterSections {
  ChapterSections._(this.volumes, this.serials);

  final List<int> volumes;
  final List<int> serials;

  static const _number = r'(?:[0-9０-９]+(?:[.．][0-9０-９]+)?|[零〇一二三四五六七八九十百千两兩]+)';
  static final _volume = RegExp(
    r'^(?:(?:[卷巻]|vol(?:ume)?\.?)\s*#?\s*' +
        _number +
        r'|第?\s*' +
        _number +
        r'\s*[卷巻])(?=$|[\s:：、（(_-])',
    caseSensitive: false,
  );
  static final _serial = RegExp(
    r'^(?:[0-9０-９]+(?:[.．][0-9０-９]+)?$|第?\s*' +
        _number +
        r'\s*[话話章回集]|(?:chapter|ch\.?|episode|ep\.?)\s*#?\s*' +
        _number +
        r')',
    caseSensitive: false,
  );

  static ChapterSections? split(ComicChapters chapters, List<int> visible) {
    if (chapters.isGrouped) return null;
    final titles = chapters.titles.toList();
    final volumes = <int>[];
    final serials = <int>[];
    var hasSerial = false;
    for (final index in visible) {
      final title = titles[index].trim();
      // A volume number in a chapter title is not a standalone book.
      if (_volume.hasMatch(title) && !_chapterInVolume.hasMatch(title)) {
        volumes.add(index);
      } else {
        hasSerial |= _serial.hasMatch(title);
        serials.add(index);
      }
    }
    return volumes.isNotEmpty && hasSerial
        ? ChapterSections._(volumes, serials)
        : null;
  }

  static final _chapterInVolume = RegExp(
    _number + r'\s*[话話章回]|(?:chapter|ch\.?)\s*#?\s*' + _number,
    caseSensitive: false,
  );

  ChapterSection containing(int? rawIndex) =>
      rawIndex != null && serials.contains(rawIndex)
      ? ChapterSection.serials
      : ChapterSection.volumes;

  List<int> indexes(ChapterSection section) =>
      section == ChapterSection.volumes ? volumes : serials;
}

enum ChapterSection { volumes, serials }
