import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_nop/router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../app_log.dart';
import '../app_state.dart';
import '../providers.dart';
import '../router.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({
    super.key,
    @Param() required this.name,
    @Param.query() this.from,
    @Param.query() this.vip,
  });

  final String name;
  final String? from;
  final bool? vip;

  @override
  Widget build(BuildContext context) {
    final entry = RouteQueueEntry.of(context);
    final controller = ProfileController.provider.watch(context);
    final visits = controller.visits;
    final visitCount = visits.count.watch(context);

    return Scaffold(
      appBar: AppBar(title: Text('Profile $name')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('goPage + params / extra'),
                  const SizedBox(height: 6),
                  Text('name: $name  from: $from  vip: $vip'),
                  const SizedBox(height: 4),
                  Text('path: ${entry?.path}'),
                  Text('params: ${entry?.params}'),
                  Text('query/extra: ${entry?.queryParams}'),
                  Text('groupId: ${entry?.groupId ?? '-'}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'VisitCounter shared instance #${visits.id}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          'ProfileController#${controller.id} read via watchProvider(this) in onInit',
                        ),
                      ],
                    ),
                  ),
                  Text('$visitCount', style: const TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: visits.increment,
                    child: const Text('+1'),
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
                    'ProfileController#${controller.id} already read VisitCounter in onInit',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Ns((context, ref) {
                    final dark = darkMode.watchRef(ref);
                    return SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Dark mode'),
                      value: dark,
                      onChanged: (value) {
                        darkMode.value = value;
                        AppLog.add(LogKind.state, 'darkMode -> $value');
                      },
                    );
                  }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () {
                  AppLog.add(LogKind.route, 'pop profile $name');
                  appRouter.pop('profile $name done');
                },
                child: const Text('Pop with result'),
              ),
              OutlinedButton(
                onPressed: () {
                  AppLog.add(LogKind.route, 'NavRoutes.settings()');
                  NavRoutes.settings(groupId: NPage.newGroupKey).go();
                },
                child: const Text('Open settings'),
              ),
              OutlinedButton(
                onPressed: () {
                  AppLog.add(LogKind.route, 'popUntil home');
                  appRouter.popUntil((e, route) => e?.path == '/');
                },
                child: const Text('popUntil home'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
