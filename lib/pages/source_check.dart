part of 'comic_source_page.dart';

class _CheckAllSourcesButton extends StatelessWidget {
  const _CheckAllSourcesButton();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: BackgroundTasks.instance,
    builder: (context, _) {
      final task = BackgroundTasks.instance.latest(SourceCheckBatch.taskKey);
      final running = task != null && task.isRunning;
      return FilledButton.icon(
        key: const Key('source-check-all'),
        icon: running
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  value: task.progress,
                  strokeWidth: 2,
                  color: context.colorScheme.onPrimary,
                ),
              )
            : const Icon(Icons.fact_check_outlined, size: 20),
        label: Text(
          running
              ? 'Checking @done/@total'.tlParams({
                  'done': task.completed,
                  'total': task.total ?? ComicSource.visible().length,
                })
              : 'Check all sources'.tl,
        ),
        onPressed: () async {
          if (running) {
            await showBackgroundTask(context, task);
            return;
          }
          try {
            await SourceCheckBatch.instance.start();
            final finished = BackgroundTasks.instance.latest(
              SourceCheckBatch.taskKey,
            );
            if (context.mounted &&
                ModalRoute.of(context)?.isCurrent == true &&
                finished?.status == BackgroundTaskStatus.completed) {
              context.showMessage(message: finished!.message);
            }
          } catch (error) {
            if (context.mounted) context.showError(error: error);
          }
        },
      );
    },
  );
}

extension on SourceCheckStatus {
  String get label => switch (this) {
    SourceCheckStatus.passed => 'Working'.tl,
    SourceCheckStatus.noMatches => 'Responding'.tl,
    SourceCheckStatus.failed => 'Failed check'.tl,
    SourceCheckStatus.noSample => 'Needs sample'.tl,
  };
}

String _lastChecked(BuildContext context, SourceCheckSnapshot snapshot) {
  final local = MaterialLocalizations.of(context);
  final time = TimeOfDay.fromDateTime(snapshot.time);
  return 'Last checked @date @time'.tlParams({
    'date': local.formatShortDate(snapshot.time),
    'time': local.formatTimeOfDay(
      time,
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    ),
  });
}

