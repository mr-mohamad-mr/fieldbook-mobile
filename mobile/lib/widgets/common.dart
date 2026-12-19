import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';

String statusLabel(JobStatus s) => switch (s) {
  JobStatus.scheduled => 'Scheduled',
  JobStatus.enRoute => 'En route',
  JobStatus.inProgress => 'In progress',
  JobStatus.completed => 'Completed',
  JobStatus.cancelled => 'Cancelled',
};

Color statusColor(BuildContext context, JobStatus s) {
  final scheme = Theme.of(context).colorScheme;
  return switch (s) {
    JobStatus.scheduled => scheme.primary,
    JobStatus.enRoute => Colors.orange.shade700,
    JobStatus.inProgress => Colors.blue.shade700,
    JobStatus.completed => Colors.green.shade700,
    JobStatus.cancelled => scheme.outline,
  };
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final JobStatus status;

  @override
  Widget build(BuildContext context) {
    final color = statusColor(context, status);
    return Chip(
      key: ValueKey('status-${status.wire}'),
      label: Text(statusLabel(status)),
      labelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
      side: BorderSide(color: color),
      backgroundColor: color.withValues(alpha: 0.08),
      visualDensity: VisualDensity.compact,
    );
  }
}

/// Shows sync state and how many edits are waiting; tap to sync now.
class SyncBanner extends ConsumerWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncControllerProvider);
    final pending = ref.watch(pendingCountProvider);
    final offline = sync.lastReport?.offline ?? false;
    final text = sync.syncing
        ? 'Syncing…'
        : pending > 0
        ? '$pending change${pending == 1 ? '' : 's'} waiting · ${sync.message}'
        : sync.message;
    return Material(
      color: offline
          ? Colors.orange.shade100
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      // A button to screen readers, and a live region so a change in sync
      // state ("Offline", "Synced") is announced without moving focus.
      child: Semantics(
        key: const ValueKey('sync-banner-semantics'),
        container: true,
        button: true,
        liveRegion: true,
        label: offline ? 'Offline. $text' : text,
        hint: 'Sync now',
        excludeSemantics: true,
        onTap: () => ref.read(syncControllerProvider.notifier).sync(),
        child: InkWell(
          key: const ValueKey('sync-banner'),
          onTap: () => ref.read(syncControllerProvider.notifier).sync(),
          // Tall enough to be a comfortable touch target (48 dp).
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    offline ? Icons.cloud_off : Icons.cloud_done_outlined,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      text,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (sync.syncing)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
  });
  final IconData icon;
  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Decorative: the title says the same thing.
          ExcludeSemantics(
            child: Icon(
              icon,
              size: 48,
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(hint!, textAlign: TextAlign.center),
          ],
        ],
      ),
    ),
  );
}

void showSnack(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
