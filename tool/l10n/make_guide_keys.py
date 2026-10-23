"""Writes tool/l10n/guide_keys.json for nova_add_l10n_keys.py (Nova guides)."""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    ("novaPromptYes", "Yes", "是", "是"),
    ("novaPromptNo", "No", "否", "否"),
    ("novaPromptNeverShow", "Don't show again", "不再弹出", "不再彈出"),
    ("novaPromptNeverRemind", "Don't remind me", "不再提醒", "不再提醒"),
    ("novaPromptAuthorize", "Allow", "授权", "授權"),
    ("novaWelcomeQuestion", "Is this your first time using\nNova / Kelivo / RikkaHub / Chatbox?", "您是否第一次使用\nNova / Kelivo / RikkaHub / Chatbox？", "您是否第一次使用\nNova / Kelivo / RikkaHub / Chatbox？"),
    ("novaWelcomeNewbie", "I'm new here", "我是新手", "我是新手"),
    ("novaWelcomeNewbieSub", "Start the NOVA guide", "进入 NOVA 引导", "進入 NOVA 引導"),
    ("novaWelcomeVeteran", "I know my way around", "我是老手", "我是老手"),
    ("novaWelcomeVeteranSub", "You're SuperNova", "You're SuperNova", "You're SuperNova"),
    ("novaWelcomeDoneTitle", "You're all set", "一切就绪", "一切就緒"),
    ("novaWelcomeDoneBody", "The full beginner tutorial is on its way. Meanwhile, Settings → Guides explains each feature, and you can replay this welcome from there any time.", "完整的新手教程还在路上。在此之前，可以在 设置 → 引导 里查看各项功能的说明，也可以随时从那里重放这段引导。", "完整的新手教學還在路上。在此之前，可以在 設定 → 引導 裡查看各項功能的說明，也可以隨時從那裡重播這段引導。"),
    ("novaWelcomeDoneStep1", "Add a provider and your API key", "添加供应商并填入 API Key", "新增供應商並填入 API Key"),
    ("novaWelcomeDoneStep2", "Pick a model at the bottom of the chat", "在聊天输入框下方选择模型", "在聊天輸入框下方選擇模型"),
    ("novaWelcomeDoneStep3", "Say hello", "开始第一次对话", "開始第一次對話"),
    ("novaWelcomeDoneButton", "Start using Nova", "开始使用 Nova", "開始使用 Nova"),
    ("novaGuidePageTitle", "Guides", "引导", "引導"),
    ("novaGuideReplayButton", "Welcome guide", "新手引导", "新手引導"),
    ("novaGuideSectionTopics", "Topics", "功能说明", "功能說明"),
    ("novaGuideSectionPrompts", "Prompts & permissions", "提示与授权", "提示與授權"),
    ("novaGuideResetPrompts", "Reset \"don't show\" choices", "重置所有\"不再提醒\"", "重設所有「不再提醒」"),
    ("novaGuideResetPromptsSubtitle", "Hidden prompts will appear again", "被关掉的提示会重新出现", "被關掉的提示會重新出現"),
    ("novaGuideResetPromptsDone", "Prompts will show again", "提示已恢复", "提示已恢復"),
    ("novaGuideMultiKeyTitle", "Multi-key mode", "多 Key 模式", "多 Key 模式"),
    ("novaGuideMultiKeySubtitle", "Several keys per provider, rotated and swapped automatically", "一个供应商配多个 Key，自动轮换和回退", "一個供應商配多個 Key，自動輪換和回退"),
    ("novaGuideAutoRetryTitle", "Auto-retry", "自动重试", "自動重試"),
    ("novaGuideAutoRetrySubtitle", "Try again by itself when a request fails", "请求失败时自动再试几次", "請求失敗時自動再試幾次"),
    ("novaGuideKeySwitchTitle", "Switch keys in chat", "在聊天中切换 Key", "在聊天中切換 Key"),
    ("novaGuideKeySwitchSubtitle", "Pick which key answers, from the input bar", "在输入框旁指定用哪个 Key", "在輸入框旁指定用哪個 Key"),
    ("novaGuideOverloadTitle", "Overload & automatic key switch", "线路过载与自动换 Key", "線路過載與自動換 Key"),
    ("novaGuideOverloadSubtitle", "What happens when a relay is busy or rate limited", "中转站繁忙或限流时会发生什么", "中轉站繁忙或限流時會發生什麼"),
    ("novaGuideNext", "Next", "下一步", "下一步"),
    ("novaGuideBack", "Back", "上一步", "上一步"),
    ("novaGuideDone", "Done", "完成", "完成"),
    ("novaGuideEnableMultiKey", "Turn on multi-key mode", "开启多 Key 模式", "開啟多 Key 模式"),
    ("novaGuideMultiKeyStep1Title", "What it does", "这是什么", "這是什麼"),
    ("novaGuideMultiKeyStep1Body", "Relays often give you several keys (different groups, different prices). Multi-key mode stores them all under one provider and picks one for each request.", "中转站通常会给你多个 Key（不同分组、不同倍率）。多 Key 模式把它们都存在同一个供应商下，每次请求自动挑一个来用。", "中轉站通常會給你多個 Key（不同分組、不同倍率）。多 Key 模式把它們都存在同一個供應商下，每次請求自動挑一個來用。"),
    ("novaGuideMultiKeyStep2Title", "Add and label keys", "添加并标注 Key", "新增並標註 Key"),
    ("novaGuideMultiKeyStep2Body", "Open \"Manage Keys\" in the provider settings to add keys and give them a name, price multiplier and request format. When you tap \"Fetch\" to load models, Nova remembers which key can use which model.", "在供应商设置里打开「多Key管理」，可以添加 Key，并设置别名、倍率和请求格式。点「获取」拉取模型时，Nova 会记住每个 Key 能用哪些模型。", "在供應商設定裡打開「多Key管理」，可以新增 Key，並設定別名、倍率和請求格式。點「取得」拉取模型時，Nova 會記住每個 Key 能用哪些模型。"),
    ("novaGuideMultiKeyStep3Title", "Switch any time", "随时切换", "隨時切換"),
    ("novaGuideMultiKeyStep3Body", "The key button next to the model button in the chat lets you choose a key. If it fails before answering, Nova moves on to the other keys.", "聊天输入框里模型按钮旁的钥匙按钮可以指定用哪个 Key。它在回复前出错时，Nova 会自动改用其他 Key。", "聊天輸入框裡模型按鈕旁的鑰匙按鈕可以指定用哪個 Key。它在回覆前出錯時，Nova 會自動改用其他 Key。"),
    ("novaGuideAutoRetryStep1Title", "What it does", "这是什么", "這是什麼"),
    ("novaGuideAutoRetryStep1Body", "Relays sometimes hit rate limits, too many concurrent requests or a busy upstream. With auto-retry on, a request that fails before any output waits a moment and tries again.", "中转站偶尔会遇到限流、并发过高或上游繁忙。开启自动重试后，请求在还没有输出内容时失败，会等一会儿再自动重试。", "中轉站偶爾會遇到限流、並發過高或上游繁忙。開啟自動重試後，請求在還沒有輸出內容時失敗，會等一會兒再自動重試。"),
    ("novaGuideAutoRetryStep2Title", "Fine-tune it", "可以调整什么", "可以調整什麼"),
    ("novaGuideAutoRetryStep2Body", "Settings → Preferences → Auto Retry sets the number of tries, the waiting time and the trigger words. Errors like low balance or an invalid key are never retried.", "在 设置 → 偏好设置 → 自动重试 里可以修改重试次数、等待时间和触发关键字。余额不足、Key 无效这类错误不会重试。", "在 設定 → 偏好設定 → 自動重試 裡可以修改重試次數、等待時間和觸發關鍵字。餘額不足、Key 無效這類錯誤不會重試。"),
    ("novaRelayPromptTitle", "Are you using a relay?", "您是否在使用中转站？", "您是否在使用中轉站？"),
    ("novaRelayPromptBody", "A few settings can make relays easier to use.", "一些设置可能会帮助您更便捷地使用。", "一些設定可能會幫助您更便捷地使用。"),
    ("novaOverloadPromptTitle", "The line may be overloaded", "线路可能过载", "線路可能過載"),
    ("novaOverloadPromptBody", "Your provider may be overloaded or rate limiting right now. Retry now?", "您所使用的供应商当前可能出现了线路过载/限流等问题，是否快捷重试？", "您所使用的供應商目前可能出現了線路過載/限流等問題，是否快捷重試？"),
    ("novaAutoRetryPromptBody", "You can try turning on auto-retry.", "您可以尝试打开自动重试。", "您可以嘗試打開自動重試。"),
    ("novaKeySwitchPromptTitle", "Switch keys automatically", "自动切换 Key", "自動切換 Key"),
    ("novaKeySwitchPromptBody", "When this happens, may Nova switch to another key automatically?", "当遇到此类情况时，您是否允许 Nova 自动切换到其他 Key？", "當遇到此類情況時，您是否允許 Nova 自動切換到其他 Key？"),
    ("novaKeySwitchToast", "No problem — you can revoke or grant this in Settings any time", "没关系，您随时可以进入设置撤销或重新授权", "沒關係，您隨時可以進入設定撤銷或重新授權"),
    ("novaOverloadKeySwitchLabel", "Switch keys on overload", "过载时自动切换 Key", "過載時自動切換 Key"),
    ("novaOverloadKeySwitchSubtitle", "Also use another key when the error mentions concurrency, upstream or limits (multi-key mode only)", "报错提到\"并发\"\"上游\"\"limit\"等时，也改用其他 Key（仅多 Key 模式）", "報錯提到「並發」「上游」「limit」等時，也改用其他 Key（僅多 Key 模式）"),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("guide_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