class _SourceStatusBadge extends StatelessWidget {
  const _SourceStatusBadge({required this.source, required this.manager});
  final ComicSource source;
  final SourceCheckManager manager;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: manager,
    builder: (context, _) {
      final colors = context.colorScheme;
      final supported = manager.supports(source);
      final checking = manager.isChecking(source.key);
      final last = manager.lastCheck(source);
      final neutral = colors.onSurfaceVariant;
      final good = context.isDarkMode
          ? const Color(0xff74e4b4)
          : const Color(0xff086546);
      final pending = context.isDarkMode
          ? const Color(0xffffcc80)
          : const Color(0xff8c5000);
      final (color, icon, status) = !supported
          ? (neutral, Icons.remove_circle_outline, 'Not supported'.tl)
          : checking
          ? (colors.primary, Icons.sync, 'Checking now'.tl)
          : switch (last?.status) {
              null => (neutral, Icons.help_outline, 'Unchecked'.tl),
              SourceCheckStatus.passed => (
                good,
                Icons.check_circle,
                SourceCheckStatus.passed.label,
              ),
              SourceCheckStatus.noMatches => (
                good,
                Icons.check_circle_outline,
                SourceCheckStatus.noMatches.label,
              ),
              SourceCheckStatus.failed => (
                colors.error,
                Icons.error,
                SourceCheckStatus.failed.label,
              ),
              SourceCheckStatus.noSample => (
                pending,
                Icons.help_outline,
                SourceCheckStatus.noSample.label,
              ),
            };
      final feature = manager.forSearch ? 'Search'.tl : 'Read pages'.tl;
      return Tooltip(
        message: supported && last != null
            ? _lastChecked(context, last)
            : manager.title,
        child: Material(
          color: Color.alphaBlend(
            color.withValues(alpha: 0.11),
            colors.surface,
          ),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: !supported
                ? null
                : () => showDialog<void>(
                    context: context,
                    builder: (_) =>
                        _SourceCheckDialog(source: source, manager: manager),
                  ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '$feature · $status',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _SourceCheckTile extends StatelessWidget {
  const _SourceCheckTile({required this.source, required this.manager});
  final SourceCheckManager manager;
  final ComicSource source;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: manager,
      builder: (context, _) {
        final result = manager.resultFor(source);
        final last = manager.lastCheck(source);
        final checking = manager.isChecking(source.key);
        return ListTile(
          title: Text(manager.title),
          subtitle: Text(
            checking
                ? manager.progress
                : result?.summary ?? last?.status.label ?? 'Not checked'.tl,
          ),
          leading: checking
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(switch (last?.status) {
                  null || SourceCheckStatus.noSample => Icons.help_outline,
                  SourceCheckStatus.failed => Icons.error_outline,
                  _ => Icons.check_circle_outline,
                }),
          trailing: TextButton(
            onPressed: () => showDialog(
              context: context,
              builder: (_) =>
                  _SourceCheckDialog(source: source, manager: manager),
            ),
            child: Text('Check'.tl),
          ),
        );
      },
    );
  }
}

class _SourceCheckDialog extends StatefulWidget {
  const _SourceCheckDialog({required this.source, required this.manager});
  final SourceCheckManager manager;
  final ComicSource source;

  @override
  State<_SourceCheckDialog> createState() => _SourceCheckDialogState();
}

class _SourceCheckDialogState extends State<_SourceCheckDialog> {
  final _input = TextEditingController();

  @override
  void initState() {
    super.initState();
    final manager = widget.manager;
    final result = manager.resultFor(widget.source);
    if (manager.forSearch) {
      _input.text = result?.keyword ?? SourceCheckManager.defaultKeyword;
    }
    if (result == null && manager.lastCheck(widget.source) == null) {
      unawaited(manager.check(widget.source));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final manager = widget.manager;
    return AnimatedBuilder(
      animation: manager,
      builder: (context, _) {
        final result = manager.resultFor(source);
        final last = manager.lastCheck(source);
        final checking = manager.isChecking(source.key);
        return AlertDialog(
          title: Text('${manager.title} · ${source.name}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _input,
                    enabled: !checking,
                    decoration: InputDecoration(
                      labelText: manager.forSearch
                          ? 'Keyword'.tl
                          : 'Comic ID (optional)'.tl,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (last != null && !checking) ...[
                    Text(
                      _lastChecked(context, last),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (result == null) Text(last.status.label),
                  ],
                  if (checking) ...[
                    const LinearProgressIndicator(),
                    Text(manager.progress),
                    if (manager.stageFor(source.key) case final stage?)
                      Text(stage.label),
                  ] else if (result != null) ...[
                    Text(result.summary),
                    if (result.effectiveKeyword != null &&
                        result.effectiveKeyword != result.keyword)
                      Text(
                        'Retried with “@keyword”'.tlParams({
                          'keyword': result.effectiveKeyword!,
                        }),
                      ),
                    if (result.comic != null) Text(result.comic!.title),
                    if (result.error != null)
                      ErrorNotice(error: result.error!, forSearch: manager.forSearch),
                    if (result.readable)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Image(
                          height: 200,
                          image: ReaderImageProvider(
                            result.imageKey!,
                            source.key,
                            result.comic!.id,
                            result.episode ?? '0',
                            1,
                          ),
                          errorBuilder: (_, error, _) =>
                              ErrorNotice(error: error),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(checking ? 'Continue in background'.tl : 'Close'.tl),
            ),
            FilledButton(
              onPressed: checking
                  ? null
                  : () {
                      unawaited(
                        manager.forSearch
                            ? manager.check(source, keyword: _input.text)
                            : manager.check(source, comicId: _input.text),
                      );
                    },
              child: Text('Check again'.tl),
            ),
          ],
        );
      },
    );
  }
}
