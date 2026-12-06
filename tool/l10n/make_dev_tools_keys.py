"""Writes tool/l10n/dev_tools_keys.json for the round-3 DEV tools strings.

The keys live in Settings → Debug (DEV search and custom test tools) plus the
short "simulated" labels of the chat selection surfaces. English text and the
descriptions are authored in lib/l10n/app_en.arb; this table is the single
source for the three Chinese variants.
"""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    (
        "devToolsDevSearchTitle",
        "DEV Search (Simulated)",
        "DEV 搜索（模拟）",
        "DEV 搜尋（模擬）",
    ),
    ("devToolsDevSearchEnable", "Enable DEV search", "启用 DEV 搜索", "啟用 DEV 搜尋"),
    (
        "devToolsDevSearchRisk",
        "Developer diagnostics only. Reuses the native search_web declaration; "
        "the answer is simulated or comes from one controlled search, so it is "
        "not a user-facing search mode.",
        "仅用于开发者调试。复用原生 search_web 声明；回答为模拟结果或来自一次受控搜索，"
        "不是面向用户的搜索模式。",
        "僅用於開發者除錯。複用原生 search_web 宣告；回答為模擬結果或來自一次受控搜尋，"
        "不是面向使用者的搜尋模式。",
    ),
    ("devToolsModelTitle", "Answer model", "生成模型", "生成模型"),
    ("devToolsModelUnselected", "Not selected", "未选择", "未選擇"),
    ("devToolsNetworkSearch", "Network search", "联网搜索", "聯網搜尋"),
    (
        "devToolsNetworkSearchHint",
        "Off calls the model without tools and it prepares the answer; on runs "
        "one controlled search through the engines below.",
        "关闭时模型不带工具被调用并自行作答；开启时通过下列引擎执行一次受控搜索。",
        "關閉時模型不帶工具被呼叫並自行作答；開啟時透過下列引擎執行一次受控搜尋。",
    ),
    ("devToolsEngineTitle", "Preferred engine", "首选引擎", "首選引擎"),
    (
        "devToolsEngineRandom",
        "Random fallback order",
        "随机回退顺序",
        "隨機回退順序",
    ),
    ("devToolsSystemTemplate", "System template", "系统模板", "系統範本"),
    ("devToolsUserTemplate", "User template", "用户模板", "使用者範本"),
    (
        "devToolsTemplateVariablesHint",
        "Placeholders are filled once: args, query, date, instruction, example.",
        "占位符只插值一次：args、query、date、instruction、example。",
        "佔位符只插值一次：args、query、date、instruction、example。",
    ),
    (
        "devToolsRestoreDefaultTemplate",
        "Restore default templates",
        "恢复默认模板",
        "還原預設範本",
    ),
    (
        "devToolsCustomToolsTitle",
        "Custom Test Tools",
        "自定义测试工具",
        "自訂測試工具",
    ),
    (
        "devToolsCustomToolsHint",
        "Each tool declares an argument schema and a prepared result. Enable one "
        "to offer it to the model.",
        "每个工具声明参数结构与预置结果，启用后会提供给模型。",
        "每個工具宣告參數結構與預置結果，啟用後會提供給模型。",
    ),
    (
        "devToolsNoCustomTools",
        "No custom test tools yet.",
        "还没有自定义测试工具。",
        "還沒有自訂測試工具。",
    ),
    ("devToolsAddCustomTool", "Add tool", "添加工具", "新增工具"),
    ("devToolsSimulated", "SIM", "模拟", "模擬"),
    ("devToolsSearchEntryTitle", "DEV search", "DEV 搜索", "DEV 搜尋"),
    (
        "devToolsSearchEntrySubtitle",
        "Simulated source using the search_web declaration",
        "使用 search_web 声明的模拟来源",
        "使用 search_web 宣告的模擬來源",
    ),
    ("devToolsGroupTitle", "Virtual tools", "虚拟工具", "虛擬工具"),
    ("devToolsManage", "Manage virtual tools", "管理虚拟工具", "管理虛擬工具"),
    (
        "devToolsCustomToolNewTitle",
        "New test tool",
        "新建测试工具",
        "新增測試工具",
    ),
    (
        "devToolsCustomToolEditTitle",
        "Edit test tool",
        "编辑测试工具",
        "編輯測試工具",
    ),
    ("devToolsCustomToolName", "Function name", "函数名", "函式名稱"),
    (
        "devToolsCustomToolNameHint",
        "Letters, digits, underscore or hyphen; starts with a letter or "
        "underscore.",
        "字母、数字、下划线或连字符；以字母或下划线开头。",
        "字母、數字、底線或連字號；以字母或底線開頭。",
    ),
    ("devToolsCustomToolDescription", "Description", "描述", "描述"),
    ("devToolsCustomToolEnabled", "Enabled", "启用", "啟用"),
    (
        "devToolsCustomToolEnabledHint",
        "Offered to the model while enabled and valid.",
        "启用且校验通过时提供给模型。",
        "啟用且校驗通過時提供給模型。",
    ),
    ("devToolsCustomToolParamsTitle", "Arguments", "参数", "參數"),
    (
        "devToolsCustomToolParamsEmpty",
        "No arguments: the model calls this tool without parameters.",
        "没有参数：模型调用时不传参数。",
        "沒有參數：模型呼叫時不傳參數。",
    ),
    ("devToolsCustomToolAddParam", "Add argument", "添加参数", "新增參數"),
    ("devToolsCustomToolResultTitle", "Result", "结果", "結果"),
    ("devToolsCustomToolFixedText", "Fixed text", "固定文本", "固定文字"),
    ("devToolsCustomToolFixedJson", "Fixed JSON", "固定 JSON", "固定 JSON"),
    ("devToolsResultFixedText", "Fixed text", "固定文本", "固定文字"),
    ("devToolsResultFixedJson", "Fixed JSON", "固定 JSON", "固定 JSON"),
    ("devToolsResultModelText", "Model text", "模型文本", "模型文字"),
    ("devToolsResultModelJson", "Model JSON", "模型 JSON", "模型 JSON"),
    ("devToolsParamName", "Name", "名称", "名稱"),
    ("devToolsParamDescription", "Description", "描述", "描述"),
    ("devToolsParamRequired", "Required", "必填", "必填"),
    ("devToolsParamRemove", "Remove argument", "删除参数", "刪除參數"),
    ("devToolsCustomToolSave", "Save", "保存", "儲存"),
    ("devToolsCustomToolDelete", "Delete tool", "删除工具", "刪除工具"),
    (
        "devToolsErrorInvalidName",
        "A function name may contain only letters, digits, underscores and "
        "hyphens, and must start with a letter or underscore.",
        "函数名只能包含字母、数字、下划线和连字符，且以字母或下划线开头。",
        "函式名稱只能包含字母、數字、底線和連字號，且以字母或底線開頭。",
    ),
    (
        "devToolsErrorReservedName",
        "This name is taken by a built-in tool.",
        "该名称已被内置工具占用。",
        "該名稱已被內建工具佔用。",
    ),
    (
        "devToolsErrorInvalidParam",
        "An argument name may contain only letters, digits, underscores and "
        "hyphens, and must start with a letter or underscore.",
        "参数名只能包含字母、数字、下划线和连字符，且以字母或下划线开头。",
        "參數名稱只能包含字母、數字、底線和連字號，且以字母或底線開頭。",
    ),
    (
        "devToolsErrorDuplicateParam",
        "Two arguments share a name.",
        "有两个参数同名。",
        "有兩個參數同名。",
    ),
    (
        "devToolsErrorInvalidJson",
        "The fixed result is not valid JSON.",
        "固定结果不是合法 JSON。",
        "固定結果不是合法 JSON。",
    ),
    (
        "devToolsErrorMissingModel",
        "Select the model that writes the result.",
        "请选择生成结果的模型。",
        "請選擇生成結果的模型。",
    ),
    (
        "devToolsErrorSameName",
        "Two tools share a function name; every tool, enabled or not, needs its "
        "own.",
        "两个工具使用了相同的函数名；无论是否启用，名称都必须唯一。",
        "兩個工具使用了相同的函式名稱；無論是否啟用，名稱都必須唯一。",
    ),
    (
        "devToolsErrorSameId",
        "Two tools share the same stable id.",
        "两个工具使用了相同的稳定 ID。",
        "兩個工具使用了相同的穩定 ID。",
    ),
    ("devToolsPreview", "Preview result", "预览结果", "預覽結果"),
    (
        "devToolsPreviewNote",
        "Plain read-only preview of the simulated output. Links and citations "
        "are shown as text and are never clickable.",
        "模拟输出的只读纯文本预览；链接与引用仅作为文字显示，不可点击。",
        "模擬輸出的唯讀純文字預覽；連結與引用僅作為文字顯示，不可點擊。",
    ),
    ("devToolsFormatTitle", "Output format", "输出格式", "輸出格式"),
    ("devToolsFormatJson", "JSON object", "JSON 对象", "JSON 物件"),
    (
        "devToolsFormatText",
        "Natural language",
        "自然语言",
        "自然語言",
    ),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("dev_tools_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
