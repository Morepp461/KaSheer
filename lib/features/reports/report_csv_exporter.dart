class ReportCsvExporter {
  const ReportCsvExporter._();

  static String build({
    required String businessId,
    required String currency,
    required Map<String, Object?> sales,
    required List<Map<String, Object?>> payments,
    required List<Map<String, Object?>> stock,
    required List<Map<String, Object?>> movements,
    required DateTime exportedAtUtc,
  }) {
    final rows = <List<Object?>>[
      ['section', 'business_id', 'reference', 'metric', 'value', 'unit', 'recorded_at_utc'],
      ['metadata', businessId, '', 'exported_at', exportedAtUtc.toIso8601String(), '', ''],
      ['sales_summary', businessId, '', 'gross_sales_minor', sales['grossSales'] ?? 0, currency, ''],
      ['sales_summary', businessId, '', 'refunds_minor', sales['refunds'] ?? 0, currency, ''],
      ['sales_summary', businessId, '', 'net_sales_minor', sales['netSales'] ?? 0, currency, ''],
      ['sales_summary', businessId, '', 'sales_count', sales['salesCount'] ?? 0, 'transactions', ''],
    ];

    for (final payment in payments) {
      rows.add([
        'payment_method',
        businessId,
        '',
        payment['method'] ?? 'other',
        payment['amount'] ?? 0,
        currency,
        '',
      ]);
    }
    for (final product in stock) {
      rows.add([
        'stock_on_hand',
        businessId,
        product['sku'] ?? '',
        product['name'] ?? '',
        product['quantity_scaled'] ?? 0,
        'scaled_units:${product['quantity_scale'] ?? 1}; ${product['unit'] ?? 'pcs'}',
        '',
      ]);
    }
    for (final movement in movements) {
      rows.add([
        'stock_movement',
        businessId,
        movement['product_id'] ?? '',
        '${movement['movement_type'] ?? ''}: ${movement['product_name'] ?? ''}',
        movement['quantity_scaled'] ?? 0,
        'scaled_units:${movement['quantity_scale'] ?? 1}',
        movement['occurred_at_utc'] ?? '',
      ]);
    }

    return '﻿${rows.map((row) => row.map(_escape).join(',')).join('\r\n')}\r\n';
  }

  static String _escape(Object? value) {
    var text = value?.toString() ?? '';
    if (value is String && (text.startsWith('=') || text.startsWith('+') ||
        text.startsWith('-') || text.startsWith('@') ||
        text.startsWith('\\t') || text.startsWith('\\r'))) {
    }
    if (!text.contains(',') && !text.contains('"') && !text.contains('\n') && !text.contains('\r')) {
      return text;
    }
    return '"${text.replaceAll('"', '""')}"';
  }
}
