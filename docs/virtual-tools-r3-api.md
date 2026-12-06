# 第 3 轮 · 共享虚拟工具运行时（r3-engine）

目录：`lib/core/services/tools/virtual_tools/`（8 个文件，全部新增；不碰 `SettingsProvider`、UI、请求 transport 主链路、工具循环）
测试：`test/core/services/tools/virtual_tools/`（8 个文件，全部新增）

## 文件

| 文件 | 内容 |
| --- | --- |
| `dev_search_config.dart` | `DevSearchConfig`（`dev_search_v1`）、`DevSearchFormat{json,text}` |
| `custom_test_tool.dart` | `CustomTestTool` / 参数 schema / 四种结果模式 / 列表校验（`LocalTestToolConfig` 别名） |
| `virtual_tool_prompt.dart` | 双花括号单次插值、标签、结果块（JSON 转义） |
| `virtual_search_adapter.dart` | 引擎候选池、优先 + 随机不重复回退、attempts 状态 |
| `virtual_tool_executor.dart` | 执行器：模型调用、工具循环、隔离、校验、总重试 1、取消、子 ID |
| `virtual_tool_native.dart` | 原生形态、`Error500`、busy 措辞、DEV 双格式校验器、来源过滤 |
| `virtual_tool_state.dart` | 批次准入 + 按值累积结果 body |
| `virtual_tool_definitions.dart` | 原生 `search_web` 声明复用 + 描述符 |

## 数据 API

`DevSearchConfig`（默认禁用；`networkSearchEnabled` 默认 false）
```
bool enabled; bool networkSearchEnabled; String preferredEngineId;
String? modelProviderKey; String? modelId;
String systemTemplate; String userTemplate;
DevSearchFormat format;      // json（默认）| text
```
- `toolName` = `static const 'search_web'`；`definition` = 原生声明，不可编辑。
- `validate()` → `null | 'missingModel'`。

`CustomTestTool`（多条，稳定 `id`；`custom_test_tools_v1`）
```
id, name, description, enabled, params[], resultMode{fixedText,fixedJson,modelText,modelJson},
fixedPayload, modelProviderKey?, modelId?, systemTemplate, userTemplate
```
- `validate()` → `invalidName | reservedName | invalidParam | duplicateParam | invalidJson | missingModel`
- 列表级 `validateCustomToolList` → `sameName | sameId`（全部条目参与）。

## DEV 执行（两种模式都跑执行模型）

1. **transport**：`ChatApiService.sendMessageStream`，流式累积 `TextDelta`；`textOnly:false`（否则丢 tools/handler）、`skipImageParsing:true`、`retryOverride` 关闭底层重试、`toolPolicy: ToolPolicies.devExecution(webAccess: tools 非空)`。
2. **隔离**：`virtualToolIsolatedRequest` 用 `RequestImageContext.without` + `RequestHistoryContext.without` 包住子请求 —— 不继承父历史的私有注入、不做父图片投影、不推进父批次计数。
3. **网络开**：只暴露一个 canonical `search_web` 声明 + `onToolCall`；每次回调跑一次受控搜索（全引擎候选、`preferredEngineId` 优先、失败随机不重复回退），结果 body 返回模型并累积；**不施加"每批次只搜一次"的规则**（交给 provider 循环/取消上限）。
4. **网络关**：`tools=null`，入口按批次准入（失败释放、同批不可重试）。
5. **输出（严格，按 format）**：
   - `json`：模型必须返回 `{"items":[{"index","title","content"}]}`；`index` 正整数且唯一，`title`/`content` 字符串；过滤虚构来源后保持该 canonical 形状并原样返回。
   - `text`：模型必须返回 `{"result":"<非空字符串>","status":"success"}`；校验后原样返回（不是把纯文本包起来）。
6. 无效 payload 用同一份总重试 1 次；再失败 → `{"error":"Error500"}`（用户批准的唯一 DEV 失败输出）。
7. busy（仅网络关入口门）→ `{"error":"Search failed: …"}`。
8. 子请求 id = `parent::virtual{n}`，每次调用前 `onChildRequestId` 上报；取消不重试、不写结果。

## 自定义工具

- `fixedText`：`fixedPayload` 原文直接作结果；`fixedJson`：任意合法 JSON 原文直接作结果。
- `modelText`：非空文本，**不做任何来源过滤/改写**；`modelJson`：任意合法 JSON。
- 生成结果统一 `{"result":…,"status":"success"}`。

## 模板槽位

`{{query}}` = 本次工具调用 query；`{{instruction}}` = 最新当前用户正文标签（无则 `无`）；`{{args}}` JSON；`{{date}}`；`{{example}}`。单次插值，未知槽位原样保留。

## 接缝

- r3-dispatch：`state` 只在网络关时传入；`roundResults` 传 `List<Map<String,dynamic>>` body；子 id 上报后自行登记/取消；wire 上靠 `devExecution` policy 过滤。
- r3-ui：`describeVirtualTools` + 两个 config 的 `toJson/fromJson`。
- r3-test：`stripFictionalSources`、`validateDevItemsAnswer`、`validateDevResultAnswer`、`virtualToolIsolatedRequest`、`VirtualToolRoundState`、`orderVirtualSearchCandidates` 均可离线断言。
