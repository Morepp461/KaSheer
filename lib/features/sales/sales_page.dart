import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/local_database.dart';

class SalesPage extends ConsumerStatefulWidget {
  const SalesPage({super.key, required this.businessId, required this.outletId, required this.currency});
  final String businessId;
  final String outletId;
  final String currency;

  @override
  ConsumerState<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends ConsumerState<SalesPage> {
  bool _loading = true;
  List<Map<String, Object?>> _sales = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await ref.read(localDatabaseProvider).listSales(widget.businessId);
    if (mounted) setState(() { _sales = rows; _loading = false; });
  }

  Future<void> _refund(Map<String, Object?> sale) async {
    final request = await showDialog<_RefundRequest>(
      context: context,
      builder: (_) => const _RefundDialog(),
    );
    if (request == null) return;
    try {
      await ref.read(localDatabaseProvider).refundSale(
        refundId: const Uuid().v4(),
        saleId: sale['id'] as String,
        businessId: widget.businessId,
        outletId: widget.outletId,
        reason: request.reason,
        refundMethod: request.method,
        restockItems: request.restock,
        eventId: const Uuid().v4(),
      );
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Refund penuh berhasil dicatat.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Refund gagal: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Riwayat penjualan', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text('Transaksi yang tersimpan di perangkat ini.'),
          const SizedBox(height: 18),
          if (_loading) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())),
          if (!_loading && _sales.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(22), child: Text('Belum ada transaksi. Penjualan baru akan muncul di sini.'))),
          ..._sales.map((sale) {
            final date = DateTime.tryParse(sale['created_at_utc'] as String)?.toLocal();
            final formattedDate = date == null ? '-' : MaterialLocalizations.of(context).formatShortDate(date);
            final formattedTime = date == null ? '' : TimeOfDay.fromDateTime(date).format(context);
            final status = sale['status'] as String;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.receipt_long)),
                title: Text(sale['receipt_number'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('$formattedDate · $formattedTime · ${status.toUpperCase()}'),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(
                    formatMoney(sale['total_minor'] as int, widget.currency),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (status == 'completed')
                    TextButton(
                      onPressed: () => _refund(sale),
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
                      child: const Text('Refund'),
                    ),
                ]),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _RefundRequest {
  const _RefundRequest({required this.reason, required this.method, required this.restock});
  final String reason;
  final String method;
  final bool restock;
}

class _RefundDialog extends StatefulWidget {
  const _RefundDialog();

  @override
  State<_RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<_RefundDialog> {
  final _reason = TextEditingController();
  String _method = 'cash';
  bool _restock = true;
  String? _error;

  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Refund penuh'),
    content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('Versi ini hanya mendukung refund seluruh transaksi. Fakta penjualan asli tetap disimpan.'),
      const SizedBox(height: 12),
      TextField(controller: _reason, maxLines: 2, decoration: InputDecoration(labelText: 'Alasan refund', errorText: _error)),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _method,
        decoration: const InputDecoration(labelText: 'Metode pengembalian dana'),
        items: const [
          DropdownMenuItem(value: 'cash', child: Text('Tunai (memerlukan shift terbuka)')),
          DropdownMenuItem(value: 'bank_transfer', child: Text('Transfer bank')),
        ],
        onChanged: (value) => setState(() => _method = value ?? 'cash'),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _restock,
        onChanged: (value) => setState(() => _restock = value),
        title: const Text('Kembalikan barang ke stok'),
      ),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(onPressed: () {
        if (_reason.text.trim().isEmpty) { setState(() => _error = 'Alasan refund wajib diisi.'); return; }
        Navigator.pop(context, _RefundRequest(reason: _reason.text.trim(), method: _method, restock: _restock));
      }, child: const Text('Konfirmasi refund')),
    ],
  );
}
