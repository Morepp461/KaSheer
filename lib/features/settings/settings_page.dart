import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/backup_service.dart';
import '../../data/local_database.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, required this.businessId, this.onWorkspaceImported});
  final String businessId;
  final ValueChanged<String>? onWorkspaceImported;
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _passphrase = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  List<Map<String, Object?>> _modules = [];

  @override
  void initState() {
    super.initState();
    _loadModules();
  }

  Future<void> _loadModules() async {
    final rows = await ref.read(localDatabaseProvider).listWorkspaceModules(widget.businessId);
    if (mounted) setState(() => _modules = rows);
  }

  Future<void> _toggleModule(String moduleId, bool enabled) async {
    try {
      await ref.read(localDatabaseProvider).setModuleEnabled(
        businessId: widget.businessId, moduleId: moduleId, enabled: enabled,
      );
      await _loadModules();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Pengaturan modul ditolak: $error')));
    }
  }

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _runBackup({required bool restore}) async {
    if (_passphrase.text.trim().length < 12) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kata sandi backup minimal 12 karakter.')),
      );
      return;
    }
    if (restore) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Pulihkan backup?'),
          content: const Text('Pemulihan akan mengganti database lokal yang sedang digunakan. Pastikan Anda sudah memiliki backup terbaru dari data saat ini.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Lanjutkan')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    setState(() => _busy = true);
    try {
      final service = ref.read(backupServiceProvider);
      if (restore) {
        await service.restoreBackup(_passphrase.text);
      } else {
        await service.createBackup(_passphrase.text);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(restore ? 'Pemulihan backup selesai.' : 'Backup terenkripsi berhasil dibuat.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Operasi backup gagal: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importBusinessData() async {
    const archiveType = XTypeGroup(
      label: 'KaSheer business export',
      extensions: ['json'],
      uniformTypeIdentifiers: ['public.json'],
    );
    final selected = await openFile(acceptedTypeGroups: [archiveType]);
    if (selected == null) return;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Impor workspace baru?'),
        content: const Text(
          'Data akan ditambahkan sebagai workspace terpisah. Workspace yang sudah ada tidak akan ditimpa. '
          'Impor hanya mendukung arsip KaSheer JSON schema v1.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Impor'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      final content = await selected.readAsString();
      final importedBusinessId = await ref
          .read(localDatabaseProvider)
          .importBusinessDataJson(content);
      if (!mounted) return;
      widget.onWorkspaceImported?.call(importedBusinessId);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Workspace berhasil diimpor. Pilih workspace melalui judul aplikasi.'),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Impor data gagal: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportBusinessData() async {
    setState(() => _busy = true);
    try {
      final json = await ref
          .read(localDatabaseProvider)
          .exportBusinessDataJson(widget.businessId);
      final temporary = await getTemporaryDirectory();
      final timestamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-');
      final file = File(
        '${temporary.path}/kasheer-business-export-$timestamp.json',
      );
      await file.writeAsString(json, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          title: 'Ekspor data bisnis KaSheer',
          text: 'Ekspor JSON berisi data bisnis lokal. Simpan dengan aman.',
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ekspor data gagal: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Pengaturan', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                Icon(Icons.enhanced_encryption_outlined),
                SizedBox(width: 10),
                Text('Backup dan pemulihan', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
              ]),
              const SizedBox(height: 8),
              const Text('Backup dienkripsi dengan AES-256-GCM. Kata sandi tidak disimpan oleh KaSheer. Simpan kata sandi di tempat aman; backup tidak dapat dipulihkan tanpa kata sandi yang benar.'),
              const SizedBox(height: 18),
              TextField(
                controller: _passphrase,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: 'Kata sandi backup',
                  helperText: 'Minimal 12 karakter. Gunakan kata sandi yang kuat.',
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(width: double.infinity, child: FilledButton.icon(
                onPressed: _busy ? null : () => _runBackup(restore: false),
                icon: const Icon(Icons.backup_outlined),
                label: const Text('Buat backup terenkripsi'),
              )),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: _busy ? null : _exportBusinessData,
                icon: const Icon(Icons.file_download_outlined),
                label: const Text('Ekspor data bisnis (JSON)'),
              )),
              const SizedBox(height: 8),
              const Text('Peringatan: ekspor JSON tidak dienkripsi. Gunakan backup terenkripsi untuk arsip yang perlu dilindungi dengan kata sandi.', style: TextStyle(color: Colors.deepOrange)),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: _busy ? null : _importBusinessData,
                icon: const Icon(Icons.file_upload_outlined),
                label: const Text('Impor workspace dari JSON'),
              )),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _runBackup(restore: true),
                icon: const Icon(Icons.restore),
                label: const Text('Pulihkan dari file backup'),
              )),
              if (_busy) const Padding(
                padding: EdgeInsets.only(top: 14),
                child: LinearProgressIndicator(),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Modul bisnis', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            const SizedBox(height: 6),
            const Text('Aktifkan atau nonaktifkan alur kerja. Menonaktifkan modul tidak menghapus data historis.'),
            const SizedBox(height: 10),
            ..._modules.map((module) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(module['display_name'] as String),
              subtitle: Text(module['description'] as String),
              value: (module['enabled'] as int) == 1,
              onChanged: (value) => _toggleModule(module['id'] as String, value),
            )),
          ]),
        )),
        const SizedBox(height: 12),
        const Card(child: Padding(
          padding: EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Privasi dan data', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            SizedBox(height: 8),
            Text('Database operasional disimpan di perangkat. KaSheer tidak mengirim data transaksi ke server pengembang. Sinkronisasi multi-perangkat belum siap digunakan untuk operasional: tersedia coordinator push/pull dan validasi event masuk, tetapi belum ada pairing kriptografis, tanda tangan perangkat per event, enkripsi payload end-to-end, maupun relay yang siap dipakai.'),
          ]),
        )),
      ],
    );
  }
}
