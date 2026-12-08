part of 'notifier_scope.dart';

class ProviderContainerManager extends ProviderOwner {
  new() : super._(null);
  static final global = ProviderContainerManager();

  final _owners = <ProviderOwner>{};
  void _addOwner(ProviderOwner owner) {
    if (owner == this) return;

    _owners.add(owner);
    owner._manager = this;
  }

  void _removeOwner(ProviderOwner owner) {
    if (owner == this) return;

    _owners.remove(owner);
    if (owner._manager == this) {
      owner._manager = null;
    }
  }

  void refresh() {
    _refresh();
  }

  @override
  void _refresh() {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final owners = List.of(_owners);

      for (var owner in owners) {
        owner._refresh();
      }
    } catch (_) {}
    _refreshing = false;

    super._refresh();
  }

  static ProviderContainerManager? _of(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<_ProviderContainerScope>()
        ?.container;
  }
}

class ProviderContainer extends StatefulWidget {
  const new({super.key, required this.child});
  final Widget child;
  @override
  State<ProviderContainer> createState() => _ProviderContainerState();
}

class _ProviderContainerState extends State<ProviderContainer> {
  late final container = ProviderContainerManager();

  @override
  void initState() {
    ProviderContainerManager.global._addOwner(container);
    super.initState();
  }

  @override
  void dispose() {
    ProviderContainerManager.global._removeOwner(container);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ProviderContainerScope(container: container, child: widget.child);
  }
}

class _ProviderContainerScope extends InheritedWidget {
  const new({required super.child, required this.container});
  final ProviderContainerManager container;
  @override
  bool updateShouldNotify(covariant _ProviderContainerScope oldWidget) {
    return container != oldWidget.container;
  }
}

class ProviderOwner {
  new(void Function() this.onChanged);
  new _(this.onChanged);
  final _providers = <ProviderMixin>{};
  final void Function()? onChanged;
  ProviderContainerManager? _manager;

  bool get hasProviders => _providers.isNotEmpty;

  var _closed = false;

  void _init(BuildContext context) {
    (ProviderContainerManager._of(context) ?? ProviderContainerManager.global)
        ._addOwner(this);
  }

  void _mount(ProviderMixin provider) {
    if (_providers.add(provider)) {
      provider._addOwnerProvider(this);
    }
  }

  void _close() {
    assert(!_closed);
    if (_closed) return;
    _closed = true;
    final providers = List.of(_providers);
    _providers.clear();
    for (var item in providers) {
      item._removeOwnerProvider(this);
    }
    _manager?._removeOwner(this);
  }

  void _clear() {
    assert(!_closed);
    if (_closed) return;

    final providers = List.of(_providers);
    _providers.clear();
    for (var item in providers) {
      item._removeOwnerProvider(this);
    }
    _manager?._removeOwner(this);
  }

  var _refreshing = false;

  void _refresh() {
    if (_refreshing) return;
    if (_providers.isEmpty) return;
    try {
      _refreshing = true;
      final providers = List.of(_providers);
      for (var item in providers) {
        item.refresh();
      }
    } catch (_) {}
    _refreshing = false;
    markDirty();
  }

  void markDirty() {
    if (_closed || onChanged == null) return;
    try {
      onChanged?.call();
    } catch (e, s) {
      Log.e('$e\n$s');
    }
  }

  // static ProviderOwner? get current {
  //   final current = Zone.current[ProviderOwner];
  //   if (current case ProviderOwner owner) {
  //     return owner;
  //   }
  //   return null;
  // }

  // Map<Object, Object> get _zoneValue => {ProviderOwner: this};
}

mixin ProviderMixin {
  final _owners = <ProviderOwner>{};

  bool get hasOwner => _owners.isNotEmpty;

  bool get isEmpty => _owners.isEmpty;

  void _addOwnerProvider(ProviderOwner owner) {
    if (_owners.add(owner)) {
      _onAddNewOwner();
    }
  }

  void _removeOwnerProvider(ProviderOwner owner) {
    final removed = _owners.remove(owner);
    if (isEmpty && removed) _onClear();
  }

  var _isDirty = false;
  void _markNeedCreate() {
    if (_isDirty) return;
    _isDirty = true;
    for (var item in _owners) {
      item.markDirty();
    }
    _isDirty = false;
  }

  void _onAddNewOwner() {}
  void _onClear() {}
  void refresh() {}
}

class _ProviderOwnerMain extends ProviderOwner {
  new(super.onChanged);
  @override
  void _close() {
    Log.w('main owner can not close.');
  }
}

final class InstanceCreator<T> {
  new(this._create);
  final T Function(ProviderOwner owner) _create;

  T? value({Object? group}) {
    return _caches[group]?.value;
  }

  final _caches = <Object?, InstanceCreatorSingle<T>>{};

  T get(ProviderOwner owner, {Object? group}) {
    return _caches
        .putIfAbsent(group, () => .new(_create, group, _onRemove))
        .get(owner);
  }

  void _onRemove(InstanceCreatorSingle<T> single) {
    _caches.remove(single.group);
  }
}

final class InstanceCreatorSingle<T> with ProviderMixin {
  new(this._create, this.group, this._onRemove);
  final Object? group;
  final T Function(ProviderOwner owner) _create;
  final void Function(InstanceCreatorSingle<T> single) _onRemove;

  late final ProviderOwner providerOwner = _ProviderOwnerMain(_markNeedCreate);

