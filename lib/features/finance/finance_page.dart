import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/local_database.dart';

class FinancePage extends ConsumerStatefulWidget {
  const FinancePage({super.key, required this.businessId, required this.outletId, required this.currency});
  final String businessId;
  final String outletId;
  final String currency;

  @override
  ConsumerState<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends ConsumerState<FinancePage> {
  List<Map<String, Object?>> _expenses = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await ref.read(localDatabaseProvider).listExpenses(widget.businessId);
    if (mounted) setState(() { _expenses = rows; _loading = false; });
  }

  Future<void> _addExpense() async {
    final input = await showDialog<_ExpenseInput>(
      context: context,
      builder: (_) => _ExpenseDialog(currency: widget.currency),
    );
    if (input == null) return;
    try {
      await ref.read(localDatabaseProvider).createExpense(
        expenseId: const Uuid().v4(),
        businessId: widget.businessId,
        outletId: widget.outletId,
        category: input.category,
        description: input.description,
        amountMinor: input.amountMinor,
        currencyCode: widget.currency,
        paymentMethod: input.paymentMethod,
        eventId: const Uuid().v4(),
      );
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pengeluaran berhasil dicatat.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Pengeluaran gagal dicatat: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addExpense,
        icon: const Icon(Icons.add),
        label: const Text('Catat pengeluaran'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
          children: [
            Text('Keuangan', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            const Text('Catatan pengeluaran lokal dan jejak audit.'),
            const SizedBox(height: 18),
            if (_loading) const Center(child: CircularProgressIndicator()),
            if (!_loading && _expenses.isEmpty)
              const Card(child: Padding(padding: EdgeInsets.all(22), child: Text('Belum ada pengeluaran yang dicatat.'))),
            ..._expenses.map((expense) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.receipt_outlined)),
                title: Text(expense['description'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${expense['category']} · ${expense['occurred_at_utc']}'),
                trailing: Text(
                  formatMoney(expense['amount_minor'] as int, widget.currency),
                  style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.bold),
                ),
              ),
            )),
          ],
        ),
      ),
    );
  }
}

class _ExpenseInput {
  const _ExpenseInput({required this.category, required this.description, required this.amountMinor, required this.paymentMethod});
  final String category;
  final String description;
  final int amountMinor;
  final String paymentMethod;
}

class _ExpenseDialog extends StatefulWidget {
  const _ExpenseDialog({required this.currency});
  final String currency;

  @override
  State<_ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<_ExpenseDialog> {
  final _key = GlobalKey<FormState>();
  final _description = TextEditingController();
  final _amount = TextEditingController();
  String _category = 'operational';
  String _payment = 'cash';
  String? _error;

  @override
  void dispose() { _description.dispose(); _amount.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Catat pengeluaran'),
    content: SizedBox(width: 420, child: Form(
      key: _key,
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(controller: _description, decoration: const InputDecoration(labelText: 'Deskripsi'), validator: (v) => v == null || v.trim().isEmpty ? 'Wajib diisi.' : null),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _category,
          decoration: const InputDecoration(labelText: 'Kategori'),
          items: const [
            DropdownMenuItem(value: 'operational', child: Text('Operasional')),
            DropdownMenuItem(value: 'utilities', child: Text('Utilitas')),
            DropdownMenuItem(value: 'supplies', child: Text('Perlengkapan')),
            DropdownMenuItem(value: 'transport', child: Text('Transportasi')),
            DropdownMenuItem(value: 'maintenance', child: Text('Perawatan')),
            DropdownMenuItem(value: 'other', child: Text('Lainnya')),
          ],
          onChanged: (value) => setState(() => _category = value ?? 'operational'),
        ),
        const SizedBox(height: 12),
        TextFormField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Nominal (${widget.currency})'), validator: (v) => v == null || v.trim().isEmpty ? 'Wajib diisi.' : null),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _payment,
          decoration: const InputDecoration(labelText: 'Metode pembayaran'),
          items: const [
            DropdownMenuItem(value: 'cash', child: Text('Tunai (mengurangi kas shift)')),
            DropdownMenuItem(value: 'bank_transfer', child: Text('Transfer bank')),
            DropdownMenuItem(value: 'card', child: Text('Kartu')),
            DropdownMenuItem(value: 'other', child: Text('Lainnya')),
          ],
          onChanged: (value) => setState(() => _payment = value ?? 'cash'),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ])),
    )),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(onPressed: () {
        if (!_key.currentState!.validate()) return;
        try {
          final amount = parseMoneyToMinor(_amount.text, widget.currency);
          if (amount <= 0) { setState(() => _error = 'Nominal harus lebih dari nol.'); return; }
          Navigator.pop(context, _ExpenseInput(
            category: _category, description: _description.text.trim(),
            amountMinor: amount, paymentMethod: _payment,
          ));
        } catch (error) { setState(() => _error = error.toString()); }
      }, child: const Text('Simpan')),
    ],
  );
}
