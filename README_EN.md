# X6 Chat

An Android AI chat client that signs in with an x6 account and uses every x6 model.

[x6.ai](https://x6.ai) · [中文](README.md)

- **One account, every model**: sign in with x6; no API keys or provider setup.
- **Protocol per model**: a signed rules file (Ed25519, verified on device, with a cached and a built-in fallback) decides whether each model uses OpenAI Chat, Responses or Anthropic Messages, so new models work without an app update.
- **China / global lines**, chosen at sign-in.
- **Local data**: chats, settings and files stay on the device; optional WebDAV or S3 backup.
- **Full feature set** from upstream Kelivo: web search, MCP, skills, memory, vision, workspaces.

Status: in testing, no release yet. Android arm64 only.

Build:

```
flutter build apk --release --target-platform android-arm64 \
  --dart-define=X6_BUILD=true --dart-define-from-file=x6-config.json
```

`x6-config.json` (see `x6-config.example.json`) holds the service endpoints and is not in this repository; neither is the signed rules file (see `assets/x6/README.md`). Without `X6_BUILD=true` the app builds as stock Kelivo.

X6 changes live in `lib/x6/`, `test/x6/`, `assets/x6/` and `android/app/src/x6/`, plus small hooks in upstream files.

X6 Chat is a modified version of [Kelivo](https://github.com/Chevey339/kelivo) by Chevey339. Licensed under AGPL-3.0 (see `LICENSE`). Modified by x6.ai, December 2026.
