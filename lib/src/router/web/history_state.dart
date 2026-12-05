import 'history_state_stub.dart'
    if (dart.library.js_interop) 'history_state_web.dart'
    as web;

Object? get historyState => web.historyState;
