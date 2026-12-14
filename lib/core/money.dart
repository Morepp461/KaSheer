import 'package:intl/intl.dart';

int currencyScale(String currency) {
  const zeroDecimal = {'IDR', 'JPY', 'KRW', 'VND', 'CLP'};
  return zeroDecimal.contains(currency.toUpperCase()) ? 0 : 2;
}

int parseMoneyToMinor(String input, String currency) {
  final value = input.trim().replaceAll(' ', '');
  if (value.isEmpty) throw const FormatException('Nominal wajib diisi.');
  final normalized = value.replaceAll(',', '.');
  final parts = normalized.split('.');
  if (parts.length > 2 || parts.any((part) => part.isEmpty && parts.length > 1)) {
    throw const FormatException('Format nominal tidak valid.');
  }
  final scale = currencyScale(currency);
  final whole = int.tryParse(parts.first.replaceAll('.', ''));
  if (whole == null || whole < 0) throw const FormatException('Nominal tidak valid.');
  var fraction = 0;
  if (parts.length == 2) {
    if (scale == 0 || parts[1].length > scale || int.tryParse(parts[1]) == null) {
      throw const FormatException('Jumlah angka desimal tidak sesuai mata uang.');
    }
    fraction = int.parse(parts[1].padRight(scale, '0'));
  }
  final multiplier = scale == 0 ? 1 : 100;
  final result = whole * multiplier + fraction;
  if (result > 9007199254740991) throw const FormatException('Nominal terlalu besar.');
  return result;
}

String formatMoney(int minor, String currency) {
  final scale = currencyScale(currency);
  final formatter = NumberFormat.currency(
    locale: currency == 'IDR' ? 'id_ID' : 'en_US',
    name: currency,
    decimalDigits: scale,
  );
  return formatter.format(minor / (scale == 0 ? 1 : 100));
}
