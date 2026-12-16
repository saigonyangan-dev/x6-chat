/// X6 lines (regions), as the X6 core plugin configures them
/// (`@x6_ai/dsh-plugin-x6-core` host config: `lines`).
library;

// Real origins are not in the source: the release build passes them with
// --dart-define-from-file (a private file kept outside the repository).
// Without them the app points at placeholder hosts and cannot sign in.

class X6Line {
  const X6Line({
    required this.id,
    required this.label,
    required this.origin,
    required this.harnessOrigin,
  });

  final String id;
  final String label;

  /// Data plane origin (`{origin}/v1` is the OpenAI/Anthropic compatible API).
  final String origin;

  /// Harness API origin (`{harnessOrigin}/harness/v1` holds OAuth + devices).
  final String harnessOrigin;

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
