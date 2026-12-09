import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';
import '../widgets/common.dart';

String resolutionText(LocalConflict c) => switch (c.resolution) {
  'client_wins' => 'Your edit was applied',
  'server_wins' => 'The newer server version was kept',
  'rejected' => 'The server refused this change',
  _ => c.resolution,
};

class ConflictsScreen extends ConsumerWidget {
  const ConflictsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conflicts = ref.watch(conflictsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync conflicts'),
        actions: [
          if (conflicts.isNotEmpty)
            TextButton(
              key: const ValueKey('clear-conflicts'),
              onPressed: () {
                ref.read(dbProvider).clearConflicts();
                ref.read(dataRevisionProvider.notifier).bump();
              },
              child: const Text('Clear'),
            ),
        ],
      ),
      body: conflicts.isEmpty
          ? const EmptyState(
              icon: Icons.check_circle_outline,
              title: 'No conflicts',
              hint: 'When two devices edit the same record, what happened is listed here.',
            )
          : ListView.separated(
              key: const ValueKey('conflict-list'),
              itemCount: conflicts.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final c = conflicts[i];
                return ListTile(
                  title: Text('${c.entity.name} · ${resolutionText(c)}'),
                  subtitle: Text(
                    [
                      c.reason,
                      if (c.fields.isNotEmpty) 'fields: ${c.fields.join(', ')}',
                      formatDateTime(c.createdAt.toLocal()),
                    ].join('\n'),
                  ),
                  isThreeLine: true,
                );
              },
            ),
    );
  }
}
