part of 'notifier_scope.dart';

/// Providers each `ProviderBase` holds through `watch(this)`.
///
/// Kept outside the instance so a plain `ProviderBase` carries no bookkeeping
/// field. The entry is only created on the first `watch(this)` and is cleared
/// when the instance is retired; an instance that is collected without being
/// retired drops its entry with the key.
final _providerEdges = Expando<Set<RefListenableMixin>>();

void _dependOnProvider(ProviderBase owner, RefListenableMixin provider) {
  final providers = _providerEdges[owner] ??= <RefListenableMixin>{};
  if (providers.add(provider)) {
    provider.mount(owner);
    // An internal read still belongs to whatever containers own the instance:
    // the dependency is kept alive by the same scopes, without creating a
    // separate reference count between providers.
    if (provider case final ContainerManagedMixin managed) {
      final managers = owner._slot?._managers;
      if (managers != null && managers.isNotEmpty) {
        for (final manager in List.of(managers)) {
          managed.attachManager(manager);
        }
      }
    }
  }
}

void _detachProviderEdges(ProviderBase owner) {
  final providers = _providerEdges[owner];
  if (providers == null) return;
  _providerEdges[owner] = null;
  for (final provider in providers) {
    provider.unmount(owner);
  }
  providers.clear();
}

/// Base class for objects built by an [InstanceCreator].
///
/// A `ProviderBase` instance does not receive the factory's ref: dependencies
/// that should rebuild the provider are declared in the factory alone. Inside
/// the instance, reads use `this` as the owner — `other.watch(this)` holds what
/// the instance reads for as long as the instance lives — or `creator.read()`
/// when no edge is wanted at all. An upstream change never rebuilds the
/// instance; declare those dependencies in the factory instead, and own a
/// `Ref(onChanged: ...)` when the instance only needs to react.
///
/// ```dart
/// final class SettingController extends ProviderBase {
///   SettingController();
///   static final provider = InstanceCreator((ref) => SettingController());
/// }
/// ```

mixin class ProviderBase {
  _InstanceSlotMixin? _slot;

  bool get mounted => _slot != null && !_slot!._closed;

  bool get isClosed => !mounted;

  void onInit() {}
  void onStartTimer() {}
  void onStopTimer() {}

  void onRefresh() {}
  @pragma('vm:prefer-inline')
  void _disposeInner() {
    onDispose();
  }

  void onDispose() {}
}

/// Base class for parameterized objects built by an [InstanceCreatorParams].
///
/// The [params] used as the cache key are also available here, so the object
/// can read them without receiving a [Ref].
///
/// ```dart
/// final class EditorController extends ProviderParamsBase<(int?, String?)> {
///   EditorController(super.params);
/// }
/// ```
abstract class ProviderParamsBase<P extends Object> extends ProviderBase {
  ProviderParamsBase(this.params);

  final P params;
}
