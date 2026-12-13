part of 'notifier_scope.dart';

typedef ProviderCallback = Widget Function(
  BuildContext context,
  ProviderRef ref,
);

/// Widget that rebuilds when a node read in its builder changes.
///
/// Usually written with `.ns`:
///
/// ```dart
/// Widget counter() => () => Text('${count.watch(context)}').ns;
/// ```
///
/// The [ProviderCallback] shape gets a [ProviderRef] instead, which is what a
/// provider read in the builder is held through: `creator.hold(ref).value`.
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

class NotifyScopeElement extends ComponentElement
    with _NotifyScopeElementMixin {
  new(NotifyScope super.widget);

  @override
  NotifyScope get widget => (super.widget as NotifyScope);

  Function get builder => widget.builder;

  String? get debugLabel => widget.debugLabel;
  @override
  Widget build() {
    // The builder reads nodes: while it runs, this element is the reader every
    // `.value` subscribes to. Pushed and popped synchronously, so an exception
    // in the builder cannot leave the scope behind.
    final ref = providerRef;
    _readers.add(ref);
    try {
      switch (builder) {
        case WidgetBuilder builder:
          return builder(this);
        case ProviderCallback builder:
          return builder(this, ref);
        case Widget Function() builder:
          return builder();
      }
      throw StateError(
        'NotifyScope: unsupported builder ${builder.runtimeType}. '
        'Expected Widget Function(), Widget Function(BuildContext) '
        'or Widget Function(BuildContext, ProviderRef).',
      );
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

mixin _NotifyScopeElementMixin on Element {
  late final ProviderRef providerRef = ._inner(onChanged: markNeedsBuild);

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    providerRef.resolveManager(this);
  }

  /// A rebuild re-records every edge it wants, so the previous ones go first.
  /// Without this a builder that stopped reading a provider would keep its ref
  /// registered on it for the whole life of the element.
  @override
  void performRebuild() {
    providerRef.clearListeners();
    super.performRebuild();
  }

  @override
  void unmount() {
    providerRef.dispose();
    super.unmount();
  }
}
