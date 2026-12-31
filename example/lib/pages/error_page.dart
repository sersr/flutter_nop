import 'package:flutter_nop/router.dart';
import 'package:material_ui/material_ui.dart';

import '../app_log.dart';
import '../router.dart';

class ErrorPage extends StatelessWidget {
  const ErrorPage({super.key, required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final entry = RouteQueueEntry.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Route not found')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Unmatched location',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    location,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  const SizedBox(height: 6),
                  Text('isErrorEntry: ${entry?.isErrorEntry}'),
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
                  AppLog.add(LogKind.route, 'error page pop');
                  appRouter.pop();
                },
                child: const Text('Go back'),
              ),
              OutlinedButton(
                onPressed: () {
                  AppLog.add(LogKind.route, 'popUntil home');
                  appRouter.popUntil((e, route) => e?.path == '/');
                },
                child: const Text('Go home'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
