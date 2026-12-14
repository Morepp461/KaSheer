import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/local_database.dart';

class ContactsPage extends ConsumerStatefulWidget {
  const ContactsPage({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends ConsumerState<ContactsPage> {
  List<Map<String, Object?>> _customers = [];
  List<Map<String, Object?>> _suppliers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(localDatabaseProvider);
    final customers = await db.listCustomers(widget.businessId);
    final suppliers = await db.listSuppliers(widget.businessId);
    if (mounted) setState(() { _customers = customers; _suppliers = suppliers; _loading = false; });
  }

  Future<void> _add(bool customer) async {
    final input = await showDialog<_ContactInput>(
      context: context,
      builder: (_) => _ContactDialog(customer: customer),
    );
    if (input == null) return;
    try {
      final db = ref.read(localDatabaseProvider);
      if (customer) {
        await db.createCustomer(
          id: const Uuid().v4(), businessId: widget.businessId,
          name: input.name, phone: input.phone, email: input.email, notes: input.extra,
        );
      } else {
        await db.createSupplier(
          id: const Uuid().v4(), businessId: widget.businessId,
          name: input.name, phone: input.phone, email: input.email, address: input.extra,
        );
      }
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Data gagal disimpan: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Pelanggan & Pemasok'),
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.people_outline), text: 'Pelanggan'),
            Tab(icon: Icon(Icons.local_shipping_outlined), text: 'Pemasok'),
          ]),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(children: [
                _ContactList(items: _customers, emptyText: 'Belum ada pelanggan.', onAdd: () => _add(true)),
                _ContactList(items: _suppliers, emptyText: 'Belum ada pemasok.', onAdd: () => _add(false)),
              ]),
      ),
    );
  }
}

class _ContactList extends StatelessWidget {
  const _ContactList({required this.items, required this.emptyText, required this.onAdd});
  final List<Map<String, Object?>> items;
  final String emptyText;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Stack(children: [
    ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      children: [
        if (items.isEmpty) Card(child: Padding(padding: const EdgeInsets.all(20), child: Text(emptyText))),
        ...items.map((item) => Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: Text(item['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text((item['phone'] as String?)?.isNotEmpty == true ? item['phone'] as String : (item['email'] as String? ?? '')),
          ),
        )),
      ],
    ),
    Positioned(
      right: 18,
      bottom: 18,
      child: FloatingActionButton.extended(
        onPressed: onAdd,
        icon: const Icon(Icons.add),
        label: const Text('Tambah'),
      ),
    ),
  ]);
}

class _ContactInput {
  const _ContactInput({required this.name, this.phone, this.email, this.extra});
  final String name;
  final String? phone;
  final String? email;
  final String? extra;
}

class _ContactDialog extends StatefulWidget {
  const _ContactDialog({required this.customer});
  final bool customer;

  @override
  State<_ContactDialog> createState() => _ContactDialogState();
}

class _ContactDialogState extends State<_ContactDialog> {
  final _key = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _extra = TextEditingController();

  @override
  void dispose() {
    _name.dispose(); _phone.dispose(); _email.dispose(); _extra.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.customer ? 'Tambah pelanggan' : 'Tambah pemasok'),
    content: SizedBox(width: 420, child: Form(
      key: _key,
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(controller: _name, decoration: const InputDecoration(labelText: 'Nama'), validator: (value) => value == null || value.trim().isEmpty ? 'Nama wajib diisi.' : null),
        const SizedBox(height: 10),
        TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Telepon (opsional)')),
        const SizedBox(height: 10),
        TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email (opsional)')),
        const SizedBox(height: 10),
        TextField(controller: _extra, maxLines: 2, decoration: InputDecoration(labelText: widget.customer ? 'Catatan (opsional)' : 'Alamat (opsional)')),
      ])),
    )),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(onPressed: () {
        if (!_key.currentState!.validate()) return;
        Navigator.pop(context, _ContactInput(
          name: _name.text.trim(),
          phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
          email: _email.text.trim().isEmpty ? null : _email.text.trim(),
          extra: _extra.text.trim().isEmpty ? null : _extra.text.trim(),
        ));
      }, child: const Text('Simpan')),
    ],
  );
}
