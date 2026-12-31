import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_nop/router.dart';
import 'package:material_ui/material_ui.dart';

import '../app_log.dart';
import '../app_state.dart';
import '../router.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  Future<void> _openDetail({
    required String id,
    String? tab,
    Object? groupId,
  }) async {
    AppLog.add(
      LogKind.route,
      'NavRoutes.detail(id: $id)${groupId == null ? '' : ' group=$groupId'}',
    );
    final entry = NavRoutes.detail(
      id: id,
      tab: tab,
      groupId: groupId ?? NPage.newGroupKey,
    ).go();
    final result = await entry.popped;
    AppLog.add(LogKind.route, 'detail $id popped -> $result');
  }

  Future<void> _openProfile() async {
    AppLog.add(LogKind.route, 'NavRoutes.profile(name: nop)');
    final entry = NavRoutes.profile(
      name: 'nop',
      from: 'home',
      vip: true,
      groupId: NPage.newGroupKey,
    ).go();
    final result = await entry.popped;
    AppLog.add(LogKind.route, 'profile nop popped -> $result');
  }

  void _openLegacy() {
    AppLog.add(LogKind.route, 'NavRoutes.legacy(id: 9)');
    NavRoutes.legacy(id: '9', groupId: NPage.newGroupKey).go();
  }

  Future<void> _openUnknown() async {
    AppLog.add(LogKind.route, 'go /no-such-route');
    final entry = appRouter.go('/no-such-route');
    final result = await entry.popped;
    AppLog.add(LogKind.route, '/no-such-route popped -> $result');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('flutter_nop · NRouter + change_notifier'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
        children: [
          const _StackCard(),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Navigation', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: () => _openDetail(id: '42', tab: 'info'),
                        child: const Text('Open detail 42'),
                      ),
                      FilledButton.tonal(
                        onPressed: () => _openDetail(
                          id: '7',
                          tab: 'group',
                          groupId: 'group-A',
                        ),
                        child: const Text('Detail 7 (group-A)'),
                      ),
                      FilledButton.tonal(
                        onPressed: () => _openDetail(
                          id: '8',
                          tab: 'group',
                          groupId: 'group-B',
                        ),
                        child: const Text('Detail 8 (group-B)'),
                      ),
                      OutlinedButton(
                        onPressed: _openProfile,
                        child: const Text('NavRoutes.profile (params + query)'),
                      ),
                      OutlinedButton(
                        onPressed: _openLegacy,
                        child: const Text('Redirect legacy 9'),
                      ),
                      OutlinedButton(
                        onPressed: _openUnknown,
                        child: const Text('Unknown route (error page)'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          AppLog.add(LogKind.route, 'NavRoutes.settings()');
                          NavRoutes.settings(groupId: NPage.newGroupKey).go();
                        },
                        child: const Text('Open settings'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'change_notifier global state',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Ns((context, ref) {
                    final dark = darkMode.watchRef(ref);
                    return Row(
                      children: [
                        const Expanded(
                          child: Text('Dark mode (ValueNotifierRef<bool>)'),
                        ),
                        Switch(
                          value: dark,
                          onChanged: (value) {
                            darkMode.value = value;
                            AppLog.add(LogKind.state, 'darkMode -> $value');
                          },
                        ),
                      ],
                    );
                  }),
                  Ns((context, ref) {
                    final count = logCount.watchRef(ref);
                    return Text('Log entries (derived NotifierRef): $count');
                  }),
                  const SizedBox(height: 4),
                  Text(
                    'Hint: the log panel is fixed at the bottom right; tap it to expand or collapse.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StackCard extends StatelessWidget {
  const _StackCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Current route stack (RouteQueue)',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: appRouter.routeQueue,
              builder: (context, _) {
                final entries = <RouteQueueEntry>[];
                appRouter.routeQueue.forEach((entry) {
                  entries.add(entry);
                  return false;
                });
                if (entries.isEmpty) {
                  return const Text('Empty');
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry in entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Icon(
                              entry == appRouter.routeQueue.current
                                  ? Icons.arrow_right
                                  : Icons.remove,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                '${entry.path}  ·  id=${entry.id}  ·  group=${entry.groupId ?? '-'}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
