import 'package:flutter/material.dart';
import 'package:venera/utils/chapter_visibility.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/opencc.dart';

import 'liquid_glass.dart';

class ChapterSectionTabs extends StatelessWidget {
  const ChapterSectionTabs({
    super.key,
    required this.sections,
    required this.selected,
    required this.onChanged,
  });

  final ChapterSections sections;
  final ChapterSection selected;
  final ValueChanged<ChapterSection> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = LiquidGlass.enabledOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: .5),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              for (final section in ChapterSection.values)
                Expanded(child: _tab(context, section, glass)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, ChapterSection section, bool glass) {
    final scheme = Theme.of(context).colorScheme;
    final active = section == selected;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    final label = section == ChapterSection.volumes
        ? 'Volumes'.tl
        : 'Serial chapters'.tl;
    final count = sections.indexes(section).length;
    final radius = BorderRadius.circular(22);
    final content = Material(
      color: active && !glass ? scheme.secondaryContainer : Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: () => onChanged(section),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 15,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: active ? .16 : .08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(color: color, fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      selected: active,
      button: true,
      child: active && glass
          ? LiquidGlass(
              borderRadius: radius,
              bevelWidth: 8,
              tint: scheme.primary.withValues(alpha: .12),
              shadow: false,
              child: content,
            )
          : content,
    );
  }
}

String chapterSectionTitle(String title) {
  final name = title.trim();
  final match = RegExp(r'^([卷巻])?([0-9]+(?:\.[0-9]+)?)$').firstMatch(name);
  if (match == null) return title.displayText;
  final label = match[1] == null ? 'Chapter no. @number' : 'Volume @number';
  return label.tlParams({'number': match[2]!});
}
