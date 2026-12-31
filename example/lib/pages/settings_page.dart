import 'package:flutter_nop/flutter_nop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/router.dart';

import '../app_log.dart';
import '../app_state.dart';
import '../router.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
        children: [
          Card(
            child: Ns((context, ref) {
              final dark = darkMode.watchRef(ref);
              return SwitchListTile(
                title: const Text('Dark mode'),
                subtitle: const Text('Global ValueNotifierRef<bool>'),
                value: dark,
                onChanged: (value) {
                  darkMode.value = value;
                  AppLog.add(LogKind.state, 'darkMode -> $value');
                },
              );
            }),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              title: const Text('Log entries (derived NotifierRef)'),
              trailing: Ns((context, ref) {
                return Text('${logCount.watchRef(ref)}');
              }),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () {
                  AppLog.add(LogKind.route, 'pop settings saved');
                  appRouter.pop('saved');
                },
                child: const Text('Pop with "saved"'),
              ),
              OutlinedButton(
                onPressed: () {
                  AppLog.add(LogKind.route, 'NavRoutes.detail(id: 99)');
                  NavRoutes.detail(
                    id: '99',
                    tab: 'from-settings',
                    groupId: NPage.newGroupKey,
                  ).goReplacement();
                },
                child: const Text('Replace with detail 99'),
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
