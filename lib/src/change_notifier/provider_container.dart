part of 'notifier_scope.dart';

/// A page-level lifetime scope for providers.
///
/// Creates a [PageScope] exposed to descendants through [PageScopeProvider]
/// and disposes it when this widget leaves the tree.
class ProviderContainer extends StatefulWidget {
  const new({super.key, required this.child, this.groupId});
  final Widget child;
  final Object? groupId;

  @override
  State<ProviderContainer> createState() => _ProviderContainerState();
}

class _ProviderContainerState extends State<ProviderContainer> {
  late final PageScope _pageScope;

  @override
  void initState() {
    super.initState();
    _pageScope = PageScope(
      debugLabel: 'ProviderContainer',
      groupId: widget.groupId,
    );
    PageScope._registerScope(context, _pageScope);
  }

  @override
  void dispose() {
    _pageScope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PageScopeProvider(scope: _pageScope, child: widget.child);
  }
}
