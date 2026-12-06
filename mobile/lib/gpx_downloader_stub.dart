import 'package:flutter/services.dart';

void downloadGpxUrl(String url) {
  Clipboard.setData(ClipboardData(text: url));
}
