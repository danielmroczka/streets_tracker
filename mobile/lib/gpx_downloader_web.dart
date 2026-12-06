import 'dart:js_interop';

@JS('window.open')
external void _windowOpen(String url, String target);

void downloadGpxUrl(String url) {
  _windowOpen(url, '_self');
}
