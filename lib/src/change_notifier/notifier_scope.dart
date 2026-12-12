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
/// * notifiers — [AutoValueNotifier] / [AList] / [AMap] wrap a value and
///   register themselves with whoever is building at the moment;
/// * scopes — [NotifyScope] (`.cs`) runs its builder inside a zone, so every
///   notifier read there becomes a listener that triggers a rebuild;
/// * providers — [InstanceCreator] lazily builds and caches an object, keeps the
///   dependency edges recorded while building, and disposes it once nothing
///   strong reads it anymore.
///
/// See `doc/change_notifier.md` for the full guide and examples.
typedef Cs = NotifyScope;
typedef Ns = NotifyScope;

typedef AV<T> = AutoValueNotifier<T>;

/// Receives every notifier read inside [runScope].
///
/// A scope runs its builder through [runScope]; each notifier read calls
/// [startListen], which registers this mixin's [markDirty] as a listener on the
/// zone owner. Implementations either rebuild (`_ElementMixin`) or mark
/// themselves dirty ([AlScope]).
mixin NotifierMixin {
  final _listenables = <Listenable>{};

  /// Held by every zone this mixin builds, instead of the mixin itself: a zone
  /// outlives its builder whenever a future, timer or subscription created in
  /// it survives, and a strong zone value would keep the whole owner (provider
  /// instance, element) alive until that async work ends.
  late final WeakReference<NotifierMixin> _selfRef = WeakReference(this);

  bool get enabled;

  void addListenerItem(Listenable listenable) {
    if (!enabled) return;
    if (_listenables.add(listenable)) {
      listenable.addListener(markDirty);
    }
  }

  void markDirty();

  void _removeListenerItem(Listenable listenable) {
    listenable.removeListener(markDirty);
  }

  void clear() {
    _listenables.forEach(_removeListenerItem);
    _listenables.clear();
  }

  T runScope<T>(T Function() builder) {
    return runZoned(builder, zoneValues: {NotifierMixin: _selfRef});
  }

  Map<Object, Object> get zoneValues => {NotifierMixin: _selfRef};

  static void startListen(Listenable listenable) {
    if (_owner case var owner?) owner.addListenerItem(listenable);
  }

  static NotifierMixin? get _owner {
    return switch (Zone.current[NotifierMixin]) {
      WeakReference<NotifierMixin>(:final target) => target,
      final NotifierMixin v => v,
      _ => null,
    };
  }
}

