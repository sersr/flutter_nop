part of 'notifier_scope.dart';

/// Base class for objects created and owned by a [PageInstanceCreator].
///
/// The creator attaches the object to its [PageScope] and calls [onInit].
/// [mounted] stays true until that scope is disposed; the scope clears it and
/// calls [onDispose] when the scope releases the object.
///
/// ```dart
/// final class SettingController extends ProviderBase {
///   SettingController();
///   static final provider = PageInstanceCreator<SettingController>(
///     () => SettingController(),
///   );
/// }
/// ```
mixin class ProviderBase {
  PageScope? _pageScope;

  bool get mounted => _pageScope != null && !_pageScope!.isDisposed;

  bool get isClosed => !mounted;

  void onInit() {}

  void onDispose() {}
}

/// Base class for parameterized objects created and owned by a
/// [PageInstanceCreatorParams].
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
