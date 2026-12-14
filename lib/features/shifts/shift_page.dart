import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/local_database.dart';

class ShiftPage extends ConsumerStatefulWidget {
  const ShiftPage({super.key, required this.businessId, required this.outletId, required this.currency});
  final String businessId;
  final String outletId;
  final String currency;

  @override
  ConsumerState<ShiftPage> createState() => _ShiftPageState();
}

class _ShiftPageState extends ConsumerState<ShiftPage> {
  Map<String, Object?>? _active;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final active = await ref.read(localDatabaseProvider).getActiveShift(widget.businessId, widget.outletId);
    if (mounted) setState(() { _active = active; _loading = false; });
  }

  Future<int?> _amountDialog({required String title, required String label}) async {
    final controller = TextEditingController();
    String? error;
    final value = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 360, child: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label, errorText: error),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(onPressed: () {
            try {
              final parsed = parseMoneyToMinor(controller.text, widget.currency);
              Navigator.pop(context, parsed);
            } catch (exception) {
              setDialogState(() => error = exception.toString());
            }
          }, child: const Text('Lanjutkan')),
        ],
      )),
    );
    controller.dispose();
    return value;
  }

  Future<void> _open() async {
    final amount = await _amountDialog(title: 'Buka shift', label: 'Modal awal (${widget.currency})');
    if (amount == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(localDatabaseProvider).openShift(
        shiftId: const Uuid().v4(),
        businessId: widget.businessId,
        outletId: widget.outletId,
        openingFloatMinor: amount,
      );
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Shift gagal dibuka: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close() async {
    final shift = _active;
    if (shift == null) return;
    final amount = await _amountDialog(title: 'Tutup shift', label: 'Uang kas terhitung (${widget.currency})');
    if (amount == null) return;
    setState(() => _busy = true);
    try {
      final result = await ref.read(localDatabaseProvider).closeShift(
        shiftId: shift['id'] as String,
        businessId: widget.businessId,
        closingCountMinor: amount,
      );
      await _load();
      if (!mounted) return;
      final variance = result['variance']!;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Shift ditutup'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Kas seharusnya: ${formatMoney(result['expected']!, widget.currency)}'),
            Text('Kas terhitung: ${formatMoney(result['counted']!, widget.currency)}'),
            const SizedBox(height: 8),
            Text('Selisih: ${formatMoney(variance, widget.currency)}', style: TextStyle(fontWeight: FontWeight.bold, color: variance == 0 ? Colors.green : Theme.of(context).colorScheme.error)),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Selesai'))],
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Shift gagal ditutup: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final shift = _active;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Kas dan shift', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('Catat modal awal dan lakukan rekonsiliasi kas pada akhir giliran kerja.'),
        const SizedBox(height: 18),
        Card(child: Padding(
          padding: const EdgeInsets.all(20),
          child: shift == null
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Row(children: [Icon(Icons.lock_clock_outlined), SizedBox(width: 10), Text('Belum ada shift terbuka', style: TextStyle(fontWeight: FontWeight.bold))]),
                  const SizedBox(height: 10),
                  const Text('Buka shift sebelum menerima pembayaran tunai.'),
                  const SizedBox(height: 18),
                  FilledButton.icon(onPressed: _busy ? null : _open, icon: const Icon(Icons.play_arrow), label: const Text('Buka shift')),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Row(children: [Icon(Icons.lock_open_rounded, color: Colors.green), SizedBox(width: 10), Text('Shift sedang berjalan', style: TextStyle(fontWeight: FontWeight.bold))]),
                  const SizedBox(height: 16),
                  Text('Modal awal', style: Theme.of(context).textTheme.bodySmall),
                  Text(formatMoney(shift['opening_float_minor'] as int, widget.currency), style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text('Dibuka: ${DateTime.parse(shift['opened_at_utc'] as String).toLocal()}'),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                    onPressed: _busy ? null : _close,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('Tutup dan hitung kas'),
                  ),
                ]),
        )),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
      ],
    );
  }
}
