import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local_database.dart';
import '../../core/money.dart';
import '../onboarding/business_setup_page.dart';
import '../pos/pos_page.dart';
import '../products/products_page.dart';
import '../sales/sales_page.dart';
import '../settings/settings_page.dart';
import '../shifts/shift_page.dart';
import '../finance/finance_page.dart';
import '../contacts/contacts_page.dart';
import '../more/more_page.dart';
import '../sync/sync_page.dart';
import '../reports/reports_page.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  int _index = 0;
  String? _businessId;
  List<Map<String, Object?>> _businesses = [];
  String? _businessName;
  String? _outletId;
  String? _currency;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadWorkspace();
  }

  Future<void> _loadWorkspace({String? preferredBusinessId}) async {
    final db = ref.read(localDatabaseProvider);
    final businesses = await db.listBusinesses();
    if (!mounted) return;
    if (businesses.isEmpty) {
      setState(() {
        _businesses = [];
        _loading = false;
      });
      return;
    }
    final business = businesses.firstWhere(
      (item) => item['id'] == preferredBusinessId,
      orElse: () => businesses.first,
    );
    final outlets = await db.database.query(
      'outlets',
      where: 'business_id = ?',
      whereArgs: [business['id']],
      limit: 1,
    );
    if (!mounted) return;
    setState(() {
      _businesses = businesses;
      _businessId = business['id'] as String;
      _businessName = business['name'] as String;
      _currency = business['currency_code'] as String;
      _outletId = outlets.isEmpty ? null : outlets.first['id'] as String;
      _loading = false;
    });
  }

  Future<void> _switchWorkspace(String businessId) async {
    if (businessId == _businessId) return;
    setState(() => _loading = true);
    await _loadWorkspace(preferredBusinessId: businessId);
    if (mounted) setState(() => _index = 0);
  }

  Future<void> _setupBusiness() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const BusinessSetupPage()),
    );
    if (created == true) {
      setState(() => _loading = true);
      await _loadWorkspace();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_businessId == null || _outletId == null || _currency == null) {
      return Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.storefront_rounded, size: 54),
                  const SizedBox(height: 20),
                  Text('Mulai dengan bisnis pertama',
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  const Text('Data bisnis disimpan di perangkat ini. KaSheer tetap bisa digunakan ketika internet terputus.'),
                  const SizedBox(height: 24),
                  FilledButton.icon(onPressed: _setupBusiness, icon: const Icon(Icons.add_business), label: const Text('Buat bisnis')),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final pages = [
      _OverviewPage(
        businessId: _businessId!,
        businessName: _businessName ?? 'Bisnis',
        currency: _currency!,
        onNavigate: (index) => setState(() => _index = index),
      ),
      ProductsPage(key: ValueKey(_businessId), businessId: _businessId!, outletId: _outletId!, currency: _currency!),
      PosPage(key: ValueKey(_businessId), businessId: _businessId!, outletId: _outletId!, currency: _currency!),
      SalesPage(key: ValueKey(_businessId), businessId: _businessId!, outletId: _outletId!, currency: _currency!),
      ShiftPage(key: ValueKey(_businessId), businessId: _businessId!, outletId: _outletId!, currency: _currency!),
      FinancePage(key: ValueKey(_businessId), businessId: _businessId!, outletId: _outletId!, currency: _currency!),
      ContactsPage(key: ValueKey(_businessId), businessId: _businessId!),
      SettingsPage(key: ValueKey(_businessId), businessId: _businessId!, onWorkspaceImported: (_) => _loadWorkspace(preferredBusinessId: _businessId)),
      SyncPage(key: ValueKey(_businessId), businessId: _businessId!),
      MorePage(onNavigate: (index) => setState(() => _index = index)),
      ReportsPage(key: ValueKey(_businessId), businessId: _businessId!, outletId: _outletId!, currency: _currency!),
    ];
    final wide = MediaQuery.sizeOf(context).width >= 800;
    return Scaffold(
      appBar: AppBar(
        title: PopupMenuButton<String>(
          tooltip: 'Ganti workspace',
          onSelected: _switchWorkspace,
          itemBuilder: (context) => _businesses.map((business) {
            final id = business['id'] as String;
            return PopupMenuItem<String>(
              value: id,
              child: Row(
                children: [
                  if (id == _businessId) const Icon(Icons.check, size: 18),
                  if (id == _businessId) const SizedBox(width: 8),
                  Flexible(child: Text(business['name'] as String)),
                ],
              ),
            );
          }).toList(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(_businessName ?? 'KaSheer', overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 6),
              const Icon(Icons.expand_more),
            ],
          ),
        ),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Chip(avatar: Icon(Icons.cloud_off, size: 16), label: Text('Offline-first')),
          ),
        ],
      ),
      body: Row(
        children: [
          if (wide)
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: (value) => setState(() => _index = value),
              labelType: NavigationRailLabelType.all,
              destinations: const [
                NavigationRailDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: Text('Ringkasan')),
                NavigationRailDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: Text('Produk')),
                NavigationRailDestination(icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale), label: Text('Kasir')),
                NavigationRailDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: Text('Penjualan')),
                NavigationRailDestination(icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale), label: Text('Shift')),
                NavigationRailDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: Text('Keuangan')),
                NavigationRailDestination(icon: Icon(Icons.contacts_outlined), selectedIcon: Icon(Icons.contacts), label: Text('Kontak')),
                NavigationRailDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: Text('Pengaturan')),
                NavigationRailDestination(icon: Icon(Icons.sync), selectedIcon: Icon(Icons.sync), label: Text('Sinkronisasi')),
                NavigationRailDestination(icon: Icon(Icons.more_horiz), selectedIcon: Icon(Icons.more_horiz), label: Text('Lainnya')),
                NavigationRailDestination(icon: Icon(Icons.assessment_outlined), selectedIcon: Icon(Icons.assessment), label: Text('Laporan')),
              ],
            ),
          Expanded(child: IndexedStack(index: _index, children: pages)),
        ],
      ),
      bottomNavigationBar: wide ? null : NavigationBar(
        selectedIndex: _index < 4 ? _index : 4,
        onDestinationSelected: (value) => setState(() => _index = value == 4 ? 9 : value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Produk'),
          NavigationDestination(icon: Icon(Icons.point_of_sale_outlined), label: 'Kasir'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Penjualan'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'Lainnya'),
        ],
      ),
    );
  }
}

