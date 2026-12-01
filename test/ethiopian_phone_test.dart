import 'package:campus_eats/utils/ethiopian_phone.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes Ethiopian mobile numbers to international format', () {
    expect(normalizeEthiopianPhone('0912345678'), '+251912345678');
    expect(normalizeEthiopianPhone('912345678'), '+251912345678');
    expect(normalizeEthiopianPhone('+251 91 234 5678'), '+251912345678');
  });

  test('rejects invalid Ethiopian phone numbers', () {
    expect(normalizeEthiopianPhone('123456789'), isNull);
    expect(normalizeEthiopianPhone('+25191234567'), isNull);
  });
}
