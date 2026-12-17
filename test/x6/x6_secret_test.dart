import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/x6/x6_secret.dart';

void main() {
  test('plain values pass through', () {
    expect(
      x6Reveal('https://api.example.invalid'),
      'https://api.example.invalid',
    );
  });
  test('reveals a value sealed by seal-x6-config.py', () {
    // python3 seal-x6-config.py with {"X6_RULES_URLS": "https://a.example.invalid/r.json,https://b.example.invalid/r.json"}
    expect(
      x6Reveal(_sealed),
      'https://a.example.invalid/r.json,https://b.example.invalid/r.json',
    );
  });
  test('garbage reveals empty', () {
    expect(x6Reveal('x6s1:!!'), '');
    expect(x6Reveal('x6s1:AA'), '');
  });
}

const _sealed =
    'x6s1:PMMszxd-k79T4aJJ9_f87HshzYtOkOodc2dbh1j8KkH13gB8UHfGqdurnBMwh-ms-5_7PJ1bwgfXk4MRrDGLg6alG9Ir';
