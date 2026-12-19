part of 'comic_source_page.dart';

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
        final checking = manager.isChecking(source.key);
        return ListTile(
          title: Text(manager.title),
          subtitle: Text(
            checking ? manager.progress : result?.summary ?? 'Not checked'.tl,
          ),
          leading: checking
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  result == null
                      ? Icons.help_outline
                      : result.passed
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                ),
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
    if (result == null) {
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
                    if (result.error != null) ErrorNotice(error: result.error!),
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