class _OverviewPage extends ConsumerWidget {
  const _OverviewPage({required this.businessId, required this.businessName, required this.currency, required this.onNavigate});
  final String businessId;
  final String businessName;
  final String currency;
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Selamat datang', style: Theme.of(context).textTheme.titleMedium),
        Text(businessName, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text('Ruang kerja lokal · $currency', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 18),
        FutureBuilder<Map<String, int>>(
          future: ref.read(localDatabaseProvider).getDashboardSummary(businessId),
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (data == null) return const LinearProgressIndicator();
            return LayoutBuilder(builder: (context, constraints) {
              final columns = constraints.maxWidth > 700 ? 4 : 2;
              return GridView.count(
                crossAxisCount: columns,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: columns == 2 ? 1.55 : 1.8,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                children: [
                  _MetricCard(title: 'Penjualan bersih', value: formatMoney(data['netSales']!, currency), icon: Icons.trending_up),
                  _MetricCard(title: 'Pengeluaran', value: formatMoney(data['expenses']!, currency), icon: Icons.receipt_long),
                  _MetricCard(title: 'Produk aktif', value: data['products'].toString(), icon: Icons.inventory_2_outlined),
                  _MetricCard(title: 'Menunggu sync', value: data['pendingEvents'].toString(), icon: Icons.sync),
                ],
              );
            });
          },
        ),
        const SizedBox(height: 24),
        LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth > 700 ? 3 : 1;
          return GridView.count(
            crossAxisCount: columns,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
            childAspectRatio: columns == 1 ? 3.0 : 1.8,
            children: [
              _ActionCard(icon: Icons.inventory_2_outlined, title: 'Kelola produk', detail: 'Katalog dan stok awal', onTap: () => onNavigate(1)),
              _ActionCard(icon: Icons.point_of_sale, title: 'Mulai transaksi', detail: 'Penjualan tunai lokal', onTap: () => onNavigate(2)),
              _ActionCard(icon: Icons.receipt_long, title: 'Riwayat penjualan', detail: 'Lihat transaksi tersimpan', onTap: () => onNavigate(3)),
            ],
          );
        }),
        const SizedBox(height: 16),
        const Card(child: Padding(
          padding: EdgeInsets.all(18),
          child: Row(children: [
            Icon(Icons.lock_outline),
            SizedBox(width: 12),
            Expanded(child: Text('Database lokal dienkripsi. Kunci disimpan melalui penyimpanan aman perangkat.')),
          ]),
        )),
      ],
    );
  }
}


class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.title, required this.value, required this.icon});
  final String title;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 10),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
      ]),
    ),
  );
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({required this.icon, required this.title, required this.detail, required this.onTap});
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(children: [
          Icon(icon, size: 30, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 16),
          Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(detail, style: Theme.of(context).textTheme.bodySmall),
          ])),
          const Icon(Icons.chevron_right),
        ]),
      ),
    ),
  );
}
