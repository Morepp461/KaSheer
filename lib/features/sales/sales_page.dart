import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/local_database.dart';

class SalesPage extends ConsumerStatefulWidget {
  const SalesPage({super.key, required this.businessId, required this.currency});
  final String businessId;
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

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Riwayat penjualan', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text('Transaksi yang tersimpan di perangkat ini.'),
          const SizedBox(height: 18),
          if (_loading) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())),
          if (!_loading && _sales.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(22), child: Text('Belum ada transaksi. Penjualan baru akan muncul di sini.'))),
          ..._sales.map((sale) {
            final date = DateTime.tryParse(sale['created_at_utc'] as String)?.toLocal();
            final formattedDate = date == null ? '-' : MaterialLocalizations.of(context).formatShortDate(date);
            final formattedTime = date == null ? '' : TimeOfDay.fromDateTime(date).format(context);
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.receipt_long)),
                title: Text(sale['receipt_number'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('$formattedDate · $formattedTime · ${(sale['status'] as String).toUpperCase()}'),
                trailing: Text(
                  formatMoney(sale['total_minor'] as int, widget.currency),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
