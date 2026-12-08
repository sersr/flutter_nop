import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

part 'provider.dart';
part 'route_node.dart';

typedef Cs = NotifyScope;
typedef Ns = NotifyScope;

typedef AV<T> = AutoValueNotifier<T>;

mixin _NotifierMixin {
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

  ProviderOwner? get providerOwner => null;

  T runScope<T>(T Function() builder) {
    return runZoned(builder, zoneValues: {_NotifierMixin: this});
  }

  static void startListen(Listenable listenable) {
    final state = Zone.current[_NotifierMixin] as _NotifierMixin?;
    if (state != null) {
      state.addListenerItem(listenable);
    }
  }
}

final class AlScope<T> extends ValueListenable<T>
    with ChangeNotifier, _NotifierMixin {
  AlScope.val(this.builder, this.manager) {
    manager._mountScope(this);
  }

  @override
  ProviderOwner? get providerOwner {
    if (manager case ProviderOwner owner) {
      return owner;
    }
    return null;
  }

  final AlScopeManager manager;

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
    manager._unmountScope(this);
    super.dispose();
  }

  @override
  bool get enabled => !_closed && manager._disposed != true;
}

final class AlScopeAsync<T> extends ValueListenable<T?>
    with ChangeNotifier, _NotifierMixin {
  AlScopeAsync.val(
    this.builder,
    this.manager, {
    this.retryDuration = const Duration(seconds: 30),
  }) : assert(retryDuration >= .zero) {
    manager._mountScope(this);
  }

  final Duration retryDuration;

  @override
  ProviderOwner? get providerOwner {
    if (manager case ProviderOwner owner) {
      return owner;
    }
    return null;
  }

  final AlScopeManager manager;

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
    manager._unmountScope(this);
    super.dispose();
  }

  @override
  bool get enabled => !_closed && manager._disposed != true;
}

mixin class AlScopeManager {
  static final global = AlScopeManager();
  static final zero = AlScopeManager();

  final _scopes = <ChangeNotifier>[];
  void _unmountScope(ChangeNotifier alScope) {
    _scopes.remove(alScope);
  }

  void _mountScope(ChangeNotifier alScope) {
    if (identical(this, zero)) return;
    if (_scopes.contains(alScope)) return;
    _scopes.add(alScope);
  }

  void closeScope() {
    final scopes = List.of(_scopes);
    _scopes.clear();

    for (var scope in scopes) {
      scope.dispose();
    }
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
    _NotifierMixin.startListen(this);
  }
}

typedef ProviderCallback = Widget Function(
  BuildContext context,
  ProviderOwner owner,
);

class NotifyScope extends Widget {
  const new(Widget Function() this.builder, {super.key, this.debugLabel});
  const new context(WidgetBuilder this.builder, {super.key, this.debugLabel});

  const new provider(
    ProviderCallback this.builder, {
    super.key,
    this.debugLabel,
  });
  final Function builder;
  final String? debugLabel;

  @override
  Element createElement() => AlChangeScopeElement(this);
}

class AlChangeScopeElement extends ComponentElement
    with _NotifierMixin, _ElementMixin {
  new(NotifyScope super.widget);

  @override
  NotifyScope get widget => (super.widget as NotifyScope);

  @override
  bool get ownerEnabled => builder is ProviderCallback;

  Function get builder => widget.builder;

  String? get debugLabel => widget.debugLabel;

  Widget buildWith(BuildContext context) {
    switch (builder) {
      case WidgetBuilder builder:
        return runScope(() => builder(context));
      case ProviderCallback builder:
        return runScope(() => builder(context, providerOwner));
    }

    assert(builder is Widget Function());
    return runScope(builder as Widget Function());
  }

  @override
  Widget build() {
    return buildWith(this);
  }

  @override
  void update(covariant Widget newWidget) {
    super.update(newWidget);
    rebuild(force: true);
  }

  @override
  bool get enabled => mounted;
}

mixin _ElementMixin on Element, _NotifierMixin {
  @override
  late final ProviderOwner providerOwner = .new(markDirty);
  bool get ownerEnabled => false;

  @override
  void markDirty() {
    markNeedsBuild();
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    if (ownerEnabled) providerOwner._init(this);
  }

  @override
  void performRebuild() {
    clear();
    super.performRebuild();
  }

  @override
  void unmount() {
    if (ownerEnabled) providerOwner._close();
    clear();
    super.unmount();
  }
}

abstract class AlStatefulWidget extends StatefulWidget {
  const new({super.key});

  @override
  AlStatefulElement createElement() => .new(this);
}

class AlStatefulElement extends StatefulElement
    with _NotifierMixin, _ElementMixin {
  new(AlStatefulWidget super.widget);

  @override
  bool get ownerEnabled => true;

  @override
  Widget build() => runScope(super.build);

  @override
  bool get enabled => mounted;
}
