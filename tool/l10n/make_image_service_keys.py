"""Writes tool/l10n/image_service_keys.json for nova_add_l10n_keys.py (Settings → Image services)."""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    ("novaImageServicesTitle", "Image services", "生图服务", "生圖服務"),
    ("novaImageServicesAddTooltip", "Add image service", "添加生图服务", "新增生圖服務"),
    ("novaImageServicesEmptyTitle", "No image services yet", "还没有生图服务", "還沒有生圖服務"),
    ("novaImageServicesEmptySubtitle",
     "Add one, then turn on the Image generation local tool in an assistant so the agent can draw with it.",
     "添加后，在助手设置的本地工具里打开「生图」，智能体就能用它画图。",
     "新增後，在助理設定的本機工具裡開啟「生圖」，智慧體就能用它畫圖。"),
    ("novaImageServicesAddTitle", "Add image service", "添加生图服务", "新增生圖服務"),
    ("novaImageServicesEditTitle", "Edit image service", "编辑生图服务", "編輯生圖服務"),
    ("novaImageServicesFieldName", "Name", "名称", "名稱"),
    ("novaImageServicesFieldNameHint",
     "The name the agent uses, e.g. OR group",
     "告诉智能体的名字，例如 OR分组",
     "告訴智慧體的名字，例如 OR分組"),
    ("novaImageServicesFieldProvider", "Provider name", "提供商名称", "供應商名稱"),
    ("novaImageServicesFieldProviderHint", "e.g. OpenRouter01", "例如 OpenRouter01", "例如 OpenRouter01"),
    ("novaImageServicesFieldUrl", "Address", "地址", "位址"),
    ("novaImageServicesFieldUrlHelp",
     "OpenRouter: https://openrouter.ai/api/v1/images. Relays: the …/v1/images/generations address, or just …/v1.",
     "OpenRouter 填 https://openrouter.ai/api/v1/images；中转站填 …/v1/images/generations，或只填到 …/v1。",
     "OpenRouter 填 https://openrouter.ai/api/v1/images；中轉站填 …/v1/images/generations，或只填到 …/v1。"),
    ("novaImageServicesFieldModel", "Model", "模型", "模型"),
    ("novaImageServicesFieldModelHint", "e.g. openai/gpt-image-2", "例如 openai/gpt-image-2", "例如 openai/gpt-image-2"),
    ("novaImageServicesFieldApiKey", "API Key", "API Key", "API Key"),
    ("novaImageServicesFieldApiKeyHelp",
     "Saved on this device and included in backups, like the other services.",
     "保存在本机，和其他服务一样会随备份导出。",
     "儲存在本機，和其他服務一樣會隨備份匯出。"),
    ("novaImageServicesErrorRequired", "Required", "必填", "必填"),
    ("novaImageServicesErrorUrl", "Enter an http or https address", "请输入 http 或 https 开头的地址", "請輸入 http 或 https 開頭的位址"),
    ("novaImageServicesErrorDuplicate",
     "Another image service already uses this name",
     "已有同名的生图服务",
     "已有同名的生圖服務"),
    ("novaImageServicesSaveAction", "Save", "保存", "儲存"),
    ("novaImageServicesCancelAction", "Cancel", "取消", "取消"),
    ("novaImageServicesEditTooltip", "Edit", "编辑", "編輯"),
    ("novaImageServicesDeleteTooltip", "Delete", "删除", "刪除"),
    ("novaImageServicesDeleteConfirm", "Delete this image service?", "删除这个生图服务？", "刪除這個生圖服務？"),
    ("novaImageServicesEnabledTooltip", "Offer to the agent", "提供给智能体", "提供給智慧體"),
    ("novaImageServicesAgentSection", "Agent", "智能体", "智慧體"),
    ("novaImageServicesConfirmTitle", "Ask before generating", "生成前确认", "生成前確認"),
    ("novaImageServicesConfirmSubtitle",
     "Before the agent generates an image, show the model, prompt and parameters and wait for your OK. Looking up a model's parameters is never asked.",
     "智能体生图前，先显示模型、提示词和参数，等你确认后才发送。查询模型参数不需要确认。",
     "智慧體生圖前，先顯示模型、提示詞和參數，等你確認後才送出。查詢模型參數不需要確認。"),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("image_service_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
