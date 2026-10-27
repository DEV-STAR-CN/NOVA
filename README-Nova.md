# Nova

Nova 是基于 [Kelivo](https://github.com/Chevey339/kelivo) 的 Flutter LLM 聊天客户端，当前基于上游 **v1.3.1**。

## 与 Kelivo 的关系

- 许可证：沿用 [AGPL-3.0](LICENSE)。发布安装包就必须公开对应源码，并保留原作者署名。
- 定期合并上游更新，所以 Nova 的改动尽量做成"小补丁"，不大面积改上游代码。
- 上游文档：[README.md](README.md) / [README_ZH_CN.md](README_ZH_CN.md)

## 包名和内部标识说明（重要）

用户能看到的名字都是 **Nova**，但代码内部有一部分标识**故意保留**上游的 Kelivo 写法：

| 位置 | 值 | 说明 |
|---|---|---|
| Android `applicationId`（安装包身份） | `fork.star.nova` | 已改。可以和 Kelivo、旧 Celix 同时装在一台手机上 |
| Android `namespace` / Kotlin 包路径 | `com.psyche.kelivo` | **保留**。原生代码里有 `Java_com_psyche_kelivo_*` 这类 JNI 绑定名，改包路径必须同步改它们，风险高、以后合并上游也更难 |
| OAuth 回调 scheme（Android / iOS） | `fork.star.nova` | 已改，避免和同机的 Kelivo 抢回调 |
| Dart 包名（`import 'package:Kelivo/...'`） | `Kelivo` | **保留**。改它要动上千个文件 |
| 数据库文件名 | `kelivo.db` | **保留**。备份格式依赖它，改了会破坏和 Kelivo 的备份互通 |
| Windows 可执行文件名 | `nova.exe` | 已改（`windows/CMakeLists.txt` 的 `BINARY_NAME`）。上游 CI 安装脚本里写的是 `kelivo.exe`，以后用上游 CI 发版前要同步改 |
| iOS / macOS bundle id、App Group | `psyche.kelivo` 等 | **暂时保留**。改了要重新配置 Apple 签名，等真的要发 iOS / macOS 版时再改 |

换句话说：在 Android 系统里看到的包名是 `fork.star.nova`，但在源码里看到 `com.psyche.kelivo` 是正常的，不是漏改。

## Nova 新增功能

- **多 Key 增强**：Key 别名、价格倍率、单独的请求格式；按 Key 记录能用哪些模型；Key 被拒时自动换下一个。
  - 自动选择时**始终按优先级**（数字越小越优先），"轮询 / 随机"只在同一优先级的 Key 之间生效；高优先级的 Key 被拒时降到下一级。
- **首字超时重试**（设置 → 自动重试，默认关闭）：流式回复超过"首字超时"仍没有首字就中断重发，每个 Key 最多 3 次，之后换下一个 Key；最后一次不中断，一直等到"最长等待"（从第一次发送算起），仍没有首字则提示 `TIMEOUT 请求超时`。生图模型和非流式请求不适用。功能关闭时，回复 30 秒还没开始会弹窗推荐打开（"否"在本次启动内不再问）。
- **聊天中切换 Key**：输入框模型按钮旁的钥匙按钮。选中的 Key 在回复前出任何错，都会自动改用其他 Key。
- **多请求地址**：Base URL 输入框右侧显示延迟、"+"添加备用地址（最多 10 个，可标记为生图端点）。
  - 请求时测所有聊天地址（不带 Key，只看服务器有没有回应），用最先回应的；结果 30 分钟有效；网络不通时自动换下一个地址。
  - 生图请求用第一个生图端点；OpenRouter 自带 `https://openrouter.ai/api/v1/images`。
  - OpenRouter 拉取模型时额外拉取生图模型列表（缓存在本机），用来识别 models.dev 里没有的生图模型。
- **绘图参数面板**：点输入框上方的"绘图模式"打开，可选比例、清晰度、质量、背景、张数等，并可添加自定义字段（和模型设置里的"自定义 body"是同一份，同名时自定义字段优先）。按"供应商 + 模型"保存，跟着备份走；没选的参数不发送。
  - 参数来源：OpenRouter 用它的生图模型列表；其他供应商内置 gpt-image-2.5 / gpt-image-2 / nano-banana-2.1 / MAI-image-2.6，其余模型只有自定义字段。
  - 中转站（`/images/generations`）：比例和清晰度先换算成 `size=宽x高` 发送；返回 400/422 时改发原样字段（`aspect_ratio` / `resolution`）并记住。
  - OpenRouter：字段原样发送，参考图放进 `input_references`（原来带参考图会请求不存在的 `/images/edits`）。
  - Gemini 原生出图模型：写进 `generationConfig.imageConfig`，也会显示"绘图模式"（没有关闭按钮）。
  - 参考图超过模型上限时，发送前直接报错。
- **生图服务**（设置 → 生图服务，在"语音服务"下面；电脑版在左侧菜单）：添加智能体可以用来画图的模型，每条填名称（告诉智能体的名字）、提供商名称、地址、模型、API Key；每条可单独开关。另有"生成前确认"开关，默认打开。
  - 地址填 OpenRouter 的 `https://openrouter.ai/api/v1/images`，或中转站的 `…/v1/images/generations`（只填到 `…/v1` 也可以）。
  - 存在普通设置 `image_gen_services_v1` / `image_gen_confirm_v1` 里，和语音、搜索服务一样**连同 API Key 一起进备份**；导入备份时按 id 合并，本机已有的条目不会被覆盖。
- **生图工具 `image_generate`**（助手设置 → 本地工具 → 生图，在"手机控制"下面；齿轮按钮进"生图服务"）：
  - 两步：先 `search_model` 查模型能用哪些参数、最多几张参考图；再 `generate_model` + `prompt`（可带 `params`、`reference_images`）生成。模型可以写名称，也可以写"提供商/模型"。
  - 工具描述末尾由系统自动追加 `Available list: "名称:提供商/模型", ...`（只列开着的服务）。在"设置 → 工具描述"改过描述也会追加；一个可用服务都没有时，不把这个工具发给模型。
  - "生成前确认"打开时（默认），每次生成都先弹出确认；查参数不确认。
  - 参数按模型的参数表校验，填错直接返回错误、不发请求；参考图只接受 http(s) 链接，不读本机文件。
  - 生成的图片显示在对话的工具卡片里（可点开大图）；返回的是链接时会下载到本机保存（最大 40 MB），下载失败才保留链接。
  - 中转站拒绝 `size` 后改用原样字段，这个选择只在本次运行内记住。
  - 存入专业生图页历史：等生图页做好后接上（代码里已预留 `ImageGenerateTool.onGenerated`）。
- **搜索引用规则进工具描述**：上游开启网络搜索时会往系统提示词里追加一段 `<citations>` 引用规则，"设置 → 工具描述"改不到。现在这段规则是 `search_web` 默认描述的一部分，可以直接修改；已经改过 `search_web` 描述的用户，升级后会自动在末尾补上一次（之后删掉也不会再补，标记只存本机）。
- **引导**（设置 → 引导）：
  - 首次启动全屏欢迎页，可在引导页右上角"新手引导"重放；
  - 手动添加供应商后询问"是否在使用中转站"，选"是"进入多 Key 和自动重试的分步引导；
  - 聊天报错含"并发 / 频繁 / 429 / limit / 上游"时，询问是否快捷重试、开启自动重试、授权过载时自动换 Key；
  - 各功能的说明文档在 `assets/guides/{zh,en}/`。
- "不再提醒"的选择和"过载时自动换 Key"的授权**只保存在本机**（SharedPreferences），不进备份。

## 构建

需要 Flutter 3.44.9 或更新的版本，然后：

```bash
flutter pub get
flutter gen-l10n
flutter build apk --release --split-per-abi
flutter build windows --release
```

## 合并上游后要做的事

上游的翻译文件会把文案改回 "Kelivo"，合并后重新跑一遍：

```bash
python tool/nova_brand_l10n.py Kelivo Nova
flutter gen-l10n
```

脚本只替换翻译的"值"。QQ 群名、上游搜索服务名这类指向上游的条目会保持原样。

## 从旧版本迁移

如果你用过包名 `fork.star.celix` 的旧版 Celix：
1. 在旧版里导出备份（设置 → 备份）；
2. 安装 Nova，它是新包名，可以和旧版共存；
3. 在 Nova 里导入备份。

## 贡献

开发规范见 [CLAUDE.md](CLAUDE.md)。
