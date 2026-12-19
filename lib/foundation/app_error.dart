import 'package:dio/dio.dart';
import 'package:venera/utils/translations.dart';

/// Presentation only: callers retain the original exception for diagnostics.
class AppErrorInfo {
  const AppErrorInfo(
    this.titleKey,
    this.messageKey, {
    this.canAutoRetry = false,
    this.retrySeconds,
  });
  final String titleKey;
  final String messageKey;
  final bool canAutoRetry;
  final int? retrySeconds;
  String get title => titleKey.tl;
  String get message => retrySeconds == null
      ? messageKey.tl
      : messageKey.tlParams({'seconds': retrySeconds!});

  String get summary => '$title\n$message';

  // Only for channels that also carry normal notifications. Errors always
  // go through from(), including those without any technical markers.
  static final _technical = RegExp(
    r'Exception|Bad state:|\w+Error\b|Null check operator|Error:|StackTrace|Invalid status code|Cloudflare|key\(.+\) already exists|#\d+\s+|\bat .+\([^\n]+:\d+|errno\s*=|XMLHttpRequest|'
    r'https?://|<!doctype|</?\w+[^>]*>|^\s*[\[{]|[{}].*[:=]|(?:authorization|cookie|token|password|headers?|response|request|body)\s*[:=]|bearer\s+\S+|/(?:data|storage|home|Users|var|tmp)/|SQLITE_|java\.lang\.',
    caseSensitive: false,
  );

  static bool isTechnical(String text) =>
      text.length > 300 ||
      statusCode(text) != null ||
      _technical.hasMatch(text);

  static final _status = RegExp(
    r'(?:^\s*(?=(?:210|[45]\d{2})(?:\s*$|\s*[:：-]|\s+[A-Za-z]))|(?:search\s+failed|(?:invalid\s+)?status(?:\s*code)?|http(?:/\d(?:\.\d)?|\s+error)?|状态码|狀態碼|响应码|返回码)\s*(?:of\s+)?["\x27]?\s*[:=：]?\s*|["\x27]code["\x27]\s*:\s*)'
    r'["\x27]?(210|[45]\d{2})(?!\d)',
    caseSensitive: false,
  );

  static int? statusCode(Object error) {
    if (error is DioException && error.response?.statusCode != null) {
      return error.response!.statusCode;
    }
    return int.tryParse(_status.firstMatch(error.toString())?.group(1) ?? '');
  }

  static const _searchFailed = AppErrorInfo(
    'This source could not complete the search',
    'Try a shorter keyword or search another source.',
  );

