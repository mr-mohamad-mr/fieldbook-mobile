import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';

String? _nullIfBlank(String s) => s.trim().isEmpty ? null : s.trim();

class CustomerFormScreen extends ConsumerStatefulWidget {
  const CustomerFormScreen({super.key, this.customerId});
  final String? customerId;

  @override
  ConsumerState<CustomerFormScreen> createState() => _CustomerFormScreenState();
}

class _CustomerFormScreenState extends ConsumerState<CustomerFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _notes = TextEditingController();

  @override
  void initState() {
    super.initState();
    final c = widget.customerId == null
        ? null
        : ref.read(dbProvider).customer(widget.customerId!);
    if (c != null) {
      _name.text = c.name;
      _phone.text = c.phone ?? '';
      _email.text = c.email ?? '';
      _address.text = c.address ?? '';
      _notes.text = c.notes ?? '';
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _address, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final id = widget.customerId;
    if (id == null) {
      ref.write(
        (r) => r.addCustomer(
          name: _name.text,
          phone: _nullIfBlank(_phone.text),
          email: _nullIfBlank(_email.text),
          address: _nullIfBlank(_address.text),
          notes: _nullIfBlank(_notes.text),
        ),
      );
    } else {
      final cur = ref.read(dbProvider).customer(id)!;
      ref.write(
        (r) => r.updateCustomer(
          Customer(
            id: id,
            name: _name.text,
            phone: _nullIfBlank(_phone.text),
            email: _nullIfBlank(_email.text),
            address: _nullIfBlank(_address.text),
            notes: _nullIfBlank(_notes.text),
            version: cur.version,
          ),
        ),
      );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.customerId != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit customer' : 'New customer')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              key: const ValueKey('name'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => validateRequired(v, 'Name'),
            ),
            TextFormField(
              key: const ValueKey('phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone'),
            ),
            TextFormField(
              key: const ValueKey('email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
              validator: validateEmail,
            ),
            TextFormField(
              key: const ValueKey('address'),
              controller: _address,
              decoration: const InputDecoration(labelText: 'Address'),
            ),
            TextFormField(
              key: const ValueKey('notes'),
              controller: _notes,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Notes'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('save-customer'),
              onPressed: _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
