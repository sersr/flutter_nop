import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

typedef Cs = AlChangeScope;
typedef Al = AlChangeScope;

typedef AV<T> = AutoValueNotifier<T>;

mixin _ChangeMixin {
  final _listenables = <Listenable>{};

  bool get enabled;

  void addListenerItem(Listenable listenable) {
    if (!enabled) return;
    if (_listenables.contains(listenable)) return;
    _listenables.add(listenable);
    listenable.addListener(markDirty);
  }

  void markDirty();

  void removeListenerItem(Listenable listenable) {
    listenable.removeListener(markDirty);
  }

  void clear() {
    _listenables.forEach(removeListenerItem);
    _listenables.clear();
  }

  T runScope<T>(T Function() builder) {
    return runZoned(builder, zoneValues: {_ChangeMixin: this});
  }

  static void startListen(Listenable listenable) {
    final state = Zone.current[_ChangeMixin] as _ChangeMixin?;
    if (state != null) {
      state.addListenerItem(listenable);
    }
  }
}

final class AlScope<T> extends ValueListenable<T>
    with ChangeNotifier, _ChangeMixin {
  AlScope.val(this.builder);

  AlScopeManager? _manager;

  set manager(AlScopeManager manager) {
    if (!enabled) return;
    if (_manager == manager) return;
    _manager?._unmountScope(this);
    _manager = manager;
    manager._mountScope(this);
  }

  var _isDirty = true;
  @override
  void markDirty() {
    if (_closed) return;
    if (_isDirty) return;
    _isDirty = true;

    if (!hasListeners) {
      _value = null;
      return;
    }

    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(_scheduleTask);
  }

  var _scheduled = false;
  void _scheduleTask() {
    _scheduled = false;
    if (!_isDirty) return;
    _isDirty = false;

    if (!enabled) return;
    _value = runScope<T>(builder);
    notifyListeners();
  }

  final T Function() builder;

  T? _value;
  @override
  T get value {
    autoListen();
    if (_value case T v when !_isDirty) {
      return v;
    }

    _isDirty = false;
    return _value = runScope<T>(builder);
  }

  var _closed = false;
  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  @override
  bool get enabled => !_closed && _manager?._disposed != true;
}

final class AlScopeAsync<T> extends ValueListenable<T?>
    with ChangeNotifier, _ChangeMixin {
  AlScopeAsync.val(
    this.builder, {
    this.retryDuration = const Duration(seconds: 30),
  }) : assert(retryDuration >= .zero);

  final Duration retryDuration;
  AlScopeManager? _manager;

  set manager(AlScopeManager manager) {
    if (!enabled) return;
    if (_manager == manager) return;
    _manager?._unmountScope(this);
    _manager = manager;
    manager._mountScope(this);
  }

  var _isDirty = true;
  @override
  void markDirty() {
    if (_closed) return;
    if (_isDirty) return;
    _isDirty = true;
    _nextTimer?.cancel();
    _nextTimer = null;
    _isError = false;

    if (!hasListeners) {
      return;
    }
    _scheduleTask();
  }

  var _isError = false;

  void _setError() {
    _isError = true;
    _errorFuture();
  }

  Completer<T>? _errorCompleter;

  Future<T>? _errorFuture() {
    if (!_isError) return null;
    if (!enabled) return null;

    final timer = _nextTimer;
    if (timer == null || !timer.isActive) {
      _nextTimer?.cancel();
      _nextTimer = Timer(retryDuration, _runTask);
    }

    if (_errorCompleter case var c?) {
      return c.future;
    }
    final c = _errorCompleter = Completer<T>();
    return c.future;
  }

  void _completeValue(T v) {
    if (_errorCompleter case var c? when !c.isCompleted) {
      c.complete(v);
    }

    _errorCompleter = null;
  }

  void _completeError(Object e, StackTrace s) {
    if (_errorCompleter case var c? when !c.isCompleted) {
      c.completeError(e, s);
    }

    _errorCompleter = null;
  }

  Timer? _nextTimer;
  void _scheduleTask() {
    if (!_isDirty) return;
    if (_scheduled) return;
    _scheduled = true;

    if (_isError) {
      _errorFuture();
      return;
    }

    _nextTimer?.cancel();
    scheduleMicrotask(_runTask);
  }

  var _scheduled = false;
  void _runTask() async {
    _scheduled = false;
    if (!_isDirty) return;

    if (!enabled) return;
    final local = _newKey();
    _isError = false;
    _isDirty = false;
    try {
      final value = await runScope<Future<T>>(builder);
      if (local == _key) {
        _value = value;
        _isDirty = false;
      }
      _completeValue(_value ?? value);
      notifyListeners();
    } catch (e, s) {
      if (local == _key) {
        _setError();
        _isDirty = true;
      }
      _completeError(e, s);
    }
  }

  final Future<T> Function() builder;

  T? _value;

  @override
  T? get value {
    autoListen();
    if (_value case T v when !_isDirty) {
      return v;
    }

    if (!_scheduled && _isDirty) {
      _scheduleTask();
    }

    return _value;
  }

  var _key = 0;

  Object _newKey() {
    _key += 1;
    return _key;
  }

  Future<T>? _valueAsyncSingle;

  Future<T> get valueAsync {
    autoListen();
    if (_value case T v when !_isDirty) {
      return Future.syncValue(v);
    }

    if (_valueAsyncSingle case var v?) {
      return v;
    }

    if (_errorFuture() case var v?) {
      return v;
    }

    _isError = false;
    _isDirty = false;
    final local = _newKey();

    return _valueAsyncSingle = runScope<Future<T>>(builder)
      ..then((v) {
        _valueAsyncSingle = null;
        if (local == _key) {
          _value = v;
          _isDirty = false;
          _completeValue(v);
        }
      })
      ..catchError((e, s) {
        if (local == _key) {
          _setError();
          _isDirty = true;
        }
      });
  }

  var _closed = false;
  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  @override
  bool get enabled => !_closed && _manager?._disposed != true;
}