  @override
  void _markNeedCreate() {
    refresh();
    super._markNeedCreate();
  }

  Duration afterDispose = .new(seconds: 5);

  ProviderInstance<T>? _listenRef;
  void _mount(ProviderOwner owner) {
    if (owner != providerOwner) {
      owner._mount(this);
    }
  }

  T? get value {
    return _listenRef?.instance;
  }

  T get(ProviderOwner owner) {
    assert(owner != providerOwner);
    _mount(owner);

    var providerInstance = _listenRef;
    var instance = providerInstance?.instance;
    if (instance is T && providerInstance != null) {
      return instance;
    }

    if (providerInstance == null) {
      instance = _createInstance();
      providerInstance = ._(this, instance, afterDispose);

      _listenRef = providerInstance;
    }

    return providerInstance.instance;
  }

  T _createInstance() {
    final value = Zone.current[CircularType._key];
    final currentData = CircularType(this, StackTrace.current);

    if (value case List<CircularType> l) {
      if (l.any((e) => identical(e.provider, currentData.provider))) {
        throw CircularDependencyError([...l, currentData]);
      }
      l.add(currentData);
      try {
        return _create(providerOwner);
      } finally {
        l.removeLast();
      }
    }

    final list = [currentData];
    try {
      return runZoned(
        () => _create(providerOwner),
        zoneValues: {CircularType._key: list},
      );
    } finally {
      list.clear();
    }
  }

  @override
  void _onAddNewOwner() {
    _listenRef?.stopTimer();
  }

  @override
  void _onClear() {
    if (_listenRef case var ref?) {
      ref.startTimer();
    }
  }

  @override
  void refresh() {
    assert(_listenRef == null || hasOwner);
    final current = _listenRef;
    _listenRef = null;
    current?.dispose(immedeted: true);
    providerOwner._refresh();
  }

  void _remove(ProviderInstance<T> instance) {
    final isCurrent = identical(_listenRef, instance);
    if (isCurrent) {
      providerOwner._clear();
      _listenRef = null;
      _onRemove(this);
    }
  }

  @override
  String toString() {
    return '$T:$hashCode';
  }
}

final class CircularType {
  new(this.provider, this._trace);

  static final _key = Object();
  static final _space = RegExp(r' +');

  final InstanceCreatorSingle provider;

  final StackTrace _trace;

  String get current => provider.toString();

  String? _position;
  String get position => _position ??= _parsePosition(_trace);

  @override
  String toString() {
    return '$current $position';
  }

  /// 帧顺序：0 = _createInstance，1 = get，2 = 调用 get 的位置。
  static String _parsePosition(StackTrace trace) {
    if (!debugMode) return '';
    final sp = LineSplitter.split(trace.toString());

    final currentPath = sp.elementAtOrNull(kDartIsWeb ? 4 : 3)?.split(_space);
    if (currentPath case [String first, String second, ..., String last]) {
      if (kDartIsWeb) {
        final head = first.replaceFirst('packages/', 'package:');
        return '($head:$second)';
      }
      return last;
    }
    return '';
  }
}

final class ProviderInstance<T> {
  new _(this.provider, this.instance, this.afterDispose) {
    if (instance case ProviderBase i) {
      i._instance = this;
      i.onInit();
    }
  }

  final InstanceCreatorSingle<T> provider;
  final T instance;
  final Duration afterDispose;

  Timer? _timer;
  void startTimer() {
    if (_closed) return;
    if (_timer case var t? when t.isActive) return;
    if (instance case ProviderBase i) {
      i.onStartTimer();
    }
    _timer?.cancel();
    _timer = Timer(afterDispose, dispose);
  }

  var _closed = false;

  void dispose({bool immedeted = false}) {
    if (_closed) return;
    _closed = true;
    provider._remove(this);

    Log.w('$runtimeType:$hashCode dispose');

    if (instance case ProviderBase i) {
      i.onRefresh();
      i.onDispose();
    }

    if (instance case AlScopeManager a) {
      a.disposeScope();
    }
  }

  void stopTimer() {
    if (_timer case var t? when t.isActive) {
      if (instance case ProviderBase i) {
        i.onStopTimer();
      }
    }
    _timer?.cancel();
    _timer = null;
  }
}

abstract class ProviderBase with AlScopeManager {
  ProviderBase(this.owner);
  ProviderInstance? _instance;

  final ProviderOwner owner;

  bool get mounted => _instance != null && !_instance!._closed;

  void onInit() {}
  void onStartTimer() {}
  void onStopTimer() {}

  void onRefresh() {}
  void onDispose() {}

  // void onRoutePush(Route route) {}
  // void onRoutePop(Route route) {}
}

mixin ProviderStateMixin<T extends StatefulWidget> on State<T> {
  late final owner = ProviderOwner(_onChanged);
  void _onChanged() {
    setState(() {});
  }

  @override
  void initState() {
    owner._init(context);
    super.initState();
  }

  @override
  void dispose() {
    owner._close();
    super.dispose();
  }
}

class CircularDependencyError extends Error {
  new(this.list);
  final List<CircularType> list;

  @override
  String toString() {
    final buf = StringBuffer();
    final last = list.last;
    final it = list.iterator;
    while (it.moveNext()) {
      final item = it.current;
      if (item.current == last.current) {
        buf.write('${item.current} * ${item.position}');
      } else {
        buf.write(item);
      }
      if (item != last) {
        buf.writeln();
      }
    }
    return '''
CircularDependencyError:
$buf
''';
  }
}
