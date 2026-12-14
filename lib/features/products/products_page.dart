import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/local_database.dart';

class ProductsPage extends ConsumerStatefulWidget {
  const ProductsPage({super.key, required this.businessId, required this.outletId, required this.currency});
  final String businessId;
  final String outletId;
  final String currency;

  @override
  ConsumerState<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends ConsumerState<ProductsPage> {
  List<Map<String, Object?>> _products = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = ref.read(localDatabaseProvider);
      final products = await db.listProducts(widget.businessId);
      final rows = <Map<String, Object?>>[];
      for (final product in products) {
        rows.add({...product, 'stock': await db.stockOnHandForOutlet(
          product['id'] as String, widget.outletId,
        )});
      }
      if (mounted) setState(() { _products = rows; _loading = false; _error = null; });
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }


  Future<void> _adjustStock(Map<String, Object?> product) async {
    final adjustment = await showDialog<_StockAdjustment>(
      context: context,
      builder: (_) => const _StockAdjustmentDialog(),
    );
    if (adjustment == null) return;
    try {
      await ref.read(localDatabaseProvider).adjustStock(
        movementId: const Uuid().v4(),
        businessId: widget.businessId,
        outletId: widget.outletId,
        productId: product['id'] as String,
        quantityDelta: adjustment.quantityDelta,
        reason: adjustment.reason,
        eventId: const Uuid().v4(),
      );
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stok berhasil disesuaikan.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Penyesuaian stok gagal: $error')));
    }
  }

  Future<void> _addProduct() async {
    final form = await showDialog<_ProductInput>(
      context: context,
      builder: (_) => _ProductDialog(currency: widget.currency),
    );
    if (form == null) return;
    try {
      await ref.read(localDatabaseProvider).createProduct(
        id: const Uuid().v4(),
        businessId: widget.businessId,
        outletId: widget.outletId,
        sku: form.sku,
        name: form.name,
        priceMinor: form.priceMinor,
        openingStock: form.openingStock,
        currencyCode: widget.currency,
        eventId: const Uuid().v4(),
        barcode: form.barcode,
        unit: form.unit,
        trackInventory: form.trackInventory,
      );
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Produk berhasil ditambahkan.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Produk gagal disimpan: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addProduct,
        icon: const Icon(Icons.add),
        label: const Text('Tambah produk'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
          children: [
            Text('Katalog produk', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('${_products.length} produk aktif', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 18),
            if (_loading) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (!_loading && _products.isEmpty)
              const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('Belum ada produk. Tambahkan produk pertama untuk mulai transaksi.'))),
            ..._products.map((product) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: CircleAvatar(child: Text((product['name'] as String).isEmpty ? '?' : (product['name'] as String)[0].toUpperCase())),
                title: Text(product['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${(product['track_inventory'] as int) == 1 ? 'Produk' : 'Jasa'} · SKU: ${product['sku']} · ${product['barcode'] == null ? '' : 'Barcode: ${product['barcode']} · '}${(product['track_inventory'] as int) == 1 ? 'Stok: ${product['stock']} ${product['unit']}' : 'Tidak melacak stok'}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(formatMoney(product['price_minor'] as int, widget.currency), style: const TextStyle(fontWeight: FontWeight.bold)),
                  IconButton(tooltip: 'Sesuaikan stok', onPressed: () => _adjustStock(product), icon: const Icon(Icons.tune)),
                ]),
              ),
            )),
          ],
        ),
      ),
    );
  }
}

class _ProductInput {
  const _ProductInput({
    required this.sku,
    required this.name,
    required this.barcode,
    required this.unit,
    required this.priceMinor,
    required this.openingStock,
    required this.trackInventory,
  });

  final String sku;
  final String name;
  final String? barcode;
  final String unit;
  final int priceMinor;
  final int openingStock;
  final bool trackInventory;
}

class _ProductDialog extends StatefulWidget {
  const _ProductDialog({required this.currency});
  final String currency;

  @override
  State<_ProductDialog> createState() => _ProductDialogState();
}

