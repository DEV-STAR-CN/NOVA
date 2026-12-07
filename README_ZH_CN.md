<div align="center">

<img src="assets/app_icon.png" alt="Nova" width="112" />

# Nova

**开源的跨平台 LLM 客户端，覆盖手机与桌面。**

基于 [Kelivo](https://github.com/Chevey339/kelivo)（AGPL-3.0）构建与演进：多 Key 高可用调度、上下文按需召回、生图参数面板与工具、独立翻译页、DEVsearch 调试与跨端工作区沙盒。

<p>
  <a href="https://github.com/DEV-STAR-CN/NOVA/releases/latest"><img src="https://img.shields.io/github/v/release/DEV-STAR-CN/NOVA?style=flat-square&amp;label=release" alt="Latest release" /></a>
  <a href="https://github.com/DEV-STAR-CN/NOVA/stargazers"><img src="https://img.shields.io/github/stars/DEV-STAR-CN/NOVA?style=flat-square" alt="Stars" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/DEV-STAR-CN/NOVA?style=flat-square" alt="License" /></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/built%20with-Flutter-02569B?style=flat-square&amp;logo=flutter&amp;logoColor=white" alt="Built with Flutter" /></a>
</p>

[GitHub Releases](https://github.com/DEV-STAR-CN/NOVA/releases) · [快速上手](#-快速上手) · [从源码构建](#-从源码构建) · [反馈问题](https://github.com/DEV-STAR-CN/NOVA/issues)

[English](README.md) · **简体中文**

</div>

## 💡 简介

Nova 是基于 Flutter 构建的跨平台 LLM 客户端，支持 Android、iOS、macOS、Windows 和 Linux，基于开源项目 [Kelivo](https://github.com/Chevey339/kelivo)（当前同步至 v1.3.9 架构）持续增强。

你可以填入自己的 API Key，或直接登录支持的订阅账号，在同一个应用中切换 OpenAI、Gemini、Claude、DeepSeek、OpenRouter 及任意 OpenAI 兼容服务；也可以为对话绑定**工作区**，让模型在手机端 Linux 沙盒或桌面端本机 Shell 中读写文件、执行命令、调用 MCP 与技能。所有对话、设置与附件均保存在本地，并支持 WebDAV、S3 兼容存储与本地备份。

## 🌟 Nova 核心增强

### 🔑 多 Key 管理与高可用调度

- **优先级分层与同层负载均衡**：支持为每个 API Key 设置优先级（1–10，数字越小越优先），同一优先级内支持**优先级 / 轮询 / 最少使用 / 随机**四种调度策略；高优先级 Key 被拒或异常时自动降级到下一层，并支持失败冷却与自动恢复。
- **精细化 Key 配置**：支持 Key 别名、按模型自动/手动分组标签、价格倍率，以及单 Key 级别的请求格式覆盖（OpenAI / Gemini / Anthropic）。
- **聊天中即时切 Key**：输入框模型按钮旁提供 Key 切换入口；所选 Key 在回复前出错时可自动切换其他可用 Key。
- **首字超时自动重试**：流式回复超过设定“首字超时”仍未收到首字时自动中断重发并切换 Key，直到达到“最长等待”时间。
- **多请求地址测速选路**：Base URL 支持添加最多 10 个备用地址并标记生图端点，请求时自动测速选择最先响应的地址并在不通时自动切换。

### 🧠 上下文节省与按需召回（Context Saving & `context_recall`）

- **自动省略历史载荷**：按保留最近轮数（1–100）自动将更早对话中的历史图片与工具调用结果替换为轻量占位符，显著降低长对话的 Token 消耗。
- **模型按需取回**：模型需要查看早期细节时，可通过内置 `context_recall` 工具按需召回被省略的条目，支持置顶与最大暴露条目数配置。
- **上下文管理**：同时支持助手级别上下文消息数限制，以及手动压缩上下文开启新对话。

### 🎨 生图参数面板与生图工具

- **输入栏绘图参数面板**：在聊天输入栏打开绘图参数，支持比例、清晰度、质量、背景、生成数量、输出格式/压缩、分辨率预设与自定义参数，按“供应商 + 模型”保存并随备份同步。
- **多端协议与中转适配**：适配 OpenRouter（`input_references`）、Gemini 原生 `imageConfig` 与 OpenAI 兼容中转站；中转站默认将比例与清晰度换算为 `size=WxH` 发送，遇到 400/422 时自动回退为原样字段并记住该选择。
- **生图服务与 `image_generate` 工具**：在 **设置 → 生图服务** 中配置独立生图模型后，智能体可通过 `image_generate` 进行两步调用（先 `search_model` 查询参数与参考图上限，再 `generate_model` 生成），默认开启生成前确认。

### 🌐 独立翻译页

- 提供手机端与桌面端独立布局，支持多语言目标选择与记忆、附加翻译指令、独立翻译模型记忆，以及流式输出与随时取消。

### 🛠️ DEVsearch 双模式与调试工具

- 位于 **设置 → 调试 → DEV 搜索**，支持**联网模式**（真实 `search_web` 检索 + `stripFictionalSources` 防虚构链接过滤）与**离线/无工具模式**（模板变量模拟）。
- 支持 `json` / `text` 双输出校验格式，并提供自定义测试工具与工具可用性探测（Tool Availability Probe）。

## ✨ 跨端完整能力

Nova 完整继承并持续完善上游 Kelivo 的核心功能体系：

- **多协议与账号登录**：原生支持 OpenAI Chat Completions & Responses API、Google Gemini & Vertex AI、Anthropic Claude 及任意 OpenAI 兼容接口；支持 ChatGPT（Codex）、Grok、Kimi Code 账号直接登录并查看用量额度；支持供应商/模型/助手三级自定义请求头与请求体、每供应商独立 HTTP/HTTPS/SOCKS5 代理、Claude 提示词缓存、二维码/文本分享配置。
- **智能体、工作区与跨端沙盒**：绑定工作区后提供 `shell`、`read_file`、`view_image`、`write_file`、`edit_file`、`list_dir`、`glob`、`grep` 八个工具；Android 通过 PRoot 运行 Ubuntu/Debian/Alpine，iOS 内置基于 iSH 的 Alpine，桌面端使用本机 Shell；支持挂载外部文件夹、共享环境变量、命令审批与完全访问模式。
- **Skills 与 MCP**：支持从 Markdown、`.md`/`.zip` 或 GitHub 链接导入 Skills；支持 Streamable HTTP、SSE 与 STDIO 协议的 MCP 服务器（含 OAuth 登录、JSON 导入、按工具审批与内置 fetch 服务器）。
- **助手、记忆与增强交互**：独立助手配置、长期记忆自动整理（身份 / 工作流 / 语气 / 指令）、世界书（关键词与正则触发）、指令注入卡片、内置浏览器与 Intelligent UI、定时任务（Android 与桌面端）、设备工具（日历、定位、健康数据等）。
- **搜索、语音与多模态**：24 种联网搜索服务、多引擎 TTS、语音识别（含 `sherpa-onnx` 离线模型与多云端 ASR）、图片/PDF/Word/代码/音频多模态输入与视觉 OCR。
- **阅读、外观与数据管理**：Markdown、代码高亮、LaTeX 公式、Mermaid 图表（导出 PNG）、HTML 预览、对话分支与导出、长对话迷你地图、使用统计热力图；浅色/深色主题、毛玻璃气泡、自定义字体；WebDAV / S3 / 本地备份恢复、本地快照与 Cherry Studio / Chatbox 导入。

## 🚀 快速上手

1. **添加模型供应商**：打开 **设置 → 供应商**，填入预置供应商 API Key（支持多 Key 与多地址）或自定义接口并拉取模型列表；也可在 **账号登录** 页直接登录 ChatGPT、Grok 或 Kimi Code。
2. **开始对话**：在输入栏选择模型，按需开启联网搜索、MCP、工具、推理强度或绘图参数面板。
3. **启用工作区（可选）**：打开 **设置 → 工作区与环境** 创建工作区并在对话中绑定；Android / iOS 首次使用需先在同一页面准备 Linux 沙盒环境。

## 📊 平台差异

| 能力 | Android | iOS | macOS / Windows / Linux |
| --- | --- | --- | --- |
| 工作区运行环境 | Linux 沙盒（PRoot） | Linux 沙盒（iSH） | 本机 Shell |
| Linux 发行版 | Ubuntu、Debian、Alpine 或导入 rootfs | Alpine（内置） | — |
| 终端 | 应用内终端 | 应用内终端 | 系统终端 |
| 外部文件夹访问 | 最多挂载 10 个文件夹 | 最多挂载 10 个文件夹 | 链接任意本地文件夹 |
| STDIO 类型 MCP | 在沙盒中运行 | 在沙盒中运行 | 本机运行 |
| 定时任务 | ✓ | — | ✓ |
| 后台生成 | 常驻通知、实时通知、任务悬浮窗 | 增强后台运行、实时活动 | 应用运行期间 |
| 平台专属设备工具 | 日历、定位、屏幕使用时间 | 日历、定位、天气、提醒事项、健康数据 | — |
| 全局快捷键与系统托盘 | — | — | ✓ |

> 桌面端工作区命令以当前用户权限直接运行且无沙盒隔离，涉及重要目录时请保持开启命令审批。

## 🔧 从源码构建

**环境要求**

- Flutter `>=3.44.9`（Dart `^3.12.1`，见 [`pubspec.yaml`](pubspec.yaml)）
- 对应平台工具链：Android SDK、Xcode，或安装了“使用 C++ 的桌面开发”的 Visual Studio
- Linux 额外依赖（Debian/Ubuntu）：`clang cmake ninja-build pkg-config libgtk-3-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libkeybinder-3.0-dev libayatana-appindicator3-dev`
- iOS 额外依赖：`brew install meson ninja llvm lld`
- Android 额外依赖：`python3`、`curl`、`tar`

**构建步骤**

```bash
git clone https://github.com/DEV-STAR-CN/NOVA.git
cd NOVA

# 首次克隆后，复制 fallback 密钥模板（请勿填入真实密钥并提交）
cp lib/secrets/fallback.dart.example lib/secrets/fallback.dart

flutter pub get
flutter gen-l10n
flutter run
```

部分依赖源码位于 [`dependencies/`](dependencies) 并通过路径引用，无需额外配置。项目结构与开发规范见 [AGENTS.md](AGENTS.md) 与 [CLAUDE.md](CLAUDE.md)。

<details>
<summary><strong>分支维护、包名标识与旧版 Celix 迁移说明（点击展开）</strong></summary>

### 包名与内部标识说明

为了在保持独立安装身份的同时降低合并上游 Kelivo 的冲突成本，Nova 仅修改用户可见身份与构建产物名称，故意保留部分内部代码标识：

| 位置 | 值 | 说明 |
| --- | --- | --- |
| Android `applicationId` | `fork.star.nova` | 已修改，可与 Kelivo 及旧版 Celix 共存安装 |
| Android `namespace` / Kotlin 包路径 | `com.psyche.kelivo` | 故意保留，避免改动原生 `Java_com_psyche_kelivo_*` JNI 绑定 |
| OAuth 回调 scheme（Android / iOS） | `fork.star.nova` | 已修改，避免与同机 Kelivo 冲突 |
| Dart 包名（`package:Kelivo/...`） | `Kelivo` | 故意保留，最小化与上游的 diff |
| 数据库文件名 | `kelivo.db` | 故意保留，确保与 Kelivo 备份格式互通 |
| Windows 可执行文件名 | `nova.exe` | 已修改（`windows/CMakeLists.txt` 的 `BINARY_NAME`） |

### 合并上游后的本地化脚本

合并上游后若翻译文案被还原为 Kelivo，可重新执行品牌替换并重新生成 l10n 文件：

```bash
python tool/nova_brand_l10n.py Kelivo Nova
flutter gen-l10n
```

### 从旧版 Celix（`fork.star.celix`）迁移

1. 在旧版 Celix 中导出完整备份（**设置 → 备份**）；
2. 安装 Nova（新包名 `fork.star.nova`，可与旧版共存）；
3. 在 Nova 中导入该备份文件。

</details>

## 🤝 参与贡献

欢迎提交 Issue 和 Pull Request。提交前请运行代码检查与测试：

```bash
dart format lib test
dart analyze --fatal-infos lib test
flutter test
```

## 🙏 致谢

- [Kelivo](https://github.com/Chevey339/kelivo)：Nova 的上游项目（AGPL-3.0），提供了优秀的跨平台客户端架构与核心能力。
- [RikkaHub](https://github.com/re-ovo/rikkahub)：其界面设计为 Kelivo/Nova 提供了重要灵感。
- [Minis](https://github.com/OpenMinis/OpenMinis)：iOS 端 Linux 沙盒基于其 [iSH-ARM64](https://github.com/OpenMinis/ish-arm64) 移植构建，工作区设计亦深受启发。
- [iSH](https://github.com/ish-app/ish)：iOS 沙盒所基于的上游 Linux Shell 项目。
- [PRoot](https://github.com/termux/proot) 与 [Termux](https://termux.dev)：Android Linux 沙盒底层基础。
- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)：提供离线语音识别支持。
- [`pubspec.yaml`](pubspec.yaml) 中列出的所有开源依赖包。

沙盒组件的完整第三方声明见 [`ios/sandbox/NOTICE`](ios/sandbox/NOTICE) 和 [`android/app/src/main/jniLibs/NOTICE`](android/app/src/main/jniLibs/NOTICE)。

## 📄 许可证

Nova 基于 [GNU Affero General Public License v3.0](LICENSE) 开源。
