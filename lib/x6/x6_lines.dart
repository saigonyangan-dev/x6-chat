/// X6 lines (regions), as the X6 core plugin configures them
/// (`@x6_ai/dsh-plugin-x6-core` host config: `lines`).
library;

import 'x6_secret.dart';

// Real origins are not in the source: the release build passes them with
// --dart-define-from-file (a private file kept outside the repository).
// Without them the app points at placeholder hosts and cannot sign in.
// Release values are sealed (see x6_secret.dart) and revealed on first use.

/// A build-time X6 address that cannot be used: missing or unreadable (the
/// sealed value did not decrypt) or not `https`. The message names which
/// address and why, never the value itself.
class X6ConfigException implements Exception {
  const X6ConfigException(this.message);

  final String message;

  @override
  String toString() => 'X6ConfigException: $message';
}

/// [value] (an already revealed origin or URL) when it is a usable X6
/// address: non-empty, `https`, with a host. Throws [X6ConfigException]
/// otherwise. X6 traffic carries the device key, so plain `http` is refused
/// here (the app's cleartext policy stays as it is for local models / MCP).
String x6RequireHttps(String value, String what) {
  final v = value.trim();
  if (v.isEmpty) {
    throw X6ConfigException('X6 $what不可用：构建配置缺失或解密失败，请安装官方版本。');
  }
  final uri = Uri.tryParse(v);
  if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
    throw X6ConfigException('X6 $what必须是 https 地址，已拒绝使用。');
  }
  return v;
}

class X6Line {
  const X6Line({
    required this.id,
    required this.label,
    required this._origin,
    required this._harnessOrigin,
  });

  final String id;
  final String label;

  /// Data plane origin (`{origin}/v1` is the OpenAI/Anthropic compatible API).
  /// Throws [X6ConfigException] when it is empty (decryption failed) or not
  /// https.
  String get origin => x6RequireHttps(x6Reveal(_origin), '服务地址');
  final String _origin;

  /// Harness API origin (`{harnessOrigin}/harness/v1` holds OAuth + devices).
  /// Throws [X6ConfigException] like [origin].
  String get harnessOrigin =>
      x6RequireHttps(x6Reveal(_harnessOrigin), '登录服务地址');
  final String _harnessOrigin;

  /// `{harnessOrigin}/harness/v1`.
  String get harnessBase => '${_trim(harnessOrigin)}/harness/v1';

  /// `{origin}/v1`, the base URL every protocol uses in Kelivo (its Claude
  /// client appends `/messages`, its OpenAI client `/responses` or
  /// `/chat/completions`).
  String get dataPlaneBase => '${_trim(origin)}/v1';

  static String _trim(String s) => s.replaceFirst(RegExp(r'/+$'), '');
}

const x6LineCn = X6Line(
  id: 'cn',
  label: '国内',
  origin: String.fromEnvironment(
    'X6_CN_ORIGIN',
    defaultValue: 'https://api.cn.example.invalid',
  ),
  harnessOrigin: String.fromEnvironment(
    'X6_CN_HARNESS',
    defaultValue: 'https://harness.cn.example.invalid',
  ),
);

const x6LineGlobal = X6Line(
  id: 'global',
  label: '全球',
  origin: String.fromEnvironment(
    'X6_GLOBAL_ORIGIN',
    defaultValue: 'https://api.global.example.invalid',
  ),
  harnessOrigin: String.fromEnvironment(
    'X6_GLOBAL_HARNESS',
    defaultValue: 'https://harness.global.example.invalid',
  ),
);

const x6Lines = [x6LineCn, x6LineGlobal];

/// The line for [id]; the plugin's legacy `default` id is `cn`; unknown → cn.
X6Line x6LineById(String? id) {
  for (final l in x6Lines) {
    if (l.id == id) return l;
  }
  return x6LineCn;
}
