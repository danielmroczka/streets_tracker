import 'dart:io' show Directory, File, Platform, Process;
import 'package:flutter/services.dart';

const MethodChannel _launcherChannel = MethodChannel('com.streetstracker/launcher');

Future<void> downloadGpxUrl(String url) async {
  if (Platform.isAndroid) {
    await _launcherChannel.invokeMethod<bool>('openUrl', {'url': url});
    return;
  }
  if (Platform.isWindows) {
    await Process.run('cmd', ['/c', 'start', '', url]);
    return;
  }
  if (Platform.isMacOS) {
    await Process.run('open', [url]);
    return;
  }
  if (Platform.isLinux) {
    await Process.run('xdg-open', [url]);
    return;
  }
}

Future<String?> downloadGpxBytes(Uint8List bytes, String filename) async {
  final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}$filename');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
