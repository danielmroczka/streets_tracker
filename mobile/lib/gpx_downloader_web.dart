import 'dart:js_interop';
import 'dart:typed_data';

@JS('window.open')
external void _windowOpen(String url, String target);

@JS('Blob')
extension type _JSBlob._(JSObject _) implements JSObject {
  external factory _JSBlob(JSArray<JSAny> blobParts, _JSBlobOptions options);
}

extension type _JSBlobOptions._(JSObject _) implements JSObject {
  external factory _JSBlobOptions({String type});
}

@JS('URL.createObjectURL')
external String _createObjectURL(_JSBlob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectURL(String url);

@JS('document.createElement')
external _JSAnchorElement _createElement(String tagName);

extension type _JSAnchorElement._(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external void click();
}

void downloadGpxUrl(String url) {
  _windowOpen(url, '_self');
}

Future<String?> downloadGpxBytes(Uint8List bytes, String filename) async {
  final blob = _JSBlob(
    <JSAny>[bytes.toJS].toJS,
    _JSBlobOptions(type: 'application/gpx+xml'),
  );
  final objectUrl = _createObjectURL(blob);
  final anchor = _createElement('a')
    ..href = objectUrl
    ..download = filename;
  anchor.click();
  _revokeObjectURL(objectUrl);
  return filename;
}
