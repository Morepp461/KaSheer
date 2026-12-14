class ModuleDefinition {
  const ModuleDefinition({
    required this.id,
    required this.name,
    required this.description,
    this.dependencies = const [],
    this.industries = const [],
  });

  final String id;
  final String name;
  final String description;
  final List<String> dependencies;
  final List<String> industries;
}

class IndustryTemplate {
  const IndustryTemplate({
    required this.code,
    required this.name,
    required this.defaultModules,
  });

  final String code;
  final String name;
  final List<String> defaultModules;
}

class ModuleRegistry {
  static const modules = <ModuleDefinition>[
    ModuleDefinition(id: 'pos', name: 'POS & Checkout', description: 'Keranjang, checkout, pembayaran, dan struk.'),
    ModuleDefinition(id: 'catalog', name: 'Katalog Produk & Jasa', description: 'Produk, jasa, SKU, barcode, varian, dan harga.'),
    ModuleDefinition(id: 'inventory', name: 'Inventaris', description: 'Mutasi stok, penyesuaian, stok opname, dan peringatan.'),
    ModuleDefinition(id: 'customers', name: 'Pelanggan', description: 'Profil pelanggan dan riwayat pembelian.'),
    ModuleDefinition(id: 'suppliers', name: 'Pemasok', description: 'Data pemasok dan relasi pembelian.'),
    ModuleDefinition(id: 'purchasing', name: 'Pembelian', description: 'Purchase order dan penerimaan barang.', dependencies: ['catalog', 'suppliers']),
    ModuleDefinition(id: 'sales_returns', name: 'Penjualan & Retur', description: 'Riwayat penjualan, retur, dan refund.', dependencies: ['pos']),
    ModuleDefinition(id: 'payments', name: 'Pembayaran', description: 'Pencatatan pembayaran tunai dan metode manual.', dependencies: ['pos']),
    ModuleDefinition(id: 'cash_shifts', name: 'Kas & Shift', description: 'Modal awal, mutasi kas, dan rekonsiliasi shift.'),
    ModuleDefinition(id: 'expenses_finance', name: 'Pengeluaran & Keuangan', description: 'Catatan pengeluaran dan ringkasan keuangan.'),
    ModuleDefinition(id: 'reports', name: 'Laporan', description: 'Ringkasan penjualan, stok, dan operasional.'),
    ModuleDefinition(id: 'employees_permissions', name: 'Karyawan & Hak Akses', description: 'Pengguna, peran, dan pembatasan tindakan.'),
    ModuleDefinition(id: 'promotions', name: 'Promosi & Diskon', description: 'Aturan promosi dan diskon.'),
    ModuleDefinition(id: 'loyalty', name: 'Loyalitas & Membership', description: 'Poin, membership, dan benefit pelanggan.', dependencies: ['customers']),
    ModuleDefinition(id: 'multi_outlet', name: 'Multi-outlet', description: 'Cabang, lokasi stok, dan transfer antar outlet.'),
    ModuleDefinition(id: 'device_sync', name: 'Perangkat & Sinkronisasi', description: 'Registrasi perangkat, pairing, dan status sinkronisasi.'),
    ModuleDefinition(id: 'backup_restore', name: 'Backup & Restore', description: 'Backup terenkripsi dan pemulihan data.'),
    ModuleDefinition(id: 'audit_activity', name: 'Audit & Aktivitas', description: 'Jejak perubahan dan tindakan penting.'),
    ModuleDefinition(id: 'cafe_orders', name: 'Pesanan & Meja Kafe', description: 'Dine-in, takeaway, meja, dan modifier.', industries: ['cafe', 'restaurant']),
    ModuleDefinition(id: 'kitchen_display', name: 'Kitchen Display', description: 'Tiket dapur dan status pesanan.', dependencies: ['cafe_orders'], industries: ['cafe', 'restaurant']),
    ModuleDefinition(id: 'work_orders', name: 'Work Order Bengkel', description: 'Job order, estimasi, mekanik, dan servis.', industries: ['workshop']),
    ModuleDefinition(id: 'pharmacy_catalog', name: 'Katalog Apotek', description: 'Data katalog, batch, dan kedaluwarsa. Tidak mencakup keputusan medis.', industries: ['pharmacy']),
    ModuleDefinition(id: 'laundry_orders', name: 'Pesanan Laundry', description: 'Tiket pakaian, status layanan, dan pickup.', industries: ['laundry']),
    ModuleDefinition(id: 'salon_appointments', name: 'Jadwal Salon', description: 'Layanan, jadwal, dan staf.', industries: ['salon']),
    ModuleDefinition(id: 'bakery_production', name: 'Produksi Bakery', description: 'Resep, batch produksi, dan bahan baku.', industries: ['bakery']),
    ModuleDefinition(id: 'pet_services', name: 'Layanan Pet Shop', description: 'Grooming dan layanan hewan peliharaan.', industries: ['pet_shop']),
  ];

  static const templates = <IndustryTemplate>[
    IndustryTemplate(code: 'retail', name: 'Retail / Toko', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'grocery', name: 'Grocery / Minimarket', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'wholesale', name: 'Grosir / Distribusi', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','multi_outlet','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'fashion', name: 'Fashion / Apparel', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','promotions','loyalty','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'electronics', name: 'Elektronik', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'pharmacy', name: 'Apotek', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','pharmacy_catalog','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'workshop', name: 'Bengkel', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','work_orders','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'cafe', name: 'Kafe', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','cafe_orders','kitchen_display','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'restaurant', name: 'Restoran', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','cafe_orders','kitchen_display','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'bakery', name: 'Bakery', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','sales_returns','payments','cash_shifts','expenses_finance','reports','bakery_production','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'salon', name: 'Salon / Barbershop', defaultModules: ['pos','catalog','customers','payments','cash_shifts','expenses_finance','reports','salon_appointments','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'laundry', name: 'Laundry', defaultModules: ['pos','catalog','customers','payments','cash_shifts','expenses_finance','reports','laundry_orders','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'pet_shop', name: 'Pet Shop', defaultModules: ['pos','catalog','inventory','customers','suppliers','purchasing','payments','cash_shifts','expenses_finance','reports','pet_services','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'services', name: 'Jasa / Layanan', defaultModules: ['pos','catalog','customers','payments','cash_shifts','expenses_finance','reports','device_sync','backup_restore','audit_activity']),
    IndustryTemplate(code: 'generic', name: 'Bisnis Umum', defaultModules: ['pos','catalog','inventory','customers','suppliers','payments','cash_shifts','expenses_finance','reports','device_sync','backup_restore','audit_activity']),
  ];

  static IndustryTemplate templateFor(String code) =>
      templates.firstWhere((template) => template.code == code, orElse: () => templates.last);
}
