import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';
import '../widgets/common.dart';

class ServicesScreen extends ConsumerWidget {
  const ServicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    return Scaffold(
      body: services.isEmpty
          ? const EmptyState(
              icon: Icons.design_services_outlined,
              title: 'No services yet',
              hint: 'Add what you offer, with a duration and price.',
            )
          : ListView.separated(
              key: const ValueKey('service-list'),
              padding: const EdgeInsets.only(bottom: 88),
              itemCount: services.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final s = services[i];
                return Dismissible(
                  key: ValueKey('service-${s.id}'),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: Theme.of(context).colorScheme.errorContainer,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 16),
                    child: const Icon(Icons.delete_outline),
                  ),
                  onDismissed: (_) => ref.write((r) => r.deleteService(s.id)),
                  // Swiping is not the only way to delete: screen-reader users
                  // get a "Delete" action on the row (WCAG 2.5.1).
                  child: Semantics(
                    key: ValueKey('service-actions-${s.id}'),
                    container: true,
                    customSemanticsActions: {
                      CustomSemanticsAction(label: 'Delete ${s.name}'): () =>
                          ref.write((r) => r.deleteService(s.id)),
                    },
                    child: ListTile(
                      title: Text(s.name),
                      subtitle: Text(
                        [
                          formatDuration(s.durationMinutes),
                          formatMoney(s.priceCents),
                          if (s.pending) 'not synced',
                        ].join(' · '),
                      ),
                      onTap: () => _edit(context, ref, s),
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        key: const ValueKey('add-service'),
        tooltip: 'New service',
        onPressed: () => _edit(context, ref, null),
        child: const Icon(Icons.add),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, Service? s) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _ServiceSheet(service: s),
      );
}

class _ServiceSheet extends ConsumerStatefulWidget {
  const _ServiceSheet({this.service});
  final Service? service;

  @override
  ConsumerState<_ServiceSheet> createState() => _ServiceSheetState();
}

class _ServiceSheetState extends ConsumerState<_ServiceSheet> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.service?.name ?? '');
  late final _minutes = TextEditingController(
    text: '${widget.service?.durationMinutes ?? 60}',
  );
  late final _price = TextEditingController(
    text: widget.service == null ? '' : formatMoney(widget.service!.priceCents),
  );
  late final _description = TextEditingController(
    text: widget.service?.description ?? '',
  );

  @override
  void dispose() {
    for (final c in [_name, _minutes, _price, _description]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final minutes = int.parse(_minutes.text.trim());
    final price = parseMoney(_price.text)!;
    final desc = _description.text.trim().isEmpty
        ? null
        : _description.text.trim();
    final s = widget.service;
    if (s == null) {
      ref.write(
        (r) => r.addService(
          name: _name.text,
          description: desc,
          durationMinutes: minutes,
          priceCents: price,
        ),
      );
    } else {
      ref.write(
        (r) => r.updateService(
          s.copyWith(
            name: _name.text.trim(),
            description: desc,
            durationMinutes: minutes,
            priceCents: price,
          ),
        ),
      );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      16 + MediaQuery.of(context).viewInsets.bottom,
    ),
    child: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.service == null ? 'New service' : 'Edit service',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          TextFormField(
            key: const ValueKey('service-name'),
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name'),
            validator: (v) => validateRequired(v, 'Name'),
          ),
          TextFormField(
            key: const ValueKey('service-minutes'),
            controller: _minutes,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Duration (minutes)'),
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return n == null || n < 1 || n > 1440 ? 'Enter 1 to 1440' : null;
            },
          ),
          TextFormField(
            key: const ValueKey('service-price'),
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Price'),
            validator: (v) => parseMoney(v ?? '') == null
                ? 'Enter an amount like 49.90'
                : null,
          ),
          TextFormField(
            key: const ValueKey('service-description'),
            controller: _description,
            decoration: const InputDecoration(
              labelText: 'Description (optional)',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('save-service'),
            onPressed: _save,
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
