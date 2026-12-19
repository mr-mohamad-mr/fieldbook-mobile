import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'job_detail_screen.dart';
import 'job_form_screen.dart';

/// Selected calendar day (date part only, device-local).
class SelectedDay extends Notifier<DateTime> {
  @override
  DateTime build() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  void set(DateTime d) => state = DateTime(d.year, d.month, d.day);
  void shift(int days) =>
      state = DateTime(state.year, state.month, state.day + days);
}

final selectedDayProvider = NotifierProvider<SelectedDay, DateTime>(
  SelectedDay.new,
);

/// Jobs starting on [day] (device-local), earliest first.
List<Job> jobsOnDay(List<Job> jobs, DateTime day) {
  final from = DateTime(day.year, day.month, day.day);
  final to = DateTime(day.year, day.month, day.day + 1);
  return jobs
      .where(
        (j) =>
            !j.startsAt.toLocal().isBefore(from) &&
            j.startsAt.toLocal().isBefore(to),
      )
      .toList()
    ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
}

class CalendarScreen extends ConsumerWidget {
  const CalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    final jobs = jobsOnDay(ref.watch(jobsProvider), day);
    final customers = {for (final c in ref.watch(customersProvider)) c.id: c};
    final services = {for (final s in ref.watch(servicesProvider)) s.id: s};
    final clashing = <String>{
      for (final p in overlappingPairs(jobs)) ...[p.$1.id, p.$2.id],
    };

    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('prev-day'),
                  tooltip: 'Previous day',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () =>
                      ref.read(selectedDayProvider.notifier).shift(-1),
                ),
                Expanded(
                  child: TextButton(
                    key: const ValueKey('pick-day'),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: day,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (d != null) {
                        ref.read(selectedDayProvider.notifier).set(d);
                      }
                    },
                    child: Text(
                      formatDayLong(day),
                      key: const ValueKey('day-title'),
                      // Screen readers hear what the button does, not just a date.
                      semanticsLabel: '${formatDayLong(day)}, choose a day',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('next-day'),
                  tooltip: 'Next day',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () =>
                      ref.read(selectedDayProvider.notifier).shift(1),
                ),
                IconButton(
                  tooltip: 'Today',
                  icon: const Icon(Icons.today),
                  onPressed: () {
                    final n = DateTime.now();
                    ref.read(selectedDayProvider.notifier).set(n);
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: jobs.isEmpty
                ? const EmptyState(
                    icon: Icons.event_available,
                    title: 'Nothing booked',
                    hint: 'Tap + to add a job for this day.',
                  )
                : ListView.separated(
                    key: const ValueKey('job-list'),
                    padding: const EdgeInsets.only(bottom: 88),
                    itemCount: jobs.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final j = jobs[i];
                      final c = customers[j.customerId];
                      final s = services[j.serviceId];
                      return ListTile(
                        key: ValueKey('job-${j.id}'),
                        // Two stacked times read as one phrase: "09:00 to 10:30".
                        leading: Semantics(
                          label:
                              '${formatTime(j.startsAt.toLocal())} to ${formatTime(j.endsAt.toLocal())}',
                          excludeSemantics: true,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                formatTime(j.startsAt.toLocal()),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                formatTime(j.endsAt.toLocal()),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        title: Text(
                          j.title?.isNotEmpty == true
                              ? j.title!
                              : (s?.name ?? 'Job'),
                        ),
                        subtitle: Text(
                          [
                            c?.name ?? 'Unknown customer',
                            if (j.pending) 'not synced',
                            if (clashing.contains(j.id) && j.status.isActive)
                              'overlaps another job',
                          ].join(' · '),
                        ),
                        trailing: StatusChip(j.status),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => JobDetailScreen(jobId: j.id),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        key: const ValueKey('add-job'),
        tooltip: 'New job',
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => JobFormScreen(initialDay: day),
          ),
        ),
        child: const Icon(Icons.add),
      ),
    );
  }
}
