part of 'notifier_scope.dart';

/// A page-level lifetime scope for providers.
///
/// Creates a [PageScope] exposed to descendants through [PageScopeProvider]
/// and disposes it when this widget leaves the tree.
class ProviderContainer extends StatefulWidget {
  const new({super.key, required this.child});
  final Widget child;

  @override
  State<ProviderContainer> createState() => _ProviderContainerState();
}

class _ProviderContainerState extends State<ProviderContainer> {
  final _pageScope = PageScope(debugLabel: 'ProviderContainer');

  @override
  void initState() {
    super.initState();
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
