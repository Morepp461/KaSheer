import 'package:flutter_test/flutter_test.dart';
import 'package:kasheer/core/money.dart';

void main() {
  group('parseMoneyToMinor', () {
    test('parses Indonesian whole-rupiah grouping', () {
      expect(parseMoneyToMinor('12.500', 'IDR'), 12500);
      expect(parseMoneyToMinor('12,500', 'IDR'), 12500);
    });

    test('parses decimal currencies without floating point', () {
      expect(parseMoneyToMinor('12.50', 'USD'), 1250);
      expect(parseMoneyToMinor('12,50', 'EUR'), 1250);
      expect(parseMoneyToMinor('1,234.56', 'USD'), 123456);
      expect(parseMoneyToMinor('1.234,56', 'EUR'), 123456);
      expect(parseMoneyToMinor('12,500', 'USD'), 1250000);
      expect(parseMoneyToMinor('1.234', 'EUR'), 123400);
    });

    test('rejects excessive decimal precision', () {
      expect(() => parseMoneyToMinor('1.2345', 'USD'), throwsFormatException);
    });
  });
}
