part of 'notifier_scope.dart';

typedef ProviderCallback = Widget Function(BuildContext context, Ref ref);

/// Widget that rebuilds when a node read in its builder changes.
///
/// Usually written with `.ns`:
///
/// ```dart
/// Widget counter() => () => Text('${count.watch(context)}').ns;
/// ```
///
/// The [ProviderCallback] shape gets a [Ref] instead, which is what a
/// provider read in the builder is held through: `creator.watchRef(ref)`.
class NotifyScope extends Widget {
  const new(ProviderCallback this.builder, {super.key, this.debugLabel});
  const new context(WidgetBuilder this.builder, {super.key, this.debugLabel});

  /// A builder that takes nothing: the element still pushes its ref, so a
  /// plain `.value` read inside subscribes this element.
  const new plain(Widget Function() this.builder, {super.key, this.debugLabel});

  final Function builder;
  final String? debugLabel;

  @override
  Element createElement() => NotifyScopeElement(this);
}

class NotifyScopeElement extends ComponentElement with NotifyScopeElementMixin {
  new(NotifyScope super.widget);

  @override
  NotifyScope get widget => (super.widget as NotifyScope);

  Function get builder => widget.builder;

  String? get debugLabel => widget.debugLabel;
  @override
  Widget build() {
    // The builder reads nodes: while it runs, this element is the reader
    // scope every `.value` and auto-held provider attaches to. Pushed and
    // popped synchronously, so an exception in the builder cannot leave the
    // scope behind.
    final ref = ownRef;
    _readers.add(this);
    try {
      final Widget child = switch (builder) {
        WidgetBuilder builder => builder(this),
        ProviderCallback builder => builder(this, ref),
        Widget Function() builder => builder(),
        _ => throw StateError(
          'NotifyScope: unsupported builder ${builder.runtimeType}. '
          'Expected Widget Function(), Widget Function(BuildContext) '
          'or Widget Function(BuildContext, Ref).',
        ),
      };
      return ProviderContainerScope(manager: manager, child: child);
    } finally {
      _readers.removeLast();
    }
  }

  @override
  void update(covariant Widget newWidget) {
    super.update(newWidget);
    rebuild(force: true);
  }
}

mixin NotifyScopeElementMixin on Element {
  late final Ref ownRef = Ref(onChanged: markNeedsBuild);
  late final ContainerManager manager = ContainerManager();

  /// A rebuild re-records every edge it wants, so the previous ones go first.
  /// Without this a builder that stopped reading a provider would keep its ref
  /// registered on it for the whole life of the element.
  @override
  void performRebuild() {
    ownRef._detachProviders();
    super.performRebuild();
  }

  @override
  void unmount() {
    ownRef.dispose();
    manager.dispose();
    super.unmount();
  }
}
