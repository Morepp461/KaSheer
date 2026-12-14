import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/local_database.dart';
import 'report_csv_exporter.dart';

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({
    super.key,
    required this.businessId,
    required this.outletId,
    required this.currency,
  });

  final String businessId;
  final String outletId;
  final String currency;

  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  Map<String, Object?> _sales = {};
  Map<String, int> _sync = {};
  List<Map<String, Object?>> _payments = [];
  List<Map<String, Object?>> _stock = [];
  List<Map<String, Object?>> _movements = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = ref.read(localDatabaseProvider);
      final results = await Future.wait([
        db.getSalesPaymentReport(widget.businessId),
        db.getStockReport(widget.businessId, widget.outletId),
        db.listRecentInventoryMovements(widget.businessId, widget.outletId),
        db.getSyncSummary(widget.businessId),
      ]);
      final sales = results[0] as Map<String, Object?>;
      if (!mounted) return;
      setState(() {
        _sales = sales;
        _payments = (sales['paymentsByMethod'] as List)
            .cast<Map<String, Object?>>();
        _stock = (results[1] as List).cast<Map<String, Object?>>();
        _movements = (results[2] as List).cast<Map<String, Object?>>();
        _sync = results[3] as Map<String, int>;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _shareCsv() async {
    try {
      final csv = ReportCsvExporter.build(
        businessId: widget.businessId,
        currency: widget.currency,
        sales: _sales,
        payments: _payments,
        stock: _stock,
        movements: _movements,
        exportedAtUtc: DateTime.now().toUtc(),
      );
      final directory = await getTemporaryDirectory();
      final timestamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
      final file = File('${directory.path}/kasheer-report-$timestamp.csv');
      await file.writeAsString(csv, flush: true);
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'text/csv')],
        title: 'Ekspor laporan KaSheer',
        text: 'Laporan ini berisi data lokal perangkat saat diekspor.',
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ekspor laporan gagal: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final gross = (_sales['grossSales'] as int?) ?? 0;
    final refunds = (_sales['refunds'] as int?) ?? 0;
    final net = (_sales['netSales'] as int?) ?? 0;
    final salesCount = (_sales['salesCount'] as int?) ?? 0;
    final pending = (_sync['pending'] ?? 0) + (_sync['sending'] ?? 0);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Laporan bisnis',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
              IconButton(
                tooltip: 'Ekspor CSV',
                onPressed: _loading || _error != null ? null : _shareCsv,
                icon: const Icon(Icons.file_download_outlined),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Ringkasan penjualan, pembayaran, dan persediaan.'),
          const SizedBox(height: 14),
          Card(
            child: ListTile(
              leading: const Icon(Icons.phonelink),
              title: const Text('Sumber data: perangkat ini'),
              subtitle: Text(
                pending == 0
                    ? 'Belum ada event lokal yang menunggu sinkronisasi. Data perangkat lain tidak otomatis digabungkan.'
                    : '$pending event lokal belum mendapat acknowledgement. Data perangkat lain belum tentu tercakup.',
              ),
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Laporan gagal dimuat: $_error'),
              ),
            ),
          if (!_loading && _error == null) ...[
            const SizedBox(height: 10),
            Text(
              'Penjualan sepanjang data tersimpan',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth > 650 ? 3 : 1;
                return GridView.count(
                  crossAxisCount: columns,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: columns == 1 ? 3.3 : 1.7,
                  children: [
                    _ReportMetric(
                      title: 'Penjualan kotor',
                      value: formatMoney(gross, widget.currency),
                      icon: Icons.trending_up,
                    ),
                    _ReportMetric(
                      title: 'Refund tercatat',
                      value: formatMoney(refunds, widget.currency),
                      icon: Icons.assignment_return,
                    ),
                    _ReportMetric(
                      title: 'Penjualan bersih',
                      value: formatMoney(net, widget.currency),
                      icon: Icons.account_balance,
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            Text('Jumlah transaksi: $salesCount'),
            const SizedBox(height: 22),
            Text(
              'Pembayaran bersih per metode',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            if (_payments.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Belum ada pembayaran yang tercatat.'),
                ),
              ),
            ..._payments.map((payment) {
              final amount = (payment['amount'] as int?) ?? 0;
              final method = payment['method'] as String? ?? 'other';
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.payments_outlined),
                  title: Text(_paymentLabel(method)),
                  trailing: Text(
                    formatMoney(amount, widget.currency),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              );
            }),
            const SizedBox(height: 22),
            Text(
              'Stok tersedia per produk',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            if (_stock.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Belum ada produk aktif.'),
                ),
              ),
            ..._stock.map((product) {
              final scaled = (product['quantity_scaled'] as int?) ?? 0;
              final scale = (product['quantity_scale'] as int?) ?? 1;
              final quantity = scale <= 1
                  ? scaled.toString()
                  : (scaled / scale).toStringAsFixed(2);
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: Text(product['name'] as String? ?? '-'),
                  subtitle: Text('SKU: ${product['sku'] ?? '-'}'),
                  trailing: Text(
                    '$quantity ${product['unit'] ?? 'pcs'}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              );
            }),
            const SizedBox(height: 22),
            Text(
              'Pergerakan stok terbaru',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            if (_movements.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Belum ada pergerakan stok.'),
                ),
              ),
            ..._movements.map((movement) {
              final scaled = (movement['quantity_scaled'] as int?) ?? 0;
              final scale = (movement['quantity_scale'] as int?) ?? 1;
              final quantity = scale <= 1
                  ? scaled.toString()
                  : (scaled / scale).toStringAsFixed(2);
              final date = DateTime.tryParse(
                movement['occurred_at_utc'] as String? ?? '',
              )?.toLocal();
              final dateLabel = date == null
                  ? '-'
                  : MaterialLocalizations.of(context).formatShortDate(date);
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.swap_vert),
                  title: Text(movement['product_name'] as String? ?? '-'),
                  subtitle: Text(
                    '${_movementLabel(movement['movement_type'] as String? ?? '')} · $dateLabel',
                  ),
                  trailing: Text(
                    '${scaled > 0 ? '+' : ''}$quantity',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: scaled < 0
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  String _paymentLabel(String method) => switch (method) {
        'cash' => 'Tunai',
        'bank_transfer' => 'Transfer bank',
        'card' => 'Kartu',
        _ => 'Lainnya',
      };

  String _movementLabel(String type) => switch (type) {
        'opening_balance' => 'Stok awal',
        'adjustment' => 'Penyesuaian',
        'sale' => 'Penjualan',
        'refund' => 'Restock refund',
        _ => type.isEmpty ? 'Pergerakan' : type,
      };
}

class _ReportMetric extends StatelessWidget {
  const _ReportMetric({
    required this.title,
    required this.value,
    required this.icon,
  });

  final String title;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, size: 28, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(title, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}