/// Derived, memoized value computed from other notifiers.
///
/// [builder] runs inside [runScope], so it may read any notifier; a change
/// schedules one microtask recomputation. `value` recomputes synchronously when
/// the cache is stale. It is owned by the [AlScopeManager] it was mounted on
/// (`.mount(this)` on a class that mixes it in), which disposes it together
/// with that object.
final class AlScope<T>
    with ChangeNotifier, NotifierMixin, AlScopeMixin
    implements ValueListenable<T> {
  AlScope.val(this.builder, AlScopeManager? manager) {
    initManger(manager);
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

    if (!enabled) return;
    _value = runScope<T>(builder);
    _isDirty = false;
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

  @override
  void dispose() {
    close();
    super.dispose();
  }
}

mixin AlScopeMixin {
  void initManger(AlScopeManager? manager) {
    manager?._mountScope(this);
    if (manager != null) {
      _manager = .new(manager);
      if (!identical(manager, AlScopeManager.global)) {
        _finalizer.attach(manager, this, detach: this);
      }
    }
  }

  WeakReference<AlScopeManager>? _manager;

  late final _finalizer = Finalizer(_onRemove);
  void _onRemove(v) {
    close();
  }

  var _closed = false;
  bool get closed => _closed;

  void close() {
    if (_closed) return;
    _closed = true;
    _finalizer.detach(this);
    _manager?.target?._unmountScope(this);
  }

  bool get enabled => !_closed && _manager?.target?._disposed != true;

  void dispose();
}

/// Async counterpart of [AlScope].
///
/// [value] is the last successful result, [valueAsync] a future that resolves
/// it. Failures are retried after [retryDuration] and reported through the
/// future returned by [valueAsync].
final class AlScopeAsync<T>
    with ChangeNotifier, NotifierMixin, AlScopeMixin
    implements ValueListenable<T?> {
  AlScopeAsync.val(
    this.builder,
    AlScopeManager? manager, {
    this.retryDuration = const Duration(seconds: 30),
  }) : assert(retryDuration >= .zero) {
    initManger(manager);
  }

  final Duration retryDuration;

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

  @override
  void dispose() {
    close();
    super.dispose();
  }
}

/// Owner of every [AlScope] / [AlScopeAsync] mounted to it.
///
/// The usual owner is the object that declares the scopes: mix this into a class
/// and its fields mount `this`, so `disposeScope()` releases all of them at
/// once.
///
/// ```dart
/// final class FormController with AlScopeManager {
///   final valid = false.val;
///   final text = ''.val;
///
///   late final hint = () {
///     if (valid.value) return '';
///     return text.value;
///   }.mount(this);
/// }
/// ```
///
/// [ProviderBase] already mixes it in, so `.mount(this)` inside a provider needs
/// no extra declaration. [global] holds app-wide scopes; a scope built with a
/// `null` manager registers with nothing, so nothing disposes it but you.
mixin class AlScopeManager {
  static final global = AlScopeManager();

  final _scopes = <AlScopeMixin>[];
  void _unmountScope(AlScopeMixin alScope) {
    _scopes.remove(alScope);
  }

  void _mountScope(AlScopeMixin alScope) {
    assert(!_disposed, 'AlScopeManager is disposed: no scope can be mounted.');
    if (_disposed) return;
    if (_scopes.contains(alScope)) return;
    _scopes.add(alScope);
  }

  void closeScope() {
    final scopes = List.of(_scopes);
    _scopes.clear();

    for (var scope in scopes) {
      scope.close();
    }
  }

  var _disposed = false;
  void disposeScope() {
    _disposed = true;
    closeScope();
  }
}

/// A [ValueNotifier] whose `value` registers itself for auto listening.
///
/// Create it with `.val` / `.valN` / `.valInitNull`, or wrap an existing
/// notifier with `.al`. It implements [ValueNotifier], so it can be used
/// anywhere a notifier is expected.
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
    NotifierMixin.startListen(this);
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
    with NotifierMixin, _ElementMixin {
  new(NotifyScope super.widget);

  @override
  NotifyScope get widget => (super.widget as NotifyScope);

  @override
  bool get ownerEnabled => builder is ProviderCallback;

  Function get builder => widget.builder;

  String? get debugLabel => widget.debugLabel;
  @override
  Widget build() {
    return buildWith();
  }

  Widget buildWith() {
    switch (builder) {
      case WidgetBuilder builder:
        return runScope(() => builder(this));
      case ProviderCallback builder:
        return runScope(() => builder(this, providerRef));
    }

    assert(builder is Widget Function());
    return runScope(builder as Widget Function());
  }

  @override
  void update(covariant Widget newWidget) {
    super.update(newWidget);
    rebuild(force: true);
  }

  @override
  bool get enabled => mounted;
}

mixin _ElementMixin on Element, NotifierMixin {
  late final ProviderRef providerRef = ._inner(onChanged: markDirty);
  bool get ownerEnabled => false;

  @override
  void markDirty() {
    markNeedsBuild();
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    if (ownerEnabled) providerRef._resolveManager(this);
  }

  @override
  void performRebuild() {
    clear();
    super.performRebuild();
  }

  @override
  void unmount() {
    if (ownerEnabled) providerRef.dispose();
    clear();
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
  WeakRef? _ref;

  bool addStrong(WeakRef ref) {
    if (_closed) {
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

  var _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _ref?.dispose();
    _ref = null;
  }
}

class StrongValueNotifier<T extends Object?> extends ValueNotifier<T>
    with StrongNotifierMixin {
  new(super._value);

  @override
  void dispose() {
    close();
    super.dispose();
  }
}

abstract class AlStatefulWidget extends StatefulWidget {
  const new({super.key});

  @override
  AlStatefulElement createElement() => .new(this);
}

class AlStatefulElement extends StatefulElement
    with NotifierMixin, _ElementMixin {
  new(AlStatefulWidget super.widget);

  @override
  Widget build() => runScope(super.build);

  @override
  bool get enabled => mounted;
}
