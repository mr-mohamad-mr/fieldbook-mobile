import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'job_form_screen.dart';

String actionLabel(JobStatus s) => switch (s) {
  JobStatus.scheduled => 'Back to scheduled',
  JobStatus.enRoute => 'Start driving',
  JobStatus.inProgress => 'Start work',
  JobStatus.completed => 'Mark completed',
  JobStatus.cancelled => 'Cancel job',
};

class JobDetailScreen extends ConsumerWidget {
  const JobDetailScreen({super.key, required this.jobId});
  final String jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataRevisionProvider);
    final db = ref.watch(dbProvider);
    final job = db.job(jobId);
    if (job == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.search_off, title: 'Job not found'),
      );
    }
    final customer = db.customer(job.customerId);
    final service = db.service(job.serviceId);
    // Forward steps first, cancel last.
    final next = job.status.next.toList()
      ..sort(
        (a, b) => (a == JobStatus.cancelled ? 1 : 0).compareTo(
          b == JobStatus.cancelled ? 1 : 0,
        ),
      );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          job.title?.isNotEmpty == true ? job.title! : (service?.name ?? 'Job'),
        ),
        actions: [
          if (job.status.isActive)
            IconButton(
              key: const ValueKey('edit-job'),
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => JobFormScreen(jobId: job.id),
                ),
              ),
            ),
          IconButton(
            key: const ValueKey('delete-job'),
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _confirmDelete(context, ref, job),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              StatusChip(job.status),
              const SizedBox(width: 8),
              if (job.pending)
                const Text('Waiting to sync', key: ValueKey('pending-label')),
            ],
          ),
          const SizedBox(height: 16),
          _Row(
            Icons.schedule,
            '${formatDay(job.startsAt.toLocal())}, ${formatRange(job.startsAt.toLocal(), job.endsAt.toLocal())}',
          ),
          _Row(Icons.person_outline, customer?.name ?? 'Unknown customer'),
          if (customer?.phone?.isNotEmpty == true)
            _Row(Icons.phone_outlined, customer!.phone!),
          if (service != null)
            _Row(
              Icons.design_services_outlined,
              '${service.name} · ${formatDuration(service.durationMinutes)} · ${formatMoney(service.priceCents)}',
            ),
          if (job.location?.isNotEmpty == true)
            _Row(Icons.place_outlined, job.location!),
          if (job.notes?.isNotEmpty == true) _Row(Icons.notes, job.notes!),
          const SizedBox(height: 24),
          if (next.isEmpty)
            Text(
              'This job is ${statusLabel(job.status).toLowerCase()}; its status can no longer change.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final s in next)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: s == JobStatus.cancelled
                    ? OutlinedButton(
                        key: ValueKey('to-${s.wire}'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Theme.of(context).colorScheme.error,
                        ),
                        onPressed: () => _confirmCancel(context, ref, job),
                        child: Text(actionLabel(s)),
                      )
                    : FilledButton(
                        key: ValueKey('to-${s.wire}'),
                        onPressed: () =>
                            ref.write((r) => r.changeStatus(job.id, s)),
                        child: Text(actionLabel(s)),
                      ),
              ),
        ],
      ),
    );
  }

  Future<void> _confirmCancel(
    BuildContext context,
    WidgetRef ref,
    Job job,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this job?'),
        content: const Text(
          'The time slot is freed and the job cannot be reopened.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            key: const ValueKey('confirm-cancel'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel job'),
          ),
        ],
      ),
    );
    if (ok == true) {
      ref.write((r) => r.changeStatus(job.id, JobStatus.cancelled));
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    Job job,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this job?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            key: const ValueKey('confirm-delete'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      ref.write((r) => r.deleteJob(job.id));
      Navigator.of(context).pop();
    }
  }
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
