import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../../flutter_nop.dart';
import '../router/router.dart';

part 'provider.dart';
part 'ref.dart';
part 'route_node.dart';

// part 'provider_scope.dart';

/// Reactive state + dependency graph for Flutter, built on [ValueNotifier].
///
/// Three pieces work together:
///
/// * notifiers — [ValueListenableRef] / [AList] / [AMap] wrap a value and
///   register themselves with whoever is building at the moment;
/// * scopes — [NotifyScope] (`.cs`) runs its builder inside a zone, so every
///   notifier read there becomes a listener that triggers a rebuild;
/// * providers — [InstanceCreator] lazily builds and caches an object, keeps the
///   dependency edges recorded while building, and disposes it once nothing
///   strong reads it anymore.
///
/// See `doc/change_notifier.md` for the full guide and examples.

typedef Ns = NotifyScope;

typedef AV<T> = ValueNotifierRef<T>;

typedef VNR<T> = ValueListenableRef<T>;

mixin NotifierRefMixin on RefListenerMixin {
  late final ProviderRef _childRef = ._inner(onChanged: markDirty);

  /// dirct
  void markDirty() {
    markNeedsRecreate();
  }

  void notifyListeners() {
    markNeedsRecreate();
  }

  void dispose() {
    _closed = true;
    _childRef.dispose();
  }

  @override
  void handleRefresh() {}

  var _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  bool refIsValid(Ref ref) {
    return !identical(ref, _childRef);
  }

  bool get notifierCanClose => _closed || (hasNoDependents);
  @override
  void onDependentsChanged() {}

  @override
  void onNoDependents() {}

  @override
  void onTempRead() {}
}