class _ProductDialogState extends State<_ProductDialog> {
  final _key = GlobalKey<FormState>();
  final _sku = TextEditingController();
  final _name = TextEditingController();
  final _barcode = TextEditingController();
  final _unit = TextEditingController(text: 'pcs');
  final _price = TextEditingController();
  final _stock = TextEditingController(text: '0');
  String _type = 'product';

  @override
  void dispose() {
    _sku.dispose();
    _name.dispose();
    _barcode.dispose();
    _unit.dispose();
    _price.dispose();
    _stock.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_key.currentState!.validate()) return;
    try {
      final price = parseMoneyToMinor(_price.text, widget.currency);
      final stock = _type == 'service' ? 0 : int.parse(_stock.text);
      Navigator.of(context).pop(_ProductInput(
        sku: _sku.text.trim(),
        name: _name.text.trim(),
        barcode: _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
        unit: _unit.text.trim().isEmpty ? 'pcs' : _unit.text.trim(),
        priceMinor: price,
        openingStock: stock,
        trackInventory: _type == 'product',
      ));
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Tambah item katalog'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: _key,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: _type,
                    decoration: const InputDecoration(labelText: 'Jenis item'),
                    items: const [
                      DropdownMenuItem(value: 'product', child: Text('Produk fisik')),
                      DropdownMenuItem(value: 'service', child: Text('Jasa / layanan')),
                    ],
                    onChanged: (value) => setState(() {
                      _type = value ?? 'product';
                      if (_type == 'service') _stock.text = '0';
                    }),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Nama item'),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _sku,
                    decoration: const InputDecoration(labelText: 'SKU / kode item'),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _barcode,
                    decoration: const InputDecoration(labelText: 'Barcode (opsional)'),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _unit,
                    decoration: const InputDecoration(
                      labelText: 'Satuan (contoh: pcs, kg, jam)',
                      helperText: 'Jumlah stok dan transaksi saat ini menggunakan bilangan bulat. Pecahan seperti 0,5 kg belum didukung.',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Satuan wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: 'Harga jual (${widget.currency})'),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _stock,
                    enabled: _type == 'product',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Stok awal',
                      helperText: 'Masukkan jumlah bilangan bulat; stok pecahan belum didukung.',
                    ),
                    validator: (value) {
                      if (_type == 'service') return null;
                      final stock = int.tryParse(value ?? '');
                      return stock == null || stock < 0
                          ? 'Masukkan stok bulat minimal 0.'
                          : null;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Batal'),
          ),
          FilledButton(onPressed: _submit, child: const Text('Simpan')),
        ],
      );
}

class _StockAdjustment {
  const _StockAdjustment({required this.quantityDelta, required this.reason});
  final int quantityDelta;
  final String reason;
}

class _StockAdjustmentDialog extends StatefulWidget {
  const _StockAdjustmentDialog();

  @override
  State<_StockAdjustmentDialog> createState() => _StockAdjustmentDialogState();
}

class _StockAdjustmentDialogState extends State<_StockAdjustmentDialog> {
  final _quantity = TextEditingController();
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _quantity.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Penyesuaian stok'),
    content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _quantity, keyboardType: const TextInputType.numberWithOptions(signed: true), decoration: InputDecoration(labelText: 'Perubahan jumlah', hintText: 'Contoh: 5 atau -2', errorText: _error)),
      const SizedBox(height: 12),
      TextField(controller: _reason, maxLines: 2, decoration: const InputDecoration(labelText: 'Alasan penyesuaian')),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(onPressed: () {
        final quantity = int.tryParse(_quantity.text.trim());
        if (quantity == null || quantity == 0) { setState(() => _error = 'Masukkan bilangan bulat selain nol.'); return; }
        if (_reason.text.trim().isEmpty) { setState(() => _error = 'Alasan wajib diisi.'); return; }
        Navigator.pop(context, _StockAdjustment(quantityDelta: quantity, reason: _reason.text.trim()));
      }, child: const Text('Simpan')),
    ],
  );
}
