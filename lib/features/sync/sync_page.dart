import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local_database.dart';
import '../../sync/authenticated_http_sync_transport.dart';
import '../../sync/sync_connection_settings.dart';
import '../../sync/sync_coordinator.dart';

class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  final _endpoint = TextEditingController();
  final _token = TextEditingController();
  final _secret = TextEditingController();
  final _peerDeviceId = TextEditingController();
  final _peerName = TextEditingController();
  Map<String, int> _summary = {};
  Map<String, int> _inboxSummary = {};
  List<Map<String, Object?>> _events = [];
  List<Map<String, Object?>> _incomingEvents = [];
  List<Map<String, Object?>> _conflicts = [];
  List<Map<String, Object?>> _devices = [];
  String? _localDeviceId;
  bool _loading = true;
  bool _saving = false;
  bool _syncing = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _token.dispose();
    _secret.dispose();
    _peerDeviceId.dispose();
    _peerName.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(localDatabaseProvider);
    final values = await Future.wait([
      db.getSyncSummary(widget.businessId),
      db.listSyncEvents(widget.businessId),
      db.getSyncInboxSummary(widget.businessId),
      db.listIncomingSyncEvents(businessId: widget.businessId),
      db.listSyncConflicts(widget.businessId),
      db.listDevices(widget.businessId),
      SyncConnectionSettings.load(),
    ]);
    final conflicts = values[4] as List<Map<String, Object?>>;
    final devices = values[5] as List<Map<String, Object?>>;
    final settings = values[6] as SyncConnectionSettings?;
    if (mounted) {
      setState(() {
        _summary = values[0] as Map<String, int>;
        _events = values[1] as List<Map<String, Object?>>;
        _inboxSummary = values[2] as Map<String, int>;
        _incomingEvents = values[3] as List<Map<String, Object?>>;
        _conflicts = conflicts;
        _devices = devices;
        _localDeviceId = db.localDeviceId;
        if (settings != null) {
          _endpoint.text = settings.endpoint.toString();
          _token.text = settings.bearerToken;
          _secret.text = settings.signingSecret;
        }
        _loading = false;
      });
    }
  }

  Future<void> _saveSettings() async {
    setState(() => _saving = true);
    try {
      await SyncConnectionSettings.save(
        endpoint: _endpoint.text,
        bearerToken: _token.text,
        signingSecret: _secret.text,
      );
      if (mounted) {
        setState(() => _statusMessage = 'Kredensial relay tersimpan di secure storage perangkat.');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pengaturan sinkronisasi tersimpan.')),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _statusMessage = 'Pengaturan belum tersimpan: $error');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addTrustedDevice() async {
    try {
      await ref.read(localDatabaseProvider).registerTrustedDevice(
        businessId: widget.businessId,
        deviceId: _peerDeviceId.text,
        deviceName: _peerName.text,
        platform: 'manual',
      );
      _peerDeviceId.clear();
      _peerName.clear();
      if (mounted) setState(() => _statusMessage = 'Perangkat ditambahkan ke daftar tepercaya lokal. Relay tetap wajib memvalidasi token perangkat.');
      await _load();
    } catch (error) {
      if (mounted) setState(() => _statusMessage = 'Perangkat belum ditambahkan: $error');
    }
  }

  Future<void> _revokeDevice(String deviceId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cabut akses perangkat?'),
        content: const Text('Perangkat ini tidak lagi diterima sebagai sumber event pada workspace ini.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Cabut akses')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(localDatabaseProvider).revokeTrustedDevice(
        businessId: widget.businessId,
        deviceId: deviceId,
      );
      await _load();
    } catch (error) {
      if (mounted) setState(() => _statusMessage = 'Akses perangkat gagal dicabut: $error');
    }
  }

  Future<void> _retryConflict(String conflictId) async {
    try {
      final db = ref.read(localDatabaseProvider);
      await db.retrySyncConflict(conflictId);
      final result = await db.applyPendingSyncEvents(businessId: widget.businessId);
      if (mounted) {
        setState(() => _statusMessage =
            'Percobaan ulang selesai: ${result['applied']} diterapkan, ${result['conflict']} tetap konflik.');
      }
      await _load();
    } catch (error) {
      if (mounted) setState(() => _statusMessage = 'Percobaan ulang gagal: $error');
    }
  }

  Future<void> _runSync() async {
    setState(() => _syncing = true);
    AuthenticatedHttpSyncTransport? transport;
    try {
      final settings = await SyncConnectionSettings.load();
      if (settings == null) {
        throw StateError('Simpan endpoint HTTPS dan kredensial relay terlebih dahulu.');
      }
      transport = AuthenticatedHttpSyncTransport(
        endpoint: settings.endpoint,
        bearerToken: settings.bearerToken,
        signingSecret: settings.signingSecret,
      );
      final coordinator = SyncCoordinator(
        database: ref.read(localDatabaseProvider),
        transport: transport,
      );
      final result = await coordinator.synchronizeBusiness(businessId: widget.businessId);
      if (mounted) {
        setState(() {
          _statusMessage = 'Terkirim ${result.sent}, diakui ${result.acknowledged}, '
              'diterima ${result.received}, diterapkan ${result.appliedIncoming}, konflik ${result.conflicts}, menunggu ${result.pendingIncoming}, '
              'dicoba ulang ${result.retrying}, dikarantina ${result.quarantined}.'
              '${result.error == null ? '' : ' Error: ${result.error}'}';
        });
      }
      await _load();
    } catch (error) {
      if (mounted) setState(() => _statusMessage = 'Sinkronisasi gagal: $error');
    } finally {
      transport?.close(force: true);
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Sinkronisasi', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('Hubungkan workspace ke relay HTTPS yang dikelola pemilik bisnis. Database operasional tetap berada di perangkat.'),
        const SizedBox(height: 16),
        if (_loading) const LinearProgressIndicator(),
        if (!_loading) Wrap(spacing: 10, runSpacing: 10, children: [
          _SyncMetric(label: 'Pending keluar', value: _summary['pending'] ?? 0),
          _SyncMetric(label: 'Sending', value: _summary['sending'] ?? 0),
          _SyncMetric(label: 'Acknowledged', value: _summary['acknowledged'] ?? 0),
          _SyncMetric(label: 'Quarantined', value: _summary['quarantined'] ?? 0),
          _SyncMetric(label: 'Inbox pending', value: _inboxSummary['received'] ?? 0),
          _SyncMetric(label: 'Applied', value: _inboxSummary['applied'] ?? 0),
        ]),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Relay milik pelanggan', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text('Relay harus mengimplementasikan protokol KaSheer Sync v1. HTTPS wajib. Jangan gunakan endpoint atau kredensial yang tidak dipercaya.'),
                const SizedBox(height: 12),
                TextField(
                  controller: _endpoint,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'Endpoint HTTPS', hintText: 'https://sync.example.com'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _token,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Device bearer token'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _secret,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'HMAC signing secret'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _saving || _syncing ? null : _saveSettings,
                  icon: const Icon(Icons.lock_outline),
                  label: Text(_saving ? 'Menyimpan...' : 'Simpan kredensial aman'),
                ),
                FilledButton.icon(
                  onPressed: _syncing || _saving ? null : _runSync,
                  icon: _syncing
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync),
                  label: Text(_syncing ? 'Sinkronisasi...' : 'Sinkronkan sekarang'),
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 10),
                  SelectableText(_statusMessage!),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Perangkat tepercaya', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text('Bagikan ID perangkat ini melalui kanal tepercaya. Tambahkan ID perangkat lain hanya setelah diverifikasi. Ini adalah daftar kepercayaan lokal, bukan pengganti autentikasi relay.'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: SelectableText(_localDeviceId ?? 'Memuat ID perangkat...')),
                    IconButton(
                      tooltip: 'Salin device ID',
                      onPressed: _localDeviceId == null ? null : () => Clipboard.setData(ClipboardData(text: _localDeviceId!)),
                      icon: const Icon(Icons.copy),
                    ),
                  ],
                ),
                TextField(
                  controller: _peerDeviceId,
                  decoration: const InputDecoration(labelText: 'Device ID perangkat lain'),
                  autocorrect: false,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _peerName,
                  decoration: const InputDecoration(labelText: 'Nama perangkat (opsional)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _syncing ? null : _addTrustedDevice,
                  icon: const Icon(Icons.devices),
                  label: const Text('Tambahkan perangkat tepercaya'),
                ),
                ..._devices.where((device) => device['device_id'] != _localDeviceId).map((device) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(device['device_name'] as String),
                  subtitle: Text('${device['device_id']} · ${device['status']}'),
                  trailing: (device['status'] == 'active')
                      ? IconButton(
                          tooltip: 'Cabut akses',
                          icon: const Icon(Icons.block),
                          onPressed: () => _revokeDevice(device['device_id'] as String),
                        )
                      : const Chip(label: Text('REVOKED')),
                )),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline),
              const SizedBox(width: 12),
              const Expanded(child: Text('Event masuk diverifikasi, disimpan, lalu diterapkan secara transaksional untuk tipe event yang didukung. Event yang tidak valid atau tidak konsisten masuk ke daftar konflik untuk ditinjau. Pairing perangkat dan alur resolusi konflik bisnis masih harus diselesaikan sebelum sinkronisasi multi-perangkat aman untuk produksi.')),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Text('Konflik yang perlu ditinjau', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (!_loading && _conflicts.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('Tidak ada konflik sinkronisasi.'))),
        ..._conflicts.map((conflict) => Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: const Icon(Icons.warning_amber_outlined),
            title: Text(conflict['reason'] as String, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text('${conflict['aggregate_type']} · ${conflict['aggregate_id']}'),
            trailing: IconButton(
              tooltip: 'Coba terapkan ulang',
              icon: const Icon(Icons.refresh),
              onPressed: _syncing ? null : () => _retryConflict(conflict['id'] as String),
            ),
            onTap: () => showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Konflik sinkronisasi'),
                content: SingleChildScrollView(
                  child: SelectableText(
                    '${conflict['reason']}\n\nEvent ID: ${conflict['event_id']}\n\nPayload:\n${conflict['payload_json']}',
                  ),
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Tutup')),
                ],
              ),
            ),
          ),
        )),
        const SizedBox(height: 12),
        Text('Event masuk menunggu penerapan', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (!_loading && _incomingEvents.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('Tidak ada event masuk yang menunggu.'))),
        ..._incomingEvents.map((event) => Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(event['event_type'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${event['aggregate_type']} · perangkat ${event['origin_device_id']}'),
            trailing: const Chip(label: Text('RECEIVED')),
          ),
        )),
        const SizedBox(height: 12),
        Text('Event keluar terbaru', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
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
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value.toString(), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    ),
  );
}
