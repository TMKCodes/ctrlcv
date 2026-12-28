import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/store.dart';
import 'models/app_model.dart';
import 'models/desktop_model.dart';
import 'models/phone_model.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await Store.open(await getApplicationSupportDirectory());
  final AppModel model;
  if (Platform.isAndroid) {
    model = await PhoneModel.start(store);
  } else {
    final downloads =
        await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    model = await DesktopModel.start(
      store,
      Directory(p.join(downloads.path, 'ctrlcv')),
    );
  }
  runApp(CtrlCvApp(model: model));
}

class CtrlCvApp extends StatelessWidget {
  const CtrlCvApp({super.key, required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'ctrlcv',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    home: HomePage(model: model),
  );
}
