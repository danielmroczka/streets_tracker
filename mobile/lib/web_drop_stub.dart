import 'package:flutter/foundation.dart';

VoidCallback registerWebFileDrop({
  required ValueChanged<bool> onDraggingChanged,
  required ValueChanged<List<({String name, Uint8List bytes})>> onFilesDropped,
}) {
  return () {};
}
