import 'package:flutter_nop/flutter_nop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import 'app_log.dart';
import 'router.dart';

/// Global state shared across pages: switching it rebuilds the whole app.
final darkMode = false.val;

var c = 0;

/// Derived node: recomputes whenever the log list changes.
final logCount = ((Ref ref) {
  Log.w('${c++}');
  return appLogs.watchRef(ref).length;
}).val;

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return (context, ref) {
      final dark = darkMode.watchRef(ref);
      return MaterialApp.router(
        title: 'flutter_nop example',
        debugShowCheckedModeBanner: false,
        restorationScopeId: 'root',
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        theme: ThemeData(colorSchemeSeed: Colors.indigo),
        darkTheme: ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.dark,
        ),
        routerConfig: appRouter,
        builder: (context, child) {
          return LogOverlay(child: child ?? const SizedBox.shrink());
        },
      );
    }.ns;
  }
}
