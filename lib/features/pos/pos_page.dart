import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/local_database.dart';

class PosPage extends ConsumerStatefulWidget {
  const PosPage({super.key, required this.businessId, required this.outletId, required this.currency});
  final String businessId;
  final String outletId;
  final String currency;

  @override
  ConsumerState<PosPage> createState() => _PosPageState();
}

class _PosPageState extends ConsumerState<PosPage> {
  List<Map<String, Object?>> _products = [];
  final Map<String, int> _cart = {};
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    final products = await ref.read(localDatabaseProvider).listProducts(widget.businessId);
    if (mounted) setState(() { _products = products; _loading = false; });
  }

  int get _total {
    var sum = 0;
    for (final product in _products) {
      final id = product['id'] as String;
      sum += (product['price_minor'] as int) * (_cart[id] ?? 0);
    }
    return sum;
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty || _saving) return;
    final payment = await showDialog<_PaymentDetails>(
      context: context,
      builder: (_) => _PaymentDialog(total: _total, currency: widget.currency),
    );
    if (payment == null) return;
    setState(() => _saving = true);
    final completedTotal = _total;
    final saleId = const Uuid().v4();
    final now = DateTime.now();
    final receipt = 'KS-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.millisecondsSinceEpoch.toString().substring(7)}';
    try {
      await ref.read(localDatabaseProvider).completeSale(
        saleId: saleId,
        receiptNumber: receipt,
        paymentId: const Uuid().v4(),
        eventId: const Uuid().v4(),
        businessId: widget.businessId,
        outletId: widget.outletId,
        currencyCode: widget.currency,
        cartLines: _cart.entries.map((entry) => <String, Object>{
          'productId': entry.key,
          'quantity': entry.value,
        }).toList(),
        paymentMethod: payment.method,
        cashReceivedMinor: payment.cashReceivedMinor,
      );
      if (!mounted) return;
      setState(_cart.clear);
      await _loadProducts();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          icon: const Icon(Icons.check_circle, color: Colors.green, size: 42),
          title: const Text('Transaksi tersimpan'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('No. struk: $receipt'),
            const SizedBox(height: 8),
            Text('Total: ${formatMoney(completedTotal, widget.currency)}'),
            Text('Metode pembayaran: ${_paymentLabel(payment.method)}'),
            if (payment.method == 'cash') ...[
              Text('Tunai diterima: ${formatMoney(payment.cashReceivedMinor, widget.currency)}'),
              Text('Kembalian: ${formatMoney(payment.cashReceivedMinor - completedTotal, widget.currency)}'),
            ],
            const SizedBox(height: 8),
            const Text('Transaksi tersimpan di perangkat ini. Sinkronisasi akan dikirim saat jalur sync tersedia.'),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Selesai'))],
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Transaksi tidak disimpan: $error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }


  @override
  Widget build(BuildContext context) {
    final cartPanel = _CartPanel(
      products: _products,
      cart: _cart,
      total: _total,
      currency: widget.currency,
      saving: _saving,
      onQuantityChanged: (id, quantity) => setState(() {
        if (quantity <= 0) { _cart.remove(id); } else { _cart[id] = quantity; }
      }),
      onCheckout: _checkout,
    );

    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 850;
      return Padding(
        padding: const EdgeInsets.all(18),
        child: wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 3, child: _CatalogPanel(
                  products: _products, loading: _loading, currency: widget.currency,
                  onAdd: (id) => setState(() => _cart[id] = (_cart[id] ?? 0) + 1),
                )),
                const SizedBox(width: 16),
                SizedBox(width: 350, child: cartPanel),
              ])
            : Column(children: [
                Expanded(child: _CatalogPanel(
                  products: _products, loading: _loading, currency: widget.currency,
                  onAdd: (id) => setState(() => _cart[id] = (_cart[id] ?? 0) + 1),
                )),
                const SizedBox(height: 12),
                SizedBox(height: 270, child: cartPanel),
              ]),
      );
    });
  }
}

