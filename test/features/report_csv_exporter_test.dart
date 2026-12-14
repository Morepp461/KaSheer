import 'package:flutter_test/flutter_test.dart';
import 'package:kasheer/features/reports/report_csv_exporter.dart';

void main() {
  test('exports summary, payment, stock and movement sections as CSV', () {
    final csv = ReportCsvExporter.build(
      businessId: 'business-1',
      currency: 'IDR',
      sales: {
        'grossSales': 125000,
        'refunds': 25000,
        'netSales': 100000,
        'salesCount': 3,
      },
      payments: [
        {'method': 'bank_transfer', 'amount': 100000},
      ],
      stock: [
        {
          'sku': 'SKU,1',
          'name': 'Kopi "Arabika"',
          'quantity_scaled': 12,
          'quantity_scale': 1,
          'unit': 'pcs',
        },
      ],
      movements: [
        {
          'product_id': 'product-1',
          'product_name': 'Kopi',
          'movement_type': 'sale',
          'quantity_scaled': -2,
          'quantity_scale': 1,
          'occurred_at_utc': '2026-12-14T00:00:00.000Z',
        },
      ],
      exportedAtUtc: DateTime.utc(2026, 12, 14),
    );

    expect(csv, contains('gross_sales_minor'));
    expect(csv, contains('bank_transfer'));
    expect(csv, contains('"SKU,1"'));
    expect(csv, contains('"Kopi ""Arabika"""'));
    expect(csv, contains('stock_movement'));
  });

  test('neutralizes spreadsheet formulas in untrusted text fields', () {
    final csv = ReportCsvExporter.build(
      businessId: 'business-1',
      currency: 'IDR',
      sales: {},
      payments: [],
      stock: [
        {
          'sku': 'SKU-2',
          'name': '=HYPERLINK("https://example.invalid","open")',
          'quantity_scaled': 1,
          'quantity_scale': 1,
          'unit': 'pcs',
        },
      ],
      movements: [],
      exportedAtUtc: DateTime.utc(2026, 12, 14),
    );

    expect(csv, contains("'=HYPERLINK"));
  });
}
