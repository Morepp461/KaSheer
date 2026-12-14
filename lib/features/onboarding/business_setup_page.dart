import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/local_database.dart';

class BusinessSetupPage extends ConsumerStatefulWidget {
  const BusinessSetupPage({super.key});

  @override
  ConsumerState<BusinessSetupPage> createState() => _BusinessSetupPageState();
}

class _BusinessSetupPageState extends ConsumerState<BusinessSetupPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  String _industry = 'retail';
  String _currency = 'IDR';
  String _stockPolicy = 'block_negative';
  String _timezone = 'Asia/Jakarta';
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await ref.read(localDatabaseProvider).createBusiness(
        id: const Uuid().v4(),
        outletId: const Uuid().v4(),
        name: _name.text,
        industryCode: _industry,
        currencyCode: _currency,
        timezone: _timezone,
        stockPolicy: _stockPolicy,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Bisnis belum bisa disimpan: $error')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Buat bisnis')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text('Profil bisnis', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text('Pilih template awal. Modul dan pengaturan bisa dikembangkan setelah workspace dibuat.'),
                const SizedBox(height: 24),
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Nama bisnis'),
                  validator: (value) => value == null || value.trim().isEmpty ? 'Nama bisnis wajib diisi.' : null,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _industry,
                  decoration: const InputDecoration(labelText: 'Jenis bisnis'),
                  items: const [
                    DropdownMenuItem(value: 'retail', child: Text('Retail / Toko')),
                    DropdownMenuItem(value: 'grocery', child: Text('Grocery / Minimarket')),
                    DropdownMenuItem(value: 'wholesale', child: Text('Grosir / Distribusi')),
                    DropdownMenuItem(value: 'fashion', child: Text('Fashion / Apparel')),
                    DropdownMenuItem(value: 'electronics', child: Text('Elektronik')),
                    DropdownMenuItem(value: 'pharmacy', child: Text('Apotek')),
                    DropdownMenuItem(value: 'workshop', child: Text('Bengkel')),
                    DropdownMenuItem(value: 'cafe', child: Text('Kafe')),
                    DropdownMenuItem(value: 'restaurant', child: Text('Restoran')),
                    DropdownMenuItem(value: 'bakery', child: Text('Bakery')),
                    DropdownMenuItem(value: 'salon', child: Text('Salon / Barbershop')),
                    DropdownMenuItem(value: 'laundry', child: Text('Laundry')),
                    DropdownMenuItem(value: 'pet_shop', child: Text('Pet Shop')),
                    DropdownMenuItem(value: 'services', child: Text('Jasa / Layanan')),
                    DropdownMenuItem(value: 'generic', child: Text('Bisnis umum')),
                  ],
                  onChanged: (value) => setState(() => _industry = value ?? 'retail'),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _currency,
                  decoration: const InputDecoration(labelText: 'Mata uang'),
                  items: const [
                    DropdownMenuItem(value: 'IDR', child: Text('IDR · Rupiah Indonesia')),
                    DropdownMenuItem(value: 'USD', child: Text('USD · US Dollar')),
                    DropdownMenuItem(value: 'EUR', child: Text('EUR · Euro')),
                    DropdownMenuItem(value: 'SGD', child: Text('SGD · Singapore Dollar')),
                    DropdownMenuItem(value: 'MYR', child: Text('MYR · Malaysian Ringgit')),
                  ],
                  onChanged: (value) => setState(() => _currency = value ?? 'IDR'),
                ),

                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _timezone,
                  decoration: const InputDecoration(labelText: 'Zona waktu bisnis'),
                  items: const [
                    DropdownMenuItem(value: 'Asia/Jakarta', child: Text('WIB · Asia/Jakarta')),
                    DropdownMenuItem(value: 'Asia/Makassar', child: Text('WITA · Asia/Makassar')),
                    DropdownMenuItem(value: 'Asia/Jayapura', child: Text('WIT · Asia/Jayapura')),
                    DropdownMenuItem(value: 'UTC', child: Text('UTC')),
                  ],
                  onChanged: (value) => setState(() => _timezone = value ?? 'Asia/Jakarta'),
                ),
                const SizedBox(height: 22),
                Text('Kebijakan stok saat offline', style: Theme.of(context).textTheme.titleMedium),
                RadioListTile<String>(
                  value: 'block_negative',
                  groupValue: _stockPolicy,
                  onChanged: (value) => setState(() => _stockPolicy = value!),
                  title: const Text('Blokir jika stok tidak cukup'),
                  subtitle: const Text('Lebih aman untuk mencegah stok minus.'),
                  contentPadding: EdgeInsets.zero,
                ),
                RadioListTile<String>(
                  value: 'allow_negative',
                  groupValue: _stockPolicy,
                  onChanged: (value) => setState(() => _stockPolicy = value!),
                  title: const Text('Izinkan stok minus dengan peringatan'),
                  subtitle: const Text('Transaksi tetap berjalan, stok perlu direkonsiliasi.'),
                  contentPadding: EdgeInsets.zero,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Buat workspace'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
