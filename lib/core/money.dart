import 'package:intl/intl.dart';

int currencyScale(String currency) {
  const zeroDecimal = {'BIF', 'CLP', 'DJF', 'GNF', 'IDR', 'ISK', 'JPY', 'KMF', 'KRW', 'MGA', 'PYG', 'RWF', 'UGX', 'VND', 'VUV', 'XAF', 'XOF', 'XPF'};
  return zeroDecimal.contains(currency.toUpperCase()) ? 0 : 2;
}

int parseMoneyToMinor(String input, String currency) {
  var value = input.trim().replaceAll(' ', '');
  if (value.isEmpty) throw const FormatException('Nominal wajib diisi.');
  final scale = currencyScale(currency);
  if (scale == 0) {
    value = value.replaceAll('.', '').replaceAll(',', '');
    final whole = int.tryParse(value);
    if (whole == null || whole < 0) throw const FormatException('Nominal tidak valid.');
    if (whole > 9007199254740991) throw const FormatException('Nominal terlalu besar.');
    return whole;
  }

  if (value.contains(',') && value.contains('.')) {
    if (value.lastIndexOf(',') > value.lastIndexOf('.')) {
      value = value.replaceAll('.', '').replaceAll(',', '.');
    } else {
      value = value.replaceAll(',', '');
    }
  } else if (value.contains(',')) {
    final trailing = value.split(',').last;
    value = trailing.length == 3 ? value.replaceAll(',', '') : value.replaceAll(',', '.');
  } else if (value.contains('.')) {
    final trailing = value.split('.').last;
    if (trailing.length == 3) value = value.replaceAll('.', '');
  }

  final parts = value.split('.');
  if (parts.length > 2 || parts.any((part) => part.isEmpty)) {
    throw const FormatException('Format nominal tidak valid.');
  }
  final whole = int.tryParse(parts.first);
  if (whole == null || whole < 0) throw const FormatException('Nominal tidak valid.');
  var fraction = 0;
  if (parts.length == 2) {
    if (parts[1].length > scale || int.tryParse(parts[1]) == null) {
      throw const FormatException('Jumlah angka desimal tidak sesuai mata uang.');
    }
    fraction = int.parse(parts[1].padRight(scale, '0'));
  }
  final result = whole * 100 + fraction;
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
