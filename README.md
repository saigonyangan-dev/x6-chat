# X6 Chat

用 x6 账号登录、直接使用 x6 全部模型的 AI 对话客户端（Android）。

[x6.ai](https://x6.ai) · [English](README_EN.md)

## 它做什么

- **一个账号，全部模型**：用 x6 账号登录，不用自己填 API Key、不用配置供应商。
- **按模型自动选协议**：每个模型走 OpenAI Chat、Responses 还是 Anthropic Messages，由签名规则决定。App 启动时拉取最新规则并验签（Ed25519），验签失败就用上一份缓存或内置规则，新上线的模型不用发新版就能用。
- **国内 / 全球线路**：登录时选择线路。
- **数据在本机**：对话、设置、文件都存在手机上，可自行备份到 WebDAV 或 S3。
- **保留完整能力**：联网搜索、MCP、技能、记忆、识图、工作区（让模型读写文件、执行命令）等功能沿用上游 Kelivo。

## 当前状态

测试阶段，尚未发布安装包。只出 Android arm64。

## 从源码构建

```
flutter build apk --release --target-platform android-arm64 \
  --dart-define=X6_BUILD=true --dart-define-from-file=x6-config.json
```

`x6-config.json` 填写服务地址，格式见 `x6-config.example.json`，不随仓库提供。签名规则文件也不在仓库内（见 `assets/x6/README.md`）。不加 `X6_BUILD=true` 时构建出的是原版 Kelivo。

## 代码结构

x6 相关改动集中在 `lib/x6/`、`test/x6/`、`assets/x6/`、`android/app/src/x6/`，其余是对上游文件的少量接入点。

## 致谢与许可

X6 Chat 基于 [Kelivo](https://github.com/Chevey339/kelivo)（作者 Chevey339）修改，感谢上游的出色工作。本项目沿用 AGPL-3.0 许可（见 `LICENSE`），修改方为 x6.ai，2026 年 12 月。