class _CatalogPanel extends StatelessWidget {
  const _CatalogPanel({required this.products, required this.loading, required this.currency, required this.onAdd});
  final List<Map<String, Object?>> products;
  final bool loading;
  final String currency;
  final ValueChanged<String> onAdd;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Kasir', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 12),
      Expanded(child: loading
          ? const Center(child: CircularProgressIndicator())
          : products.isEmpty
              ? const Center(child: Text('Belum ada produk. Tambahkan produk dari menu Produk.'))
              : GridView.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: MediaQuery.sizeOf(context).width >= 1100 ? 3 : 2,
                    childAspectRatio: 1.35, crossAxisSpacing: 10, mainAxisSpacing: 10,
                  ),
                  itemCount: products.length,
                  itemBuilder: (context, index) {
                    final product = products[index];
                    return Card(child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => onAdd(product['id'] as String),
                      child: Padding(padding: const EdgeInsets.all(14), child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Icon(Icons.inventory_2_outlined),
                          Text(product['name'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(formatMoney(product['price_minor'] as int, currency), style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
                        ],
                      )),
                    ));
                  },
                )),
    ],
  );
}

class _CartPanel extends StatelessWidget {
  const _CartPanel({required this.products, required this.cart, required this.total, required this.currency, required this.saving, required this.onQuantityChanged, required this.onCheckout});
  final List<Map<String, Object?>> products;
  final Map<String, int> cart;
  final int total;
  final String currency;
  final bool saving;
  final void Function(String, int) onQuantityChanged;
  final VoidCallback onCheckout;

  @override
  Widget build(BuildContext context) {
    final selected = products.where((product) => cart.containsKey(product['id'])).toList();
    return Card(child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Icon(Icons.shopping_cart_outlined), const SizedBox(width: 8), Text('Keranjang', style: Theme.of(context).textTheme.titleLarge)]),
        const Divider(height: 22),
        Expanded(child: selected.isEmpty
            ? const Center(child: Text('Pilih produk untuk memulai transaksi.'))
            : ListView(children: selected.map((product) {
                final id = product['id'] as String;
                final quantity = cart[id]!;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(product['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(formatMoney(product['price_minor'] as int, currency), style: Theme.of(context).textTheme.bodySmall),
                    ])),
                    IconButton(onPressed: () => onQuantityChanged(id, quantity - 1), icon: const Icon(Icons.remove_circle_outline)),
                    Text('$quantity'),
                    IconButton(onPressed: () => onQuantityChanged(id, quantity + 1), icon: const Icon(Icons.add_circle_outline)),
                  ]),
                );
              }).toList())),
        const Divider(height: 18),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Total', style: TextStyle(fontWeight: FontWeight.bold)),
          Text(formatMoney(total, currency), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        ]),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: cart.isEmpty || saving ? null : onCheckout,
          icon: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.payments_outlined),
          label: Text(saving ? 'Menyimpan...' : 'Bayar'),
        )),
      ]),
    ));
  }
}

class _PaymentDetails {
  const _PaymentDetails({
    required this.method,
    required this.cashReceivedMinor,
  });

  final String method;
  final int cashReceivedMinor;
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.total, required this.currency});

  final int total;
  final String currency;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _controller = TextEditingController();
  String _method = 'cash';
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Pembayaran'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Total: ${formatMoney(widget.total, widget.currency)}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _method,
                decoration: const InputDecoration(labelText: 'Metode pembayaran'),
                items: const [
                  DropdownMenuItem(value: 'cash', child: Text('Tunai')),
                  DropdownMenuItem(value: 'bank_transfer', child: Text('Transfer bank')),
                  DropdownMenuItem(value: 'card', child: Text('Kartu')),
                  DropdownMenuItem(value: 'other', child: Text('Lainnya')),
                ],
                onChanged: (value) => setState(() {
                  _method = value ?? 'cash';
                  _error = null;
                }),
              ),
              if (_method == 'cash') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _controller,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Uang diterima (${widget.currency})',
                    errorText: _error,
                  ),
                ),
              ] else ...[
                const SizedBox(height: 12),
                const Text(
                  'Pembayaran manual akan dicatat sebesar total transaksi. Pastikan pembayaran telah diterima di luar aplikasi.',
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (_method != 'cash') {
                Navigator.pop(
                  context,
                  _PaymentDetails(method: _method, cashReceivedMinor: 0),
                );
                return;
              }
              try {
                final amount = parseMoneyToMinor(
                  _controller.text,
                  widget.currency,
                );
                if (amount < widget.total) {
                  setState(() => _error = 'Uang diterima kurang.');
                  return;
                }
                Navigator.pop(
                  context,
                  _PaymentDetails(method: _method, cashReceivedMinor: amount),
                );
              } catch (error) {
                setState(() => _error = error.toString());
              }
            },
            child: const Text('Konfirmasi'),
          ),
        ],
      );
}

String _paymentLabel(String method) => switch (method) {
      'cash' => 'Tunai',
      'bank_transfer' => 'Transfer bank',
      'card' => 'Kartu',
      _ => 'Lainnya',
    };
