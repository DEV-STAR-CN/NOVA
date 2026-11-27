"""Writes tool/l10n/probe_keys.json for nova_add_l10n_keys.py (debug page probe card)."""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    ("debugProbeTitle",
     "Tool Availability Probe",
     "工具可用性探测 (Tool Availability Probe)",
     "工具可用性探測 (Tool Availability Probe)"),
    ("debugProbeEnable",
     "Enable",
     "启用",
     "啟用"),
    ("debugProbeRisk",
     "For developer diagnostics of tool calling and message assembly only. "
     "Disables incremental text streaming, increases token usage, and may trigger "
     "upstream rate/risk limits. Not recommended for general use.",
     "仅用于开发者调试工具调用与消息拼接链路。开启后将改为非流式工具回环输出，"
     "并可能产生额外 Token 消耗或触发上游接口风控，非开发者请勿开启。",
     "僅用於開發者除錯工具呼叫與訊息拼接鏈路。開啟後將改為非串流工具回環輸出，"
     "並可能產生額外 Token 消耗或觸發上游介面風控，非開發者請勿開啟。"),
    ("debugProbeReadToolName",
     "Read tool name",
     "读取工具名",
     "讀取工具名稱"),
    ("debugProbeWriteToolName",
     "Write tool name",
     "写入工具名",
     "寫入工具名稱"),
    ("debugProbeActivationContent",
     "Activation prompt",
     "激活提示词",
     "啟用提示詞"),
    ("debugProbeRestoreDefault",
     "Restore default template",
     "恢复默认模板",
     "還原預設範本"),
    ("debugProbePackFormat",
     "Packed history format",
     "历史打包格式",
     "歷史打包格式"),
    ("debugProbePackFormatXml", "XML", "XML", "XML"),
    ("debugProbePackFormatJson", "JSON", "JSON", "JSON"),
    ("debugProbePackInstructionInjection",
     "Pack instruction injections",
     "打包指令注入",
     "打包指令注入"),
    ("debugProbePackInstructionInjectionHint",
     "Off keeps them in the top-level system message; on packs them into the read tool's result.",
     "关闭时指令注入留在顶层 system 消息，开启时打包进读取工具的结果。",
     "關閉時指令注入留在頂層 system 訊息，開啟時打包進讀取工具的結果。"),
    ("debugProbePackSystemWorldBook",
     "Pack system world book",
     "打包系统世界书",
     "打包系統世界書"),
    ("debugProbePackSystemWorldBookHint",
     "Off keeps world book entries in the top-level system message; on packs them into the read tool's result.",
     "关闭时世界书条目留在顶层 system 消息，开启时打包进读取工具的结果。",
     "關閉時世界書條目留在頂層 system 訊息，開啟時打包進讀取工具的結果。"),
    ("debugProbeErrorSameName",
     "The read and write tools need different names.",
     "读取工具与写入工具需要使用不同的名称。",
     "讀取工具與寫入工具需要使用不同的名稱。"),
    ("debugProbeErrorInvalidName",
     "A tool name may only contain letters, digits, underscores and hyphens, and must start with a letter or underscore.",
     "工具名只能包含字母、数字、下划线和连字符，且以字母或下划线开头。",
     "工具名稱只能包含字母、數字、底線和連字號，且以字母或底線開頭。"),
    ("debugProbeErrorReservedName",
     "This name is taken by a built-in tool; pick another one.",
     "该名称已被内置工具占用，请换一个。",
     "該名稱已被內建工具佔用，請換一個。"),
    ("debugProbeErrorInvalidRetries",
     "The retry budget is out of range.",
     "重试次数超出允许范围。",
     "重試次數超出允許範圍。"),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("probe_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
