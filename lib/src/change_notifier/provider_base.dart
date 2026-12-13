part of 'notifier_scope.dart';

abstract class StrongProviderBase with ProviderBase, StrongNotifierMixin {
  @override
  void _disposeInner() {
    close();
    super._disposeInner();
  }
}

/// Base class for objects built by an [InstanceCreator].
///
/// A `ProviderBase` instance does not receive the factory's ref: dependencies
/// that should rebuild the provider are declared in the factory alone. Inside
/// the instance, reads go through [ref] — a ref whose lifetime is the instance's
/// own — or through `provider.read()` when no edge is wanted at all. Every edge
/// is explicit: reading `.value` directly subscribes to nothing.
///
/// ```dart
/// final class SettingController extends ProviderBase {
///   SettingController();
///   static final provider = InstanceCreator((ref) => SettingController());
/// }
/// ```

mixin class ProviderBase {
  /// This instance's own ref: it lives exactly as long as the object does.
  ///
  /// Reading through it (`provider.hold(ref)`, `notifier.hold(ref)`) records the
  /// normal weak edge, so whatever it reads is kept alive for as long as this
  /// instance is. It carries no `onChanged`: an
  /// upstream change never rebuilds this provider. Declare the dependencies that
  /// should rebuild it in the factory instead, and own a
  /// `Ref.providerRef(onChanged: ...)` when the instance only needs to react.
  ///
  /// It is detached and closed together with the instance.
  late final ProviderRef ref = ProviderRef._inner(onChanged: _neverDirty);

  void _neverDirty() {}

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
