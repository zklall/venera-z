part of 'components.dart';

class ErrorNotice extends StatelessWidget {
  const ErrorNotice({super.key, required this.error, this.forSearch = false});
  final bool forSearch;
  final Object error;
  @override
  Widget build(BuildContext context) {
    final info = AppErrorInfo.from(error, forSearch: forSearch);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(info.title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        Text(info.message),
      ],
    );
  }
}

void showAppErrorDetails(BuildContext context, Object error) {
  final info = AppErrorInfo.from(error);
  final challenge = CloudflareException.fromString(error.toString());
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(info.title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(child: Text(info.message)),
      ),
      actions: [
        if (challenge != null)
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              passCloudflare(challenge, () {});
            },
            child: Text('Verify'.tl),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Close'.tl),
        ),
      ],
    ),
  );
}

void showAppError({required BuildContext context, required Object error}) {
  final info = AppErrorInfo.from(error);
  Log.error('Operation failed', error.toString());
  _showToast(
    context: context,
    message: info.title,
    seconds: 8,
    icon: const Icon(Icons.error_outline),
    trailing: TextButton(
      onPressed: () => showAppErrorDetails(context, error),
      child: Text('Details'.tl),
    ),
  );
}
