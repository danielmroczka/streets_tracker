import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';

@JS('window.addEventListener')
external void _addWindowListener(String type, JSFunction listener);

@JS('window.removeEventListener')
external void _removeWindowListener(String type, JSFunction listener);

extension type _DragEvent(JSObject _) implements JSObject {
  external void preventDefault();
  external _DataTransfer? get dataTransfer;
  external num get clientX;
  external num get clientY;
}

extension type _DataTransfer(JSObject _) implements JSObject {
  external _FileList? get files;
}

extension type _FileList(JSObject _) implements JSObject {
  external int get length;
  external _WebFile? item(int index);
}

extension type _WebFile(JSObject _) implements JSObject {
  external String get name;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

VoidCallback registerWebFileDrop({
  required ValueChanged<bool> onDraggingChanged,
  required ValueChanged<List<({String name, Uint8List bytes})>> onFilesDropped,
}) {
  final onDragOver = ((_DragEvent event) {
    event.preventDefault();
    onDraggingChanged(true);
  }).toJS;

  final onDragLeave = ((_DragEvent event) {
    if (event.clientX <= 0 || event.clientY <= 0) {
      onDraggingChanged(false);
    }
  }).toJS;

  final onDrop = ((_DragEvent event) {
    event.preventDefault();
    onDraggingChanged(false);
    final fileList = event.dataTransfer?.files;
    if (fileList == null || fileList.length == 0) return;

    unawaited(() async {
      final collected = <({String name, Uint8List bytes})>[];
      for (int i = 0; i < fileList.length; i++) {
        final f = fileList.item(i);
        if (f == null) continue;
        final lower = f.name.toLowerCase();
        if (!lower.endsWith('.gpx') &&
            !lower.endsWith('.tcx') &&
            !lower.endsWith('.fit') &&
            !lower.endsWith('.zip') &&
            !lower.endsWith('.gz')) {
          continue;
        }
        final buf = await f.arrayBuffer().toDart;
        collected.add((name: f.name, bytes: buf.toDart.asUint8List()));
      }
      if (collected.isNotEmpty) {
        onFilesDropped(collected);
      }
    }());
  }).toJS;

  _addWindowListener('dragover', onDragOver);
  _addWindowListener('dragleave', onDragLeave);
  _addWindowListener('drop', onDrop);

  return () {
    _removeWindowListener('dragover', onDragOver);
    _removeWindowListener('dragleave', onDragLeave);
    _removeWindowListener('drop', onDrop);
  };
}
