import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'router.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Routes.init(
    observers: [LogNavigatorObserver()],
    updateLocation: true,
  );
  runApp(const ExampleApp());
}