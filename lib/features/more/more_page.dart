import 'package:flutter/material.dart';

class MorePage extends StatelessWidget {
  const MorePage({super.key, required this.onNavigate});
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text('Lainnya', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('Pengelolaan operasional dan konfigurasi workspace.'),
      const SizedBox(height: 18),
      _MoreItem(icon: Icons.point_of_sale_outlined, title: 'Kas & Shift', detail: 'Buka, tutup, dan rekonsiliasi kas.', onTap: () => onNavigate(4)),
      _MoreItem(icon: Icons.account_balance_wallet_outlined, title: 'Keuangan', detail: 'Catat pengeluaran bisnis.', onTap: () => onNavigate(5)),
      _MoreItem(icon: Icons.contacts_outlined, title: 'Pelanggan & Pemasok', detail: 'Kelola direktori kontak bisnis.', onTap: () => onNavigate(6)),
      _MoreItem(icon: Icons.settings_outlined, title: 'Pengaturan & Modul', detail: 'Backup, restore, dan konfigurasi modul.', onTap: () => onNavigate(7)),
      _MoreItem(icon: Icons.sync, title: 'Sinkronisasi', detail: 'Periksa antrean event lokal.', onTap: () => onNavigate(8)),
      _MoreItem(icon: Icons.assessment_outlined, title: 'Laporan bisnis', detail: 'Ringkasan penjualan, pembayaran, dan stok.', onTap: () => onNavigate(10)),
    ],
  );
}

class _MoreItem extends StatelessWidget {
  const _MoreItem({required this.icon, required this.title, required this.detail, required this.onTap});
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      leading: Icon(icon, size: 28),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(detail),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}
