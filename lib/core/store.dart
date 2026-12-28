import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Small JSON settings file in the app's private data folder.
class Store {
  Store._(this._file, this._data);

  static Future<Store> open(Directory dir) async {
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'ctrlcv.json'));
    var data = <String, dynamic>{};
    if (await file.exists()) {
      try {
        data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      } on FormatException {
        await file.rename('${file.path}.broken');
      }
    }
    return Store._(file, data);
  }

  final File _file;
  final Map<String, dynamic> _data;

  Object? operator [](String key) => _data[key];

  void operator []=(String key, Object? value) {
    _data[key] = value;
    // Written in one step so a crash cannot leave half a file behind.
    File('${_file.path}.tmp')
      ..writeAsStringSync(jsonEncode(_data), flush: true)
      ..renameSync(_file.path);
  }
}
