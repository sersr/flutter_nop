import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_nop/router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../app_log.dart';
import '../providers.dart';
import '../router.dart';

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    @Param() required this.id,
    @Param.query() this.tab,
  });

  final String id;
  final String? tab;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage>
    with RestorationMixin, RouteQueueEntryStateMixin {
  @override
  String get restorationId => 'detail';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    entry ??= RouteQueueEntry.of(context);
  }

  @override
  void whenComplete(RouteQueueEntry entry) {
    AppLog.add(
      LogKind.route,
      'detail ${widget.id} completed (entry id=${entry.id})',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final queueEntry = RouteQueueEntry.of(context);
    final group = RouteQueueEntry.getGroup(context);
    final local = PageCounter.provider.watch(context);
    final shared = SharedCounter.provider.watch(context);
    final item = ItemController.provider.watch(context, widget.id);

    final localCount = local.count.watch(context);
    final sharedCount = shared.count.watch(context);
    final itemCount = item.count.watch(context);

    return Scaffold(
      appBar: AppBar(title: Text('Detail ${widget.id}')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Route entry', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  _InfoLine('path', '${queueEntry?.path}'),
                  _InfoLine('params', '${queueEntry?.params}'),
                  _InfoLine('query', '${queueEntry?.queryParams}'),
                  _InfoLine('groupId', '$group'),
                  _InfoLine(
                    'id / pageKey',
                    '${queueEntry?.id} / ${queueEntry?.pageKey}',
                  ),
                  _InfoLine('isTopPage', '${queueEntry?.isTopPage}'),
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
                    'PageScope providers',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  _CounterRow(
                    title: 'PageCounter page instance #${local.id}',
                    subtitle: 'PageInstanceCreator (disposed with the page)',
                    value: localCount,
                    onIncrement: local.increment,
                  ),
                  const Divider(),
                  _CounterRow(
                    title: 'SharedCounter shared instance #${shared.id}',
                    subtitle: 'shared + autoGroup (group=$group)',
                    value: sharedCount,
                    onIncrement: shared.increment,
                  ),
                  const Divider(),
                  _CounterRow(
                    title: 'ItemController param instance #${item.id}',
                    subtitle:
                        'PageInstanceCreatorParams(params=${item.params})',
                    value: itemCount,
                    onIncrement: item.increment,
                  ),
                  const Divider(),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () {
                        final peek = context.readPage(PageCounter.provider);
                        AppLog.add(
                          LogKind.state,
                          'readPage(PageCounter) -> PageCounter#${peek.id} count=${peek.count.value}',
                        );
                      },
                      child: const Text(
                        'context.readPage one-shot PageCounter',
                      ),
                    ),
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
                  Text('Navigation', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: () {
                          final nextId = 'next-${widget.id}';
                          AppLog.add(
                            LogKind.route,
                            'NavRoutes.detail(id: $nextId) group=$group',
                          );
                          NavRoutes.detail(
                            id: nextId,
                            tab: 'from-detail',
                            groupId: queueEntry?.groupId,
                          ).go();
                        },
                        child: const Text('Push same-group detail'),
                      ),
                      FilledButton.tonal(
                        onPressed: () {
                          AppLog.add(LogKind.route, 'pop with result');
                          appRouter.pop('closed ${widget.id}');
                        },
                        child: const Text('Pop with result'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          AppLog.add(
                            LogKind.route,
                            'NavRoutes.settings().goReplacement(result: replaced ${widget.id})',
                          );
                          NavRoutes.settings(groupId: queueEntry?.groupId)
                              .goReplacement(result: 'replaced ${widget.id}');
                        },
                        child: const Text('Replace with settings'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          AppLog.add(LogKind.route, 'popUntil home');
                          appRouter.popUntil(
                            (entry, route) => entry?.path == '/',
                          );
                        },
                        child: const Text('popUntil home'),
                      ),
                    ],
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

class _InfoLine extends StatelessWidget {
  const _InfoLine(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 96, child: Text(label)),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _CounterRow extends StatelessWidget {
  const _CounterRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onIncrement,
  });

  final String title;
  final String subtitle;
  final int value;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        Text('$value', style: const TextStyle(fontSize: 18)),
        const SizedBox(width: 8),
        FilledButton.tonal(onPressed: onIncrement, child: const Text('+1')),
      ],
    );
  }
}
