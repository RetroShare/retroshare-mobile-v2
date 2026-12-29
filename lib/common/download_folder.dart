import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:retroshare_api_wrapper/retroshare.dart';

/// Where finished downloads are stored on Android.
///
/// The core's default is a folder inside the app's private storage, which no
/// file manager can open. New downloads go to Download/RetroShare instead.
/// Files that are already in the private folder stay there.
class DownloadFolder {
  static const _channel = MethodChannel(RETROSHARE_CHANNEL_NAME);
  static const _folderName = 'RetroShare';

  /// DIR_FLAGS_ANONYMOUS_DOWNLOAD, which the core also uses when it shares its
  /// own download folder.
  static const _shareFlags = 0x80;

  /// How the public folder is shown to the user.
  static const displayName = 'Download/$_folderName';

  static String? _publicPath;
  static String _privatePath = '';

  /// The core's private download folder, for files the user did not ask to
  /// save, such as voice messages. Empty (the core's default) when unknown.
  static String get privatePath => _privatePath;

  static bool isPrivate(String path) => path.startsWith('/data/');

  static bool isPublic(String path) {
    final folder = _publicPath;
    return folder != null && path.startsWith('$folder/');
  }

  /// Points the core of the logged in location at the public folder.
  static Future<void> apply(AuthToken token) async {
    _privatePath = '';
    if (!Platform.isAndroid) return;
    try {
      final folder = await _writableFolder();
      if (folder != null) await configureCore(token, folder);
    } catch (error) {
      // Downloads still work in the private folder.
      debugPrint('Unable to change the download folder: $error');
    }
  }

  @visibleForTesting
  static Future<void> configureCore(AuthToken token, String folder) async {
    final current = (await rsApiCall(
      '/rsFiles/getDownloadDirectory',
      authToken: token,
    ))['retval'] as String;
    final shared = ((await rsApiCall(
      '/rsFiles/getSharedDirectories',
      authToken: token,
    ))['dirs'] as List)
        .map((dir) => (dir as Map)['filename'] as String)
        .toList();

    _privatePath = [current, ...shared].firstWhere(
      (path) => isPrivate(path) && path.endsWith('/Downloads'),
      orElse: () => '',
    );

    // After a restart the core only finds finished files in shared folders,
    // so without this the chat would offer to download them again.
    if (!shared.contains(folder)) {
      final added = await rsApiCall(
        '/rsFiles/addSharedDirectory',
        authToken: token,
        params: {
          'dir': {
            'filename': folder,
            'virtualname': '',
            'shareflags': _shareFlags,
            'parent_groups': <String>[],
          },
        },
      );
      if (added['retval'] != true) return;
    }

    if (isPrivate(current)) {
      await rsApiCall(
        '/rsFiles/setDownloadDirectory',
        authToken: token,
        params: {'path': folder},
      );
    }
  }

  /// Copies a file from private storage to the public folder and returns the
  /// new path. The original is kept because the chat still refers to it.
  static Future<String> copyToPublic(String path, String name) async {
    final folder = await _writableFolder();
    if (folder == null) {
      throw const FileSystemException('No access to $displayName');
    }
    return copyInto(folder, path, name);
  }

  @visibleForTesting
  static Future<String> copyInto(
    String folder,
    String path,
    String name,
  ) async {
    final safeName = safeFileName(name);
    final dot = safeName.lastIndexOf('.');
    final base = dot > 0 ? safeName.substring(0, dot) : safeName;
    final extension = dot > 0 ? safeName.substring(dot) : '';

    for (var number = 0;; number++) {
      final suffix = number == 0 ? '' : ' ($number)';
      final target = File('$folder/$base$suffix$extension');
      try {
        await target.create(exclusive: true);
      } on FileSystemException {
        // The name is taken, possibly by a file this app may not see.
        if (number >= 50) rethrow;
        continue;
      }
      try {
        await File(path).copy(target.path);
        return target.path;
      } catch (_) {
        await target.delete();
        rethrow;
      }
    }
  }

  /// Replaces characters that Android refuses in names on shared storage.
  static String safeFileName(String name) {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
    return safe.isEmpty || safe == '.' || safe == '..' ? 'file' : safe;
  }

  /// The core reports either the folder or the full path of a file, and it
  /// renames a file whose name was already taken.
  static String resolveFilePath(String path, List<String> names) {
    if (path.isEmpty ||
        names.any(path.endsWith) ||
        FileSystemEntity.isFileSync(path)) {
      return path;
    }
    if (path.endsWith('/') || path.endsWith(r'\')) return '$path${names.first}';
    final separator = path.contains(r'\') ? r'\' : '/';
    return '$path$separator${names.first}';
  }

  static Future<String?> _writableFolder() async {
    final downloads = await _channel.invokeMethod<String>('getDownloadsPath');
    if (downloads == null) return null;
    final folder = '$downloads/$_folderName';
    // Android 11 and later need no permission for this. Android 9 and 10 do.
    if (!await _canWrite(folder)) {
      await Permission.storage.request();
      if (!await _canWrite(folder)) return null;
    }
    return _publicPath = folder;
  }

  static Future<bool> _canWrite(String folder) async {
    try {
      await Directory(folder).create(recursive: true);
      final probe = File(
        '$folder/.write_test_${DateTime.now().microsecondsSinceEpoch}',
      );
      await probe.writeAsString('');
      await probe.delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }
}