mixin AlScopeManager {
  final _scopes = <ChangeNotifier>[];
  void _unmountScope(ChangeNotifier alScope) {
    _scopes.remove(alScope);
  }

  void _mountScope(ChangeNotifier alScope) {
    if (_scopes.contains(alScope)) return;
    _scopes.add(alScope);
  }

  void closeScope() {
    for (var scope in _scopes) {
      scope.dispose();
    }
    _scopes.clear();
  }

  var _disposed = false;
  void disposeScope() {
    _disposed = true;
    closeScope();
  }
}

extension type AutoValueNotifier<T>(ValueNotifier<T> target)
    implements ValueNotifier<T> {
  factory AutoValueNotifier.val(T v) => .new(.new(v));

  T get value {
    final v = target.value;
    if (v case ValueNotifier v) {
      v.autoListen();
    } else {
      target.autoListen();
    }
    return v;
  }

  void refresh() {
    // ignore: invalid_use_of_visible_for_testing_member,invalid_use_of_protected_member
    notifyListeners();
  }
}

extension type AutoValueListenable<T>(ValueListenable<T> target)
    implements ValueListenable<T> {
  T get value {
    target.autoListen();
    return target.value;
  }
}

extension AutoListenableExt on Listenable {
  void autoListen() {
    _ChangeMixin.startListen(this);
  }
}

class AlChangeScope extends Widget {
  const new(Widget Function() this.builder, {super.key});
  const new context(
    Widget Function(BuildContext context) this.builder, {
    super.key,
  });
  const new dynamic(Widget Function(dynamic context) this.builder, {super.key});
  final Function builder;

  @override
  Element createElement() => AlChangeScopeElement(this);
}

class AlChangeScopeElement extends ComponentElement with _ChangeMixin {
  new(AlChangeScope super.widget);

  @override
  AlChangeScope get widget => (super.widget as AlChangeScope);

  Function get builder => widget.builder;

  T buildWith<T>(BuildContext context) {
    switch (builder) {
      case T Function(dynamic context) builder:
        return runScope(() => builder(context));
      case T Function(BuildContext context) builder:
        return runScope(() => builder(context));
    }

    assert(builder is Widget Function());
    return runScope<T>(builder as T Function());
  }

  @override
  Widget build() {
    return buildWith(this);
  }

  @override
  void markDirty() {
    markNeedsBuild();
  }

  @override
  void update(covariant Widget newWidget) {
    clear();
    super.update(newWidget);
    rebuild(force: true);
  }

  @override
  void unmount() {
    clear();
    super.unmount();
  }

  @override
  bool get enabled => mounted;
}

abstract class AlStatefulWidget extends StatefulWidget {
  const new({super.key});

  @override
  AlStatefulElement createElement() => .new(this);
}

class AlStatefulElement extends StatefulElement with _ChangeMixin {
  new(AlStatefulWidget super.widget);
  @override
  Widget build() => runScope(super.build);

  @override
  bool get enabled => mounted;

  @override
  void markDirty() {
    markNeedsBuild();
  }
}
