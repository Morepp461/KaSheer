import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:share_plus/share_plus.dart';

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

  Future<void> _viewReceipt(Map<String, Object?> sale) async {
    try {
      final receipt = await ref.read(localDatabaseProvider).getSaleReceipt(
            sale['id'] as String,
            widget.businessId,
          );
      if (!mounted) return;
      if (receipt == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Struk tidak ditemukan pada bisnis ini.')),
        );
        return;
      }
      final data = receipt['sale'] as Map<String, Object?>;
      final lines = (receipt['lines'] as List).cast<Map<String, Object?>>();
      final payments = (receipt['payments'] as List).cast<Map<String, Object?>>();
      final refunds = (receipt['refunds'] as List).cast<Map<String, Object?>>();
      final date = DateTime.tryParse(data['created_at_utc'] as String)?.toLocal();
      final dateLabel = date == null
          ? '-'
          : '${MaterialLocalizations.of(context).formatFullDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}';
      final receiptText = _receiptText(data, lines, payments, refunds, dateLabel);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Struk ${data['receipt_number']}'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(dateLabel, style: Theme.of(dialogContext).textTheme.bodySmall),
                  const Divider(height: 24),
                  ...lines.map((line) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(line['description_snapshot'] as String),
                                  Text(
                                    '${_formatReceiptQuantity(line)} × ${formatMoney(line['unit_price_minor'] as int, widget.currency)}',
                                    style: Theme.of(dialogContext).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(formatMoney(line['line_total_minor'] as int, widget.currency)),
                          ],
                        ),
                      )),
                  const Divider(),
                  _ReceiptTotal(label: 'Subtotal', amount: data['subtotal_minor'] as int, currency: widget.currency),
                  _ReceiptTotal(label: 'Diskon', amount: data['discount_minor'] as int, currency: widget.currency),
                  _ReceiptTotal(label: 'Pajak', amount: data['tax_minor'] as int, currency: widget.currency),
                  _ReceiptTotal(label: 'Total', amount: data['total_minor'] as int, currency: widget.currency, bold: true),
                  const SizedBox(height: 12),
                  Text('Pembayaran', style: Theme.of(dialogContext).textTheme.titleSmall),
                  ...payments.map((payment) => _ReceiptTotal(
                        label: payment['method'] as String,
                        amount: payment['amount_minor'] as int,
                        currency: widget.currency,
                      )),
                  if (refunds.isNotEmpty) ...[
                    const Divider(),
                    Text('Refund', style: Theme.of(dialogContext).textTheme.titleSmall),
                    ...refunds.map((refund) => _ReceiptTotal(
                          label: refund['reason'] as String,
                          amount: -(refund['amount_minor'] as int),
                          currency: widget.currency,
                        )),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Salinan struk dari data lokal KaSheer.',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Tutup'),
            ),
            FilledButton.icon(
              onPressed: () => SharePlus.instance.share(
                ShareParams(
                  title: 'Struk ${data['receipt_number']}',
                  text: receiptText,
                ),
              ),
              icon: const Icon(Icons.share_outlined),
              label: const Text('Bagikan struk'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Struk gagal dimuat: $error')),
        );
      }
    }
  }

  String _formatReceiptQuantity(Map<String, Object?> line) {
    final scaled = line['quantity_scaled'] as int;
    final scale = (line['quantity_scale'] as int?) ?? 1;
    return scale <= 1 ? scaled.toString() : (scaled / scale).toStringAsFixed(2);
  }

  String _receiptText(
    Map<String, Object?> sale,
    List<Map<String, Object?>> lines,
    List<Map<String, Object?>> payments,
    List<Map<String, Object?>> refunds,
    String dateLabel,
  ) {
    final buffer = StringBuffer()
      ..writeln('KASHEER')
      ..writeln('Struk: ${sale['receipt_number']}')
      ..writeln(dateLabel)
      ..writeln('--------------------------------');
    for (final line in lines) {
      buffer
        ..writeln(line['description_snapshot'])
        ..writeln(
          '${_formatReceiptQuantity(line)} x ${formatMoney(line['unit_price_minor'] as int, widget.currency)} = ${formatMoney(line['line_total_minor'] as int, widget.currency)}',
        );
    }
    buffer
      ..writeln('--------------------------------')
      ..writeln('Subtotal: ${formatMoney(sale['subtotal_minor'] as int, widget.currency)}')
      ..writeln('Diskon: ${formatMoney(sale['discount_minor'] as int, widget.currency)}')
      ..writeln('Pajak: ${formatMoney(sale['tax_minor'] as int, widget.currency)}')
      ..writeln('TOTAL: ${formatMoney(sale['total_minor'] as int, widget.currency)}')
      ..writeln('Pembayaran:');
    for (final payment in payments) {
      buffer.writeln(
        '${payment['method']}: ${formatMoney(payment['amount_minor'] as int, widget.currency)}',
      );
    }
    for (final refund in refunds) {
      buffer.writeln(
        'Refund (${refund['reason']}): -${formatMoney(refund['amount_minor'] as int, widget.currency)}',
      );
    }
    buffer.writeln('Salinan struk dari data lokal KaSheer.');
    return buffer.toString();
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
                onTap: () => _viewReceipt(sale),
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

class _ReceiptTotal extends StatelessWidget {
  const _ReceiptTotal({
    required this.label,
    required this.amount,
    required this.currency,
    this.bold = false,
  });

  final String label;
  final int amount;
  final String currency;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal),
              ),
            ),
            Text(
              formatMoney(amount, currency),
              style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal),
            ),
          ],
        ),
      );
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
          DropdownMenuItem(value: 'card', child: Text('Kartu')),
          DropdownMenuItem(value: 'other', child: Text('Metode lain')),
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
