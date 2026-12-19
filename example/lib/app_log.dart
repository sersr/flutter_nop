import 'package:flutter_nop/flutter_nop.dart';
import 'package:material_ui/material_ui.dart';

enum LogKind { route, provider, state, system }

extension LogKindStyle on LogKind {
  String get label => switch (this) {
    LogKind.route => 'ROUTE',
    LogKind.provider => 'PROVIDER',
    LogKind.state => 'STATE',
    LogKind.system => 'SYSTEM',
  };

  Color get background => switch (this) {
    LogKind.route => const Color(0xFFE3F2FD),
    LogKind.provider => const Color(0xFFF3E5F5),
    LogKind.state => const Color(0xFFE8F5E9),
    LogKind.system => const Color(0xFFECEFF1),
  };

  Color get foreground => switch (this) {
    LogKind.route => const Color(0xFF1565C0),
    LogKind.provider => const Color(0xFF6A1B9A),
    LogKind.state => const Color(0xFF2E7D32),
    LogKind.system => const Color(0xFF455A64),
  };
}

class LogEntry {
  LogEntry(this.kind, this.message) : time = DateTime.now();

  final DateTime time;
  final LogKind kind;
  final String message;

  String get timestamp {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }
}

final appLogs = <LogEntry>[].val.aList;

class AppLog {
  static const int maxEntries = 300;

  static AList<LogEntry> get entries => appLogs;

  static void add(LogKind kind, String message) {
    appLogs.add(LogEntry(kind, message));
    if (appLogs.length > maxEntries) {
      appLogs.removeRange(0, appLogs.length - maxEntries);
    }
    debugPrint('[${kind.label}] $message');
  }

  static void clear() => appLogs.clear();
}

/// Fixed log panel rendered above every page; collapses to a small pill.
class LogOverlay extends StatefulWidget {
  const LogOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<LogOverlay> createState() => _LogOverlayState();
}

class _LogOverlayState extends State<LogOverlay> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth < 560
                  ? constraints.maxWidth
                  : 560.0;
              return Align(
                alignment: Alignment.bottomRight,
                child: SizedBox(
                  width: width,
                  child: Ns((context, ref) {
                    final entries = appLogs.watchRef(ref);
                    return _expanded
                        ? _ExpandedLogPanel(
                            entries: entries,
                            onCollapse: () =>
                                setState(() => _expanded = false),
                          )
                        : Align(
                            alignment: Alignment.centerRight,
                            child: _CollapsedLogBar(
                              count: entries.length,
                              onExpand: () => setState(() => _expanded = true),
                            ),
                          );
                  }),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CollapsedLogBar extends StatelessWidget {
  const _CollapsedLogBar({required this.count, required this.onExpand});

  final int count;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 6,
      color: scheme.inverseSurface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onExpand,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.terminal, size: 18, color: scheme.onInverseSurface),
              const SizedBox(width: 8),
              Text(
                'Logs ($count)',
                style: TextStyle(
                  color: scheme.onInverseSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.expand_less,
                size: 18,
                color: scheme.onInverseSurface,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExpandedLogPanel extends StatelessWidget {
  const _ExpandedLogPanel({required this.entries, required this.onCollapse});

  final List<LogEntry> entries;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = entries.reversed.toList();
    return Material(
      elevation: 10,
      color: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            color: scheme.secondaryContainer,
            padding: const EdgeInsets.only(left: 12, right: 4),
            child: Row(
              children: [
                Icon(
                  Icons.terminal,
                  size: 16,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 6),
                Text(
                  'Event log (${entries.length})',
                  style: TextStyle(
                    color: scheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: AppLog.clear,
                  child: const Text('Clear'),
                ),
                IconButton(
                  key: const ValueKey('collapse-log'),
                  onPressed: onCollapse,
                  icon: const Icon(Icons.expand_more),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 240,
            child: items.isEmpty
                ? const Center(child: Text('No logs yet'))
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.timestamp,
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurfaceVariant,
                                fontFamily: 'monospace',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: item.kind.background,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                item.kind.label,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: item.kind.foreground,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                item.message,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}