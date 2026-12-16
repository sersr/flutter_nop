part of 'notifier_scope.dart';

/// Base class for objects built by an [InstanceCreator].
///
/// A `ProviderBase` instance does not receive the factory's ref: dependencies
/// that should rebuild the provider are declared in the factory alone. Inside
/// the instance, reads use `this` as the owner — `other.watchProvider(this)` holds what
/// the instance reads for as long as the instance lives, and the owning slot
/// releases those internal dependencies when the provider is disposed — or
/// `creator.read()` when no edge is wanted at all. An upstream change never
/// rebuilds the instance; declare those dependencies in the factory instead,
/// and own a `Ref(onChanged: ...)` when the instance only needs to react.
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
