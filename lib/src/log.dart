import 'package:flutter/foundation.dart';
import 'package:nop/nop.dart';

final nopLog = Logger()
  ..logPathFn = ((path) => path)
  ..minLevel = kDebugMode ? .debug : .error
  ..lines = 20;

bool noplogEnabled = true;
