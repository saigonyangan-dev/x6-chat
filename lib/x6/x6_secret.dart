/// Build-time values (service origins, rules URLs) arrive sealed so they do
/// not sit in the APK as plain strings. A sealed value is `x6s1:` + base64url
/// of a 4-byte salt followed by the bytes XORed with a salt-seeded xorshift32
/// stream and a fixed key. This only keeps the values out of `strings` and a
/// casual decompile; anyone who runs the app and watches its traffic still
/// sees the hosts, so server-side checks remain the real protection.
/// Unsealed values pass through unchanged (tests, local builds).
library;

import 'dart:convert';
import 'dart:typed_data';

const _prefix = 'x6s1:';
const _k = <int>[
  68,
  183,
  104,
  139,
  177,
  217,
  121,
  34,
  25,
  150,
  58,
  57,
  105,
  74,
  223,
  76,
];
final _cache = <String, String>{};

String x6Reveal(String value) {
  if (!value.startsWith(_prefix)) return value;
  final hit = _cache[value];
  if (hit != null) return hit;
  final Uint8List b;
  try {
    b = base64Url.decode(base64Url.normalize(value.substring(_prefix.length)));
  } on FormatException {
    return '';
  }
  if (b.length < 4) return '';
  var s = ((b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]) ^ 0x9E3779B9;
  s &= 0xFFFFFFFF;
  if (s == 0) s = 1;
  final out = Uint8List(b.length - 4);
  for (var i = 0; i < out.length; i++) {
    s ^= (s << 13) & 0xFFFFFFFF;
    s ^= s >> 17;
    s ^= (s << 5) & 0xFFFFFFFF;
    out[i] = b[i + 4] ^ (s & 0xFF) ^ _k[i % _k.length];
  }
  final String text;
  try {
    text = utf8.decode(out);
  } on FormatException {
    return '';
  }
  return _cache[value] = text;
}
