import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'customer_form_screen.dart';
import 'job_detail_screen.dart';
import 'job_form_screen.dart';

class CustomerDetailScreen extends ConsumerWidget {
  const CustomerDetailScreen({super.key, required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataRevisionProvider);
    final db = ref.watch(dbProvider);
    final c = db.customer(customerId);
    if (c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(
          icon: Icons.search_off,
          title: 'Customer not found',
        ),
      );
    }
    final jobs = db.jobs(customerId: c.id).reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(c.name),
        actions: [
          IconButton(
            key: const ValueKey('edit-customer'),
            tooltip: 'Edit customer',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CustomerFormScreen(customerId: c.id),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('delete-customer'),
            tooltip: 'Delete customer',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _confirmDelete(context, ref, c),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (c.phone?.isNotEmpty == true)
            ListTile(
              leading: const Icon(Icons.phone_outlined),
              title: Text(c.phone!),
            ),
          if (c.email?.isNotEmpty == true)
            ListTile(
              leading: const Icon(Icons.email_outlined),
              title: Text(c.email!),
            ),
          if (c.address?.isNotEmpty == true)
            ListTile(
              leading: const Icon(Icons.place_outlined),
              title: Text(c.address!),
            ),
          if (c.notes?.isNotEmpty == true)
            ListTile(leading: const Icon(Icons.notes), title: Text(c.notes!)),
          const Divider(),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Jobs (${jobs.length})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton.icon(
                key: const ValueKey('book-for-customer'),
                icon: const Icon(Icons.add),
                label: const Text('Book'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => JobFormScreen(customerId: c.id),
                  ),
                ),
              ),
            ],
          ),
          if (jobs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('No jobs yet.'),
            ),
          for (final j in jobs)
            ListTile(
              key: ValueKey('cjob-${j.id}'),
              title: Text(formatDateTime(j.startsAt.toLocal())),
              subtitle: Text(db.service(j.serviceId)?.name ?? 'Job'),
              trailing: StatusChip(j.status),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => JobDetailScreen(jobId: j.id),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    Customer c,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${c.name}?'),
        content: const Text(
          'Their job history stays on the server but they will disappear from this list.',
        ),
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
      ref.write((r) => r.deleteCustomer(c.id));
      Navigator.of(context).pop();
    }
  }
}