  factory AppErrorInfo.from(Object error, {bool forSearch = false}) {
    final raw = error.toString();
    final text = raw.toLowerCase();
    final status = statusCode(error);
    if (text.contains('requires an http proxy')) {
      return const AppErrorInfo(
        'Proxy configuration is unsupported',
        'Use an HTTP proxy server or switch to a direct connection in network settings.',
      );
    }
    if (text.contains('requires a newer android version')) {
      return const AppErrorInfo(
        'Extension is incompatible',
        'Update Android or choose an older version of this source extension.',
      );
    }
    if (text.contains('extension signature changed')) {
      return const AppErrorInfo(
        'Extension signature changed',
        'Use an update from the extension’s original repository.',
      );
    }
    if (text.contains('nosuchfieldexception') ||
        text.contains('nosuchfielderror')) {
      return const AppErrorInfo(
        'Source compatibility error',
        'Update Venera Z and try again.',
      );
    }
    if (text.contains('unsupported mihon extension api') ||
        text.contains('noclassdeffounderror') ||
        text.contains('nosuchmethoderror') ||
        text.contains('classnotfoundexception')) {
      return const AppErrorInfo(
        'Extension is incompatible',
        'Update Venera Z or the source extension, then try again.',
      );
    }
    if (text.contains('source list without repository link')) {
      return const AppErrorInfo(
        'Missing repository link',
        'This file is a source list. Add its repository link instead.',
      );
    }
    if (text.contains('no sample comics found')) {
      return const AppErrorInfo(
        'No sample comic found',
        'Enter a comic ID from this source and run the check again.',
      );
    }
    if (text.contains('does not support online reading')) {
      return const AppErrorInfo(
        'This source does not support online reading',
        'Try another comic source.',
      );
    }
    if (text.contains('no readable chapters') ||
        text.contains('no comic pages') ||
        text.contains('empty image response')) {
      return const AppErrorInfo(
        'No readable pages found',
        'Try another chapter or check access on the source website.',
      );
    }
    if (text.contains('local comic not found')) {
      return const AppErrorInfo(
        'Local comic not found',
        'Check the storage folder and refresh the local library.',
      );
    }
    if (text.contains('invalid catalog url') ||
        text.contains('invalid url config') ||
        text.contains('invalid or duplicate catalog url')) {
      return const AppErrorInfo(
        'Cannot add this source library',
        'Check the library link and whether it has already been added.',
      );
    }
    if (text.contains('invalid extension apk') ||
        text.contains('invalid source file') ||
        text.contains('invalid content') ||
        text.contains('key is required') ||
        text.contains('version is required') ||
        text.contains('name is required') ||
        text.contains('not a mihon extension') ||
        text.contains('extension package does not match')) {
      return const AppErrorInfo(
        'Invalid source file',
        'Download the source again from its repository.',
      );
    }
    if (text.contains('cloudflare') &&
        (text.contains('exception') || text.contains('verification'))) {
      return const AppErrorInfo(
        'Website verification required',
        'The website requires a human verification. Tap Verify, complete it in the opened page, then return to continue.',
      );
    }
    if (RegExp(
      r'key\(.+\) already exists',
      caseSensitive: false,
    ).hasMatch(raw)) {
      return const AppErrorInfo(
        'This source is already installed',
        'Use Switch source library to change its provider. Your existing source does not need to be installed again.',
      );
    }
    if (text.contains('no space left') ||
        text.contains('disk full') ||
        text.contains('errno = 28')) {
      return const AppErrorInfo(
        'Not enough storage',
        'Free up storage on this device, then try again.',
      );
    }
    if (text.contains('permission denied') || text.contains('errno = 13')) {
      return const AppErrorInfo(
        'Cannot access this folder',
        'Grant file access or choose a folder the app can read and write.',
      );
    }
    if (text == 'directory is not empty' ||
        text.contains('new storage path cannot be inside') ||
        text == 'directory does not exist') {
      return const AppErrorInfo(
        'Cannot use this folder',
        'Choose an existing, empty folder outside the current library.',
      );
    }
    if (text == 'storage path change already in progress') {
      return const AppErrorInfo(
        'Moving the library',
        'Wait for the current move to finish.',
      );
    }
    if (text.contains('finish or cancel downloads before changing')) {
      return const AppErrorInfo(
        'Downloads in progress',
        'Please finish or cancel downloads before changing the storage path',
      );
    }
    if (text.contains('backup manifest') ||
        text.contains('backup is missing') ||
        text.contains('backup appdata') ||
        text.contains('failed integrity_check') ||
        text.contains('backup contains a symbolic link')) {
      return const AppErrorInfo(
        'The backup is incomplete or damaged',
        'Choose a different backup or export it again on the original device.',
      );
    }
    if (text.contains('invalid webdav configuration')) {
      return const AppErrorInfo(
        'Sync settings are incomplete',
        'Check the WebDAV address, username and password in sync settings, then test the connection.',
      );
    }
    if (text.contains('no data file found')) {
      return const AppErrorInfo(
        'No cloud backup found',
        'Check the WebDAV folder address, or upload a backup from the device that has your data first.',
      );
    }
    if (text.contains('update checksum') ||
        text.contains('update download is incomplete') ||
        text.contains('update size mismatch') ||
        text.contains('unexpected update file')) {
      return const AppErrorInfo(
        'The update download could not be verified',
        'Download the update again. If verification still fails, download the APK from the app release page.',
      );
    }
    if (forSearch && (status == 404 || status == 400 || status == 422)) {
      return _searchFailed;
    }
    if (status == 400 || status == 422) {
      return const AppErrorInfo(
        'The website could not process this request',
        'Check your input and try again. If this persists, update the source.',
      );
    }
    if (status == 401 ||
        text.contains('not logged in') ||
        text.contains('login required') ||
        text.contains('请先登录') ||
        text.contains('login expired') ||
        text == 'not login') {
      if (forSearch) {
        return const AppErrorInfo(
          'Sign-in required',
          'Sign in to this source and search again.',
        );
      }
      return const AppErrorInfo(
        'Sign-in required',
        'Your sign-in may have expired. Sign in again; for WebDAV, check the saved username and password.',
      );
    }
    if (status == 402 ||
        text.contains('设备风控') ||
        text.contains('device blocked')) {
      return const AppErrorInfo(
        'Access restricted by the website',
        'The website has restricted access to this content. Open the website to check your sign-in, reading allowance and access rights, then try again.',
      );
    }
    if (status == 403) {
      return const AppErrorInfo(
        'The website refused access',
        'Check whether this content opens on the website. Complete any verification or sign-in there, and check your network settings.',
      );
    }
    if (status == 210) {
      final wait = RegExp(
        r'CopyManga HTTP 210 retry-after=(\d+)',
      ).firstMatch(raw);
      final seconds = int.tryParse(wait?.group(1) ?? '');
      if (seconds != null && seconds > 0 && seconds <= 86400) {
        return AppErrorInfo(
          'Too many requests',
          'Copy Manga is limiting detail requests. Try again in @seconds seconds.',
          retrySeconds: seconds,
        );
      }
      return const AppErrorInfo(
        'The source temporarily refused the request',
        'Wait a while before trying again. If this continues, check the source website for access restrictions and update the source.',
      );
    }
    if (status == 429 || text.contains('too many requests')) {
      return const AppErrorInfo(
        'Too many requests',
        'The website is limiting requests. Wait a while before trying again; repeated refreshes may extend the wait.',
      );
    }
    if (status == 404) {
      return const AppErrorInfo(
        'Content could not be found',
        'The page may have moved or been removed. Refresh the comic details or update the source; for WebDAV, check the folder address.',
      );
    }
    if (status != null && status >= 500) {
      return const AppErrorInfo(
        'The website is temporarily unavailable',
        'Try again later. If the problem continues, check whether the website is available in your browser.',
      );
    }
    if (text.contains('certificate') ||
        text.contains('handshakeexception') ||
        text.contains('tls handshake')) {
      return const AppErrorInfo(
        'Secure connection failed',
        'Check the device date and network or proxy settings, then try again.',
      );
    }
    if (text.contains('timeout') ||
        text.contains('timed out') ||
        status == 408 ||
        text.contains('超时')) {
      return const AppErrorInfo(
        'Connection timed out',
        'Check your connection and try again in a moment.',
        canAutoRetry: true,
      );
    }
    if (text.contains('socketexception') ||
        text.contains('network is unreachable') ||
        text.contains('network unavailable') ||
        text.contains('unknownhostexception') ||
        text.contains('connectexception') ||
        text.contains('unable to resolve host') ||
        text.contains('connection error') ||
        text.contains('connection reset') ||
        text.contains('failed host lookup') ||
        text.contains('connection refused')) {
      return const AppErrorInfo(
        'Could not connect',
        'Check your internet connection and proxy settings, then try again.',
        canAutoRetry: true,
      );
    }
    if (text.contains('filesystemexception') ||
        text.contains('no such file') ||
        text.contains('pathnotfound')) {
      return const AppErrorInfo(
        'Could not access the file',
        'The file may have moved or become unavailable. Check its location and storage permissions, then select it again.',
      );
    }
    if (text.contains('invalid image data') ||
        text.contains('imagecodec') ||
        text.contains('failed to decode image')) {
      return const AppErrorInfo(
        'This image could not be displayed',
        'Reload the page. If it still fails, clear the image cache and try again.',
      );
    }
    if (text.contains('source not found') ||
        text.contains('source is no longer available') ||
        text.contains('source is disabled')) {
      return const AppErrorInfo(
        'Comic source unavailable',
        'Check that the source is installed and enabled in Comic sources.',
      );
    }
    if (text.contains('typeerror') ||
        text.contains('unexpected token') ||
        text.contains('empty response') ||
        text.contains('<!doctype html') ||
        text.contains('<html') ||
        text.contains('referenceerror') ||
        text.contains('syntaxerror') ||
        text.contains('cannot read property') ||
        text.contains('is not a subtype') ||
        text.contains('invalid data')) {
      return const AppErrorInfo(
        'The source could not read the website data',
        'Update the comic source and try again. If it still fails, send the diagnostic log to the source maintainer.',
      );
    }
    if (text.contains('formatexception') ||
        text.contains('invalid archive') ||
        text.contains('invalid zip')) {
      return const AppErrorInfo(
        'The data could not be read',
        'The file or website response is incomplete or has an unexpected format. Try downloading it again, or update the source if it came from a comic website.',
      );
    }
    if (text.contains('downloaded images are incomplete') ||
        text.contains('downloaded chapters are incomplete') ||
        text.contains('no chapters to download') ||
        text.contains('image list is') ||
        text.contains('no image list')) {
      return const AppErrorInfo(
        'Some comic pages could not be downloaded',
        'Retry the download. If the pages still fail, check access to this chapter on the source website.',
      );
    }
    if (text.contains('cancelled') || text.contains('canceled')) {
      return const AppErrorInfo(
        'Operation cancelled',
        'You can start it again when ready.',
      );
    }
    if (forSearch) {
      return _searchFailed;
    }
    return const AppErrorInfo(
      'Operation could not be completed',
      'Try again. If this keeps happening, reopen the app and check for updates.',
    );
  }
}
