"""Writes tool/l10n/endpoint_keys.json for nova_add_l10n_keys.py (extra base URLs)."""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    ("novaEndpointBackupName", "Backup", "备用", "備用"),
    ("novaEndpointMainName", "Main", "主地址", "主地址"),
    ("novaEndpointAddTooltip", "Add a backup address", "添加备用地址", "新增備用地址"),
    ("novaEndpointLimitReached", "Up to 10 backup addresses", "最多 10 个备用地址", "最多 10 個備用地址"),
    ("novaEndpointAddTitle", "Add address", "添加地址", "新增地址"),
    ("novaEndpointEditTitle", "Edit address", "编辑地址", "編輯地址"),
    ("novaEndpointNameLabel", "Name", "名称", "名稱"),
    ("novaEndpointNameHint", "Leave empty for \"Backup\"", "不填则为\"备用\"", "不填則為「備用」"),
    ("novaEndpointUrlLabel", "Base URL", "Base URL", "Base URL"),
    ("novaEndpointUrlInvalid", "Enter an address starting with http:// or https://", "请输入以 http:// 或 https:// 开头的地址", "請輸入以 http:// 或 https:// 開頭的地址"),
    ("novaEndpointImageLabel", "Image endpoint", "生图端点", "生圖端點"),
    ("novaEndpointImageSubtitle", "Only used for image generation; not part of the latency choice", "只用于生图，不参与延迟选择", "只用於生圖，不參與延遲選擇"),
    ("novaEndpointImagePathLabel", "Image path", "生图路径", "生圖路徑"),
    ("novaEndpointOpenRouterNote", "OpenRouter already has its image endpoint built in.", "OpenRouter 已自带生图端点，无需设置。", "OpenRouter 已內建生圖端點，無需設定。"),
    ("novaEndpointSave", "Save", "保存", "儲存"),
    ("novaEndpointDelete", "Delete", "删除", "刪除"),
    ("novaEndpointCancel", "Cancel", "取消", "取消"),
    ("novaEndpointLatencyTimeout", "Timeout", "超时", "逾時"),
    ("novaEndpointLatencyTest", "Test", "测速", "測速"),
    ("novaEndpointLatencyTooltip", "Tap to test again. Requests use the fastest address automatically.", "点击重新测速。请求时会自动选择最快的地址。", "點擊重新測速。請求時會自動選擇最快的地址。"),
    ("novaEndpointImageBadge", "Image", "生图", "生圖"),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("endpoint_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
