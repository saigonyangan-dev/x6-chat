/// X6 Chat user-facing copy, in one place (Chinese only for now; moving it
/// to the app's ARB files for every locale is a later step).
library;

import 'x6_flags.dart';

abstract final class X6Strings {
  // Sign-in screen
  static const welcome = '欢迎使用 $x6AppName';
  static const loginIntro = '登录 X6 账号后，会自动获取模型、配置好 X6 供应商并选好默认对话模型。';
  static String lineLabel(String line) => '$line线路';
  static const loginButton = '登录 X6';
  static const cancel = '取消';
  static const notNow = '暂不登录';
  static const aboutUpstream =
      '基于 Kelivo（AGPL-3.0）· github.com/Chevey339/kelivo';
  static const basedOnKelivo = '$x6AppName 基于开源项目 Kelivo（AGPL-3.0）';

  // Sign-in progress (X6Service.status)
  static const statusOpening = '正在打开 X6 授权页…';
  static String statusBrowser(String line) =>
      '请在浏览器中完成 X6 授权（$line线路），授权后如未自动返回，请手动切回 X6 Chat';
  static const statusBrowserFallback = '已打开浏览器，请在浏览器里完成 X6 授权，然后手动切回 X6 Chat';
  static const browserChooserTitle = '选择浏览器完成 X6 授权';
  static const noInAppBrowserTip =
      '当前默认浏览器不支持应用内授权，登录时会让你选择一个浏览器，推荐 Chrome。授权完成后请手动切回 X6 Chat。';
  static const statusToken = '正在换取令牌…';
  static const statusDeviceKey = '正在获取设备密钥…';
  static const statusSyncing = '正在同步模型…';

  // Sign-in / session errors
  static const busyLogin = '正在登录，请稍候。';
  static const stateMismatch = '授权状态不匹配，请重新登录。';
  static String authDenied(String error) => '授权被拒绝（$error）。';
  static const noCode = 'X6 未返回授权码，请重新登录。';
  static const notSignedIn = '尚未登录 X6。';
  static const sessionExpired = '会话已失效，请重新登录。';
  static const emptyCatalog = '模型目录为空，已保留上一份列表。';
  static const syncAbandoned = '已退出或重新登录，本次模型同步已放弃。';
  static const loginCancelled = '已取消登录。';
  static const browserIncomplete = '浏览器授权未完成，请重试。';
  static const loginTimeout = '等待授权超时，请重试。';
  static const loginFailed = '登录失败，请检查网络后重试。';
  static const syncFailedAfterLogin = '已登录，但模型同步失败。可稍后在「X6 账号」页点「刷新模型」重试。';

  // Account page
  static const accountTitle = 'X6 账号';
  static const status = '状态';
  static const signedIn = '已登录';
  static const signedOut = '未登录';
  static const line = '线路';
  static const account = '账号';
  static const plan = '套餐';
  static const balance = '余额';
  static const loading = '加载中…';
  static const balanceUnavailable = '余额暂时无法获取';
  static String points(String p) => '积分 $p';
  static const deviceKey = '设备密钥';
  static const deviceKeyIssued = '已获取';
  static const signedInAt = '登录时间';
  static const modelCount = '模型数';
  static const modelsSyncedAt = '模型同步';
  static const rulesRevision = '规则版本';
  static const rulesNotLoaded = '未加载';
  static const rulesBundled = '内置';
  static const rulesCached = '已缓存';
  static const rulesOnline = '在线';
  static const refreshModels = '刷新模型';
  static const refreshModelsHint = '重新获取 X6 模型列表并按规则配置';
  static String modelsSynced(int n) => '已同步 $n 个模型';
  static const checkRules = '检查规则更新';
  static const rulesUpToDate = '规则已是最新';
  static String rulesUpdated(String revision) => '已更新规则 $revision 并重新配置模型';
  static const rulesCheckFailed = '检查规则更新失败';
  static const logout = '退出登录';
  static const logoutConfirmTitle = '退出 X6 登录？';
  static const logoutConfirmBody = '退出后 X6 供应商会被停用，重新登录即可恢复。';
  static const loggedOut = '已退出 X6';
}
