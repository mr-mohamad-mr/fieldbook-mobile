import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';
import '../widgets/common.dart';

/// Create a job, or edit one when [jobId] is given.
class JobFormScreen extends ConsumerStatefulWidget {
  const JobFormScreen({
    super.key,
    this.jobId,
    this.initialDay,
    this.customerId,
  });
  final String? jobId;
  final DateTime? initialDay;
  final String? customerId;

  @override
  ConsumerState<JobFormScreen> createState() => _JobFormScreenState();
}

class _JobFormScreenState extends ConsumerState<JobFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _location = TextEditingController();
  final _notes = TextEditingController();
  String? _customerId;
  String? _serviceId;
  late DateTime _start;
  int? _minutes; // null = use the service's duration

  Job? get _existing =>
      widget.jobId == null ? null : ref.read(dbProvider).job(widget.jobId!);

  @override
  void initState() {
    super.initState();
    final j = _existing;
    final day = widget.initialDay ?? DateTime.now();
    _start = j?.startsAt.toLocal() ?? DateTime(day.year, day.month, day.day, 9);
    _customerId = j?.customerId ?? widget.customerId;
    _serviceId = j?.serviceId;
    _title.text = j?.title ?? '';
    _location.text = j?.location ?? '';
    _notes.text = j?.notes ?? '';
    if (j != null) _minutes = j.endsAt.difference(j.startsAt).inMinutes;
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null) {
      setState(
        () => _start = DateTime(
          d.year,
          d.month,
          d.day,
          _start.hour,
          _start.minute,
        ),
      );
    }
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_start),
    );
    if (t != null) {
      setState(
        () => _start = DateTime(
          _start.year,
          _start.month,
          _start.day,
          t.hour,
          t.minute,
        ),
      );
    }
  }

  void _save({bool allowOverlap = false}) {
    if (!_form.currentState!.validate()) return;
    final services = {for (final s in ref.read(servicesProvider)) s.id: s};
    final minutes = _minutes ?? services[_serviceId]!.durationMinutes;
    final end = _start.add(Duration(minutes: minutes));
    try {
      final existing = _existing;
      if (existing == null) {
        ref.write(
          (r) => r.addJob(
            customerId: _customerId!,
            serviceId: _serviceId!,
            title: _title.text.trim().isEmpty ? null : _title.text.trim(),
            startsAt: _start.toUtc(),
            endsAt: end.toUtc(),
            location: _location.text.trim().isEmpty
                ? null
                : _location.text.trim(),
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
            allowOverlap: allowOverlap,
          ),
        );
      } else {
        ref.write(
          (r) => r.updateJob(
            existing.copyWith(
              customerId: _customerId,
              serviceId: _serviceId,
              title: _title.text.trim(),
              startsAt: _start.toUtc(),
              endsAt: end.toUtc(),
              location: _location.text.trim(),
              notes: _notes.text.trim(),
            ),
            allowOverlap: allowOverlap,
          ),
        );
      }
      Navigator.of(context).pop();
    } on OverlapException catch (e) {
      _askOverlap(e);
    } on ArgumentError catch (e) {
      showSnack(context, '${e.message}');
    }
  }

  Future<void> _askOverlap(OverlapException e) async {
    final customers = {
      for (final c in ref.read(customersProvider)) c.id: c.name,
    };
    final names = e.conflicts
        .map(
          (j) =>
              '${formatRange(j.startsAt.toLocal(), j.endsAt.toLocal())} ${customers[j.customerId] ?? ''}',
        )
        .join('\n');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Time slot is taken'),
        content: Text('This overlaps:\n$names'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Change time'),
          ),
          FilledButton(
            key: const ValueKey('book-anyway'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Book anyway'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) _save(allowOverlap: true);
  }

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(customersProvider);
    final services = ref.watch(servicesProvider);
    final editing = widget.jobId != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit job' : 'New job')),
      body: customers.isEmpty || services.isEmpty
          ? EmptyState(
              icon: Icons.info_outline,
              title: 'Add a customer and a service first',
              hint: customers.isEmpty && services.isEmpty
                  ? 'You need at least one of each to book a job.'
                  : customers.isEmpty
                  ? 'No customers yet.'
                  : 'No services yet.',
            )
          : Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  DropdownButtonFormField<String>(
                    key: const ValueKey('customer'),
                    initialValue: _customerId,
                    decoration: const InputDecoration(labelText: 'Customer'),
                    items: [
                      for (final c in customers)
                        DropdownMenuItem(value: c.id, child: Text(c.name)),
                    ],
                    onChanged: (v) => setState(() => _customerId = v),
                    validator: (v) => v == null ? 'Choose a customer' : null,
                  ),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('service'),
                    initialValue: _serviceId,
                    decoration: const InputDecoration(labelText: 'Service'),
                    items: [
                      for (final s in services)
                        DropdownMenuItem(
                          value: s.id,
                          child: Text(
                            '${s.name} · ${formatDuration(s.durationMinutes)}',
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() {
                      _serviceId = v;
                      if (!editing) _minutes = null;
                    }),
                    validator: (v) => v == null ? 'Choose a service' : null,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('pick-date'),
                          icon: const Icon(Icons.event),
                          label: Text(formatDayLong(_start)),
                          onPressed: _pickDate,
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const ValueKey('pick-time'),
                        icon: const Icon(Icons.schedule),
                        label: Text(formatTime(_start)),
                        onPressed: _pickTime,
                      ),
                    ],
                  ),
                  TextFormField(
                    key: const ValueKey('title'),
                    controller: _title,
                    decoration: const InputDecoration(
                      labelText: 'Title (optional)',
                    ),
                  ),
                  TextFormField(
                    key: const ValueKey('location'),
                    controller: _location,
                    decoration: const InputDecoration(
                      labelText: 'Location (optional)',
                    ),
                  ),
                  TextFormField(
                    key: const ValueKey('notes'),
                    controller: _notes,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const ValueKey('save-job'),
                    onPressed: _save,
                    child: Text(editing ? 'Save changes' : 'Book job'),
                  ),
                ],
              ),
            ),
    );
  }
}
