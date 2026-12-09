import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'customer_detail_screen.dart';
import 'customer_form_screen.dart';

class CustomerQuery extends Notifier<String> {
  @override
  String build() => '';
  void set(String q) => state = q;
}

final customerQueryProvider = NotifierProvider<CustomerQuery, String>(
  CustomerQuery.new,
);

/// Case-insensitive match on name, phone or email.
List<Customer> filterCustomers(List<Customer> all, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return all;
  return all
      .where(
        (c) =>
            c.name.toLowerCase().contains(q) ||
            (c.phone ?? '').contains(q) ||
            (c.email ?? '').toLowerCase().contains(q),
      )
      .toList();
}

class CustomersScreen extends ConsumerWidget {
  const CustomersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(customersProvider);
    final list = filterCustomers(all, ref.watch(customerQueryProvider));
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              key: const ValueKey('customer-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search customers',
                border: OutlineInputBorder(),
              ),
              onChanged: ref.read(customerQueryProvider.notifier).set,
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? EmptyState(
                    icon: Icons.people_outline,
                    title: all.isEmpty ? 'No customers yet' : 'No matches',
                    hint: all.isEmpty
                        ? 'Tap + to add your first customer.'
                        : null,
                  )
                : ListView.separated(
                    key: const ValueKey('customer-list'),
                    padding: const EdgeInsets.only(bottom: 88),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = list[i];
                      return ListTile(
                        key: ValueKey('customer-${c.id}'),
                        leading: CircleAvatar(
                          child: Text(c.name.characters.first.toUpperCase()),
                        ),
                        title: Text(c.name),
                        subtitle: Text(
                          [
                            if (c.phone?.isNotEmpty == true) c.phone!,
                            if (c.pending) 'not synced',
                          ].join(' · '),
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                CustomerDetailScreen(customerId: c.id),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        key: const ValueKey('add-customer'),
        tooltip: 'New customer',
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const CustomerFormScreen()),
        ),
        child: const Icon(Icons.person_add_alt),
      ),
    );
  }
}
