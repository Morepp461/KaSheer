import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local_database.dart';

class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  Map<String, int> _summary = {};
  List<Map<String, Object?>> _events = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(localDatabaseProvider);
    final summary = await db.getSyncSummary(widget.businessId);
    final events = await db.listSyncEvents(widget.businessId);
    if (mounted) setState(() { _summary = summary; _events = events; _loading = false; });
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Sinkronisasi', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('Antrean event lokal dan status konektivitas sinkronisasi perangkat.'),
        const SizedBox(height: 16),
        if (_loading) const LinearProgressIndicator(),
        if (!_loading) Wrap(spacing: 10, runSpacing: 10, children: [
          _SyncMetric(label: 'Pending', value: _summary['pending'] ?? 0),
          _SyncMetric(label: 'Sending', value: _summary['sending'] ?? 0),
          _SyncMetric(label: 'Acknowledged', value: _summary['acknowledged'] ?? 0),
          _SyncMetric(label: 'Quarantined', value: _summary['quarantined'] ?? 0),
        ]),
        const SizedBox(height: 14),
        Card(child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_outline),
            const SizedBox(width: 12),
            const Expanded(child: Text('Adapter HTTPS bertanda tangan sudah tersedia untuk relay milik pelanggan. Relay, pairing perangkat, dan penerapan event masuk belum dikonfigurasi pada build ini. Event lokal tetap tersimpan di outbox saat perangkat offline.')),
          ]),
        )),
        const SizedBox(height: 12),
        Text('Event terbaru', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (!_loading && _events.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('Belum ada event sinkronisasi.'))),
        ..._events.map((event) => Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(event['event_type'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${event['aggregate_type']} · ${event['created_at_utc']}'),
            trailing: Chip(label: Text((event['status'] as String).toUpperCase())),
          ),
        )),
      ],
    ),
  );
}

class _SyncMetric extends StatelessWidget {
  const _SyncMetric({required this.label, required this.value});
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 145,
    child: Card(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value.toString(), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ]),
    )),
  );
}