mixin NotifierScopeRefMixin<T> on RefListenerMixin, NotifierRefMixin {
  Duration get retryDuration;

  var _isDirty = true;

  @override
  void markDirty() {
    if (_closed) return;
    if (_isDirty) return;
    _isDirty = true;
    _nextTimer?.cancel();
    _nextTimer = null;
    _isError = false;

    if (!_childRef.hasProviders) {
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
  Object? _error;

  Future<T>? _errorFuture() {
    if (!_isError) return null;
    if (isClosed) return null;

    final timer = _nextTimer;
    if (timer == null || !timer.isActive) {
      _nextTimer?.cancel();
      _nextTimer = Timer(retryDuration, _runTask);
    }

    if (_errorCompleter case var c?) {
      return c.future;
    }
    final c = _errorCompleter = Completer<T>.sync();
    return c.future;
  }

  void _completeValue(T v) {
    if (_errorCompleter case var c? when !c.isCompleted) {
      c.complete(v);
    }
    _error = null;
    _errorCompleter = null;
  }

  void _completeError(Object e, StackTrace s) {
    if (_errorCompleter case var c? when !c.isCompleted) {
      c.completeError(e, s);
      _error = e;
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

  var _key = 0;

  Object _newKey() {
    _key += 1;
    return _key;
  }

  var _scheduled = false;
  void _runTask() async {
    _scheduled = false;
    if (!_isDirty) return;

    if (isClosed) return;
    createValue();
  }

  void createValue() async {
    final local = _newKey();
    _isError = false;
    _isDirty = false;
    try {
      final valueOrAsync = run();
      assert(valueOrAsync is Future<T> || valueOrAsync is T, T);

      T? value;
      if (value case Future<T> v) {
        value = await v;
      } else if (valueOrAsync case T v) {
        value = v;
      }

      if (local == _key) {
        _value = value;
        _error = null;
        _isDirty = false;
      }
      _completeValue(_value ?? value as T);
      notifyListeners();
    } catch (e, s) {
      if (local == _key) {
        _setError();
        _isDirty = true;
      }
      _completeError(e, s);
    }
  }

  T? get value {
    if (_value case T v when !_isDirty) {
      return v;
    }

    if (!_scheduled && _isDirty) {
      _scheduleTask();
    }

    return _value;
  }

  T? watch(BuildContext context) {
    assert(context.mounted && context is Element, Log.w(context));
    _childRef.attach(context, this);
    return value;
  }

  T? hold(Ref ref) {
    mount(ref);
    return value;
  }

  T? _value;

  dynamic run();
}

class NotifierRefAsync<T>
    with RefListenerMixin, NotifierRefMixin, NotifierScopeRefMixin<T> {
  new(this.builder, {this.retryDuration = const .new(seconds: 5)});

  final Future<T> Function(Ref ref) builder;

  @override
  final Duration retryDuration;

  Future<T>? _valueAsyncSingle;

  Future<T> get valueAsync {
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

    return _valueAsyncSingle = run()
      ..then((v) {
        _valueAsyncSingle = null;
        if (local == _key) {
          _value = v;
          _error = null;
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

  @override
  Future<T> run() {
    return builder(_childRef);
  }
}

class NotifierRef<T>
    with RefListenerMixin, NotifierRefMixin, NotifierScopeRefMixin<T> {
  new(this.builder, {this.retryDuration = const .new(seconds: 5)});

  final T Function(Ref ref) builder;
  @override
  final Duration retryDuration;

  @override
  T get value {
    final v = super.value;
    if (_error case var error?) {
      throw error;
    }

    return v as T;
  }

  @override
  T watch(BuildContext context) {
    return super.watch(context) as T;
  }

  @override
  T hold(Ref ref) {
    mount(ref);
    return value;
  }

  @override
  T run() {
    return builder(_childRef);
  }
}

class ValueListenableRef<T>
    with RefListenerMixin, ValueListanableRefMixin<T>, NotifierRefMixin {
  new _(this._parent) {
    _listen();
  }

  factory ValueListenableRef(ValueListenable<T> parent) {
    if (parent case ValueNotifier<T> parent) {
      return ValueNotifierRefDelegate(parent);
    }
    return ._(parent);
  }

  void _listen() {
    try {
      _parent.addListener(notifyListeners);
    } catch (e) {
      if (noplogEnabled) {
        nopLog.w(e);
      }
    }
  }

  final ValueListenable<T> _parent;
  void refresh() {
    notifyListeners();
  }

  @override
  T get value => _parent.value;

  @override
  set value(T v) {
    if (_parent case ValueNotifier<T> n) {
      n.value = v;
    }
  }

  @override
  T watch(BuildContext context) {
    _childRef.attach(context, this);
    return _parent.value;
  }

  @override
  void dispose() {
    _parent.removeListener(notifyListeners);
    super.dispose();
  }
}

class ValueNotifierRefDelegate<T> extends ValueListenableRef<T> {
  new(ValueNotifier<T> super.parent) : super._();

  ValueNotifier<T> get parent => _parent as ValueNotifier<T>;

  @override
  set value(T v) {
    parent.value = v;
  }
}

mixin ValueListanableRefMixin<T> on RefListenerMixin {
  T get value;
  set value(T v) {}

  T hold(Ref ref) {
    mount(ref);
    return value;
  }

  T watch(BuildContext context);
}

class ValueNotifierRef<T extends Object?>
    with RefListenerMixin, ValueListanableRefMixin<T>, NotifierRefMixin {
  new(this._value);

  T _value;
  @override
  T get value => _value;

  @override
  set value(T v) {
    if (_value == v) return;

    _value = v;
    markDirty();
  }

  @override
  void markDirty() {
    notifyListeners();
  }

  void refresh() {
    notifyListeners();
  }

  @override
  T watch(BuildContext context) {
    _childRef.attach(context, this);
    return value;
  }
}

typedef ProviderCallback = Widget Function(
  BuildContext context,
  ProviderRef ref,
);

/// Widget that rebuilds when a notifier read in its builder changes.
///
/// Usually written with `.cs`:
///
/// ```dart
/// Widget counter() => () => Text('${count.value}').cs;
/// ```
///
/// [NotifyScope.provider] also passes a [ProviderRef], so providers read in the
/// builder stay alive for as long as this element does.
class NotifyScope extends Widget {
  const new(ProviderCallback this.builder, {super.key, this.debugLabel});
  const new context(WidgetBuilder this.builder, {super.key, this.debugLabel});

  final Function builder;
  final String? debugLabel;

  @override
  Element createElement() => AlChangeScopeElement(this);
}

class AlChangeScopeElement extends ComponentElement with _ElementMixin {
  new(NotifyScope super.widget);

  @override
  NotifyScope get widget => (super.widget as NotifyScope);

  Function get builder => widget.builder;

  String? get debugLabel => widget.debugLabel;
  @override
  Widget build() {
    switch (builder) {
      case WidgetBuilder builder:
        return builder(this);
      case ProviderCallback builder:
        return builder(this, providerRef);
    }
    throw StateError('');
  }

  @override
  void update(covariant Widget newWidget) {
    super.update(newWidget);
    rebuild(force: true);
  }
}

mixin _ElementMixin on Element {
  late final ProviderRef providerRef = ._inner(onChanged: markDirty);
  bool get ownerEnabled => false;

  void markDirty() {
    markNeedsBuild();
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    if (ownerEnabled) providerRef.resolveManager(this);
  }

  @override
  void performRebuild() {
    if (ownerEnabled) providerRef.clearListeners();
    super.performRebuild();
  }

  @override
  void unmount() {
    if (ownerEnabled) providerRef.dispose();
    super.unmount();
  }
}

/// Keeps one weak [Ref] alive per notifier.
///
/// `ref()` reads through a fresh [WeakRef] and hands it here: the stored ref is
/// what keeps the provider instance alive for exactly as long as this notifier
/// lives, so only the first one is kept. Later ones are disposed instead of
/// replacing it — [Ref.dispose] detaches the edge they just registered, which
/// keeps the provider at one entry however often the value is read.
mixin StrongNotifierMixin {
  Ref? _ref;

  bool get isClosed;
  bool addStrong(Ref ref) {
    if (isClosed) {
      ref.dispose();
      return false;
    }
    if (_ref != null) {
      ref.dispose();
      return false;
    }

    _ref = ref;
    return true;
  }

  void close() {
    _ref?.dispose();
    _ref = null;
  }
}

class StrongValueNotifier<T extends Object?> extends ValueNotifier<T>
    with StrongNotifierMixin {
  new(super._value);

  var _closed = false;

  @override
  bool get isClosed => _closed;
  @override
  void dispose() {
    close();
    _closed = true;
    super.dispose();
  }
}
