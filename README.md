<div align="center">

<img src="assets/app_icon.png" alt="Nova" width="112" />

# Nova

**An open-source cross-platform LLM client for mobile and desktop.**

Built on [Kelivo](https://github.com/Chevey339/kelivo) (AGPL-3.0) with high-availability multi-key scheduling, on-demand context recall, image generation parameter panels & tools, a dedicated translation page, DEVsearch debugging, and cross-platform workspace sandboxes.

<p>
  <a href="https://github.com/DEV-STAR-CN/NOVA/releases/latest"><img src="https://img.shields.io/github/v/release/DEV-STAR-CN/NOVA?style=flat-square&amp;label=release" alt="Latest release" /></a>
  <a href="https://github.com/DEV-STAR-CN/NOVA/stargazers"><img src="https://img.shields.io/github/stars/DEV-STAR-CN/NOVA?style=flat-square" alt="Stars" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/DEV-STAR-CN/NOVA?style=flat-square" alt="License" /></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/built%20with-Flutter-02569B?style=flat-square&amp;logo=flutter&amp;logoColor=white" alt="Built with Flutter" /></a>
</p>

[GitHub Releases](https://github.com/DEV-STAR-CN/NOVA/releases) · [Getting Started](#-getting-started) · [Building from Source](#-building-from-source) · [Report an Issue](https://github.com/DEV-STAR-CN/NOVA/issues)

**English** · [简体中文](README_ZH_CN.md)

</div>

## 💡 Overview

Nova is a cross-platform LLM client built with Flutter for Android, iOS, macOS, Windows, and Linux, evolving on top of [Kelivo](https://github.com/Chevey339/kelivo) (currently synced to the v1.3.9 architecture).

Connect your own API keys or sign in with a supported subscription to switch between OpenAI, Gemini, Claude, DeepSeek, OpenRouter, and any OpenAI-compatible service in one app. Bind a conversation to a **workspace** so models can read/edit files, run commands inside a Linux sandbox on mobile or a native shell on desktop, and call MCP servers and skills. Conversations, settings, and attachments stay local, with optional WebDAV, S3-compatible, or local backups.

## 🌟 Nova Highlights

### 🔑 Multi-Key Management & High-Availability Scheduling

- **Priority Tiers & Load Balancing**: Assign priority tiers (1–10, lower is higher priority) to each API key with **Priority / Round-Robin / Least-Used / Random** balancing within the same tier. Automatically falls back to lower tiers when keys fail, with cooldown and recovery tracking.
- **Per-Key Controls**: Key aliases, automatic and manual model grouping tags, price multipliers, and per-key request format overrides (OpenAI / Gemini / Anthropic).
- **In-Chat Key Switching**: Switch keys directly beside the model picker in the chat input bar; automatically fails over to another available key if an error occurs before a response starts.
- **First-Token Timeout Auto-Retry**: Automatically aborts, retries, and rotates keys when streaming exceeds the configured first-token timeout, up to the maximum wait duration.
- **Multi-Endpoint Latency Routing**: Add up to 10 backup base URLs (with image-endpoint tagging). Requests probe endpoints for latency, route to the fastest responder, and fail over automatically on network errors.

### 🧠 Context Saving & On-Demand Recall (`context_recall`)

- **Automatic History Omission**: Replaces older historical images and tool outputs with lightweight placeholders beyond the configured recent turns (1–100), cutting token usage in long conversations.
- **On-Demand Retrieval**: Models can fetch omitted items when needed via the built-in `context_recall` tool, supporting pinned items and configurable max exposed entries.
- **Context Controls**: Also supports per-assistant context message limits and manual context compression into a new conversation.

### 🎨 Image Generation Panel & Tool

- **Input Bar Drawing Parameter Panel**: Configure aspect ratio, clarity/resolution, quality, background, count, output format/compression, resolution presets, and custom fields directly from the chat input bar, saved per provider + model and included in backups.
- **Protocol & Relay Adaptation**: Supports OpenRouter (`input_references`), Gemini native `imageConfig`, and OpenAI-compatible relays. Relays default to converting aspect ratio and resolution into `size=WxH`, automatically falling back to raw fields on HTTP 400/422 and remembering the choice.
- **Image Services & `image_generate` Tool**: Configure dedicated image models under **Settings → Image Generation Services**. Agents invoke `image_generate` in two steps (`search_model` to inspect supported parameters and reference limits, then `generate_model`), with pre-generation confirmation enabled by default.

### 🌐 Dedicated Translation Page

- Separate layouts for mobile and desktop with persistent multi-language target selection, extra translation instructions, independent translation model persistence, streaming output, and cancellation.

### 🛠️ DEVsearch Dual Mode & Debugging Tools

- Located under **Settings → Debug → DEV Search**, supporting **Online Mode** (real `search_web` with `stripFictionalSources` anti-hallucination URL filtering) and **Offline / No-Tool Mode** (template variable simulation).
- Supports `json` and `text` output validation formats, custom test tools, and a Tool Availability Probe.

## ✨ Cross-Platform Capabilities

Nova inherits and refines Kelivo's full feature set:

- **Models & Providers**: Native OpenAI Chat Completions & Responses API, Google Gemini & Vertex AI, Anthropic Claude, and any OpenAI-compatible endpoint; direct sign-in for ChatGPT (Codex), Grok, and Kimi Code with quota tracking; provider/model/assistant-level custom headers and body, per-provider HTTP/HTTPS/SOCKS5 proxy, Claude prompt caching, and QR/text config sharing.
- **Agents, Workspaces & Sandboxes**: Eight workspace tools (`shell`, `read_file`, `view_image`, `write_file`, `edit_file`, `list_dir`, `glob`, `grep`). Android runs Ubuntu/Debian/Alpine via PRoot; iOS bundles Alpine via iSH; desktop runs in the native system shell. Supports external folder mounting, shared environment variables, command approvals, and Full Access mode.
- **Skills & MCP**: Import skills from Markdown, `.md`/`.zip`, or GitHub URLs; connect MCP servers over Streamable HTTP, SSE, or STDIO (with OAuth sign-in, JSON import, per-tool approval, and a built-in fetch server).
- **Assistants, Memory & Interaction**: Per-assistant configuration, auto-organized long-term memory (identity, workflow, voice, instructions), world books (keyword/regex triggers), instruction injection cards, built-in browser & Intelligent UI, scheduled tasks (Android & desktop), and device tools.
- **Search, Voice & Multimodal**: 24 web search services, multi-engine TTS, speech recognition (including offline `sherpa-onnx` and cloud ASR), and multimodal inputs (images, PDF, Word, code, audio) with vision OCR.
- **Reading, Appearance & Data**: Markdown, syntax highlighting, LaTeX math, Mermaid diagrams (PNG export), HTML preview, conversation branching & export, minimap, usage heatmaps; light/dark themes, frosted glass bubbles, custom fonts; WebDAV, S3, and local backup/restore, local snapshots, and Cherry Studio / Chatbox import.

## 🚀 Getting Started

1. **Add a Provider**: Open **Settings → Providers**, enter an API key (multiple keys and endpoints supported) or add a custom endpoint and fetch models, or sign in via **Accounts** for ChatGPT, Grok, or Kimi Code.
2. **Start Chatting**: Pick a model in the input bar and toggle web search, MCP, tools, reasoning effort, or the drawing parameter panel as needed.
3. **Enable a Workspace (Optional)**: Open **Settings → Workspace & environment** to create a workspace and bind it to a chat. On Android and iOS, install/prepare the Linux sandbox on the same page first.

## 📊 Platform Differences

| Capability | Android | iOS | macOS / Windows / Linux |
| --- | --- | --- | --- |
| Workspace runtime | Linux sandbox (PRoot) | Linux sandbox (iSH) | Native shell |
| Linux distributions | Ubuntu, Debian, Alpine or imported rootfs | Alpine (included) | — |
| Terminal | In-app | In-app | System terminal |
| Outside folder access | Up to 10 mounted folders | Up to 10 mounted folders | Link any local folder |
| MCP over STDIO | In sandbox | In sandbox | Native |
| Scheduled tasks | ✓ | — | ✓ |
| Background generation | Notification, Live Updates, floating capsule | Extra background time, Live Activities | While app is running |
| Platform device tools | Calendar, location, screen time | Calendar, location, weather, reminders, Health | — |
| Global shortcut & tray | — | — | ✓ |

> On desktop, workspace commands run with your user account permissions without sandboxing. Keep command approval enabled for workspaces containing important files.

## 🔧 Building from Source

**Requirements**

- Flutter `>=3.44.9` (Dart `^3.12.1`, see [`pubspec.yaml`](pubspec.yaml))
- Platform toolchain: Android SDK, Xcode, or Visual Studio with the "Desktop development with C++" workload
- Linux only (Debian/Ubuntu): `clang cmake ninja-build pkg-config libgtk-3-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libkeybinder-3.0-dev libayatana-appindicator3-dev`
- iOS only: `brew install meson ninja llvm lld`
- Android only: `python3`, `curl`, `tar`

**Build Steps**

```bash
git clone https://github.com/DEV-STAR-CN/NOVA.git
cd NOVA

# After cloning, copy the fallback secrets template (do not commit real secrets)
cp lib/secrets/fallback.dart.example lib/secrets/fallback.dart

flutter pub get
flutter gen-l10n
flutter run
```

Several dependencies are vendored under [`dependencies/`](dependencies) and referenced by path. See [AGENTS.md](AGENTS.md) and [CLAUDE.md](CLAUDE.md) for project structure and conventions.

<details>
<summary><strong>Fork Maintenance, Identifiers &amp; Celix Migration (click to expand)</strong></summary>

### Package & Internal Identifiers

To keep Nova installable alongside Kelivo while minimizing upstream merge conflicts, user-facing names and application IDs are updated to Nova while select internal identifiers intentionally remain Kelivo:

| Item | Value | Notes |
| --- | --- | --- |
| Android `applicationId` | `fork.star.nova` | Updated; coexists with Kelivo and legacy Celix |
| Android `namespace` / Kotlin package | `com.psyche.kelivo` | Preserved for `Java_com_psyche_kelivo_*` JNI bindings |
| OAuth callback scheme (Android / iOS) | `fork.star.nova` | Updated to avoid callback collisions |
| Dart package name (`package:Kelivo/...`) | `Kelivo` | Preserved to minimize diff against upstream |
| Database file name | `kelivo.db` | Preserved for backup compatibility with Kelivo |
| Windows executable | `nova.exe` | Updated (`BINARY_NAME` in `windows/CMakeLists.txt`) |

### Post-Upstream-Merge Localization Script

After merging upstream changes, re-apply brand replacements in l10n values and regenerate:

```bash
python tool/nova_brand_l10n.py Kelivo Nova
flutter gen-l10n
```

### Migrating from Legacy Celix (`fork.star.celix`)

1. Export a backup in legacy Celix (**Settings → Backup**);
2. Install Nova (`fork.star.nova`, which coexists with legacy Celix);
3. Import the backup in Nova.

</details>

## 🤝 Contributing

Issues and pull requests are welcome. Before submitting, run the standard checks:

```bash
dart format lib test
dart analyze --fatal-infos lib test
flutter test
```

## 🙏 Acknowledgements

- [Kelivo](https://github.com/Chevey339/kelivo): The upstream project (AGPL-3.0) powering Nova's cross-platform architecture and core capabilities.
- [RikkaHub](https://github.com/re-ovo/rikkahub): Inspired Kelivo/Nova's interface design.
- [Minis](https://github.com/OpenMinis/OpenMinis): Its [iSH-ARM64](https://github.com/OpenMinis/ish-arm64) port and workspace design power the iOS Linux sandbox.
- [iSH](https://github.com/ish-app/ish): The upstream Linux shell for iOS behind the iOS sandbox.
- [PRoot](https://github.com/termux/proot) and [Termux](https://termux.dev): Powering the Android Linux sandbox.
- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx): Providing offline speech recognition.
- Every open-source package listed in [`pubspec.yaml`](pubspec.yaml).

Full third-party notices for sandbox components are in [`ios/sandbox/NOTICE`](ios/sandbox/NOTICE) and [`android/app/src/main/jniLibs/NOTICE`](android/app/src/main/jniLibs/NOTICE).

## 📄 License

Nova is licensed under the [GNU Affero General Public License v3.0](LICENSE).
