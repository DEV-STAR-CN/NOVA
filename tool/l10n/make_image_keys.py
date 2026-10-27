"""Writes tool/l10n/image_keys.json for nova_add_l10n_keys.py (image parameter panel)."""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    ("novaImagePanelTitle", "Image settings", "绘图参数", "繪圖參數"),
    ("novaImagePanelReset", "Reset", "重置", "重置"),
    ("novaImagePanelDefault", "Default", "默认", "預設"),
    ("novaImagePanelCustomFields", "Custom fields", "自定义字段", "自訂欄位"),
    ("novaImagePanelCustomFieldsHint",
     "Sent with the request as extra fields. A field with the same name as a setting above replaces it.",
     "作为额外字段随请求发送；和上面的参数同名时，以这里为准。",
     "作為額外欄位隨請求發送；和上面的參數同名時，以這裡為準。"),
    ("novaImagePanelNoParams",
     "Nova doesn't know this model's parameters yet. Add them as custom fields below.",
     "暂时不了解这个模型支持哪些参数，可以在下方添加自定义字段。",
     "暫時不了解這個模型支援哪些參數，可以在下方新增自訂欄位。"),
    ("novaImagePanelRefsLimit", "Reference images, at most", "参考图最多", "參考圖最多"),
    ("novaImageParamAspectRatio", "Aspect ratio", "比例", "比例"),
    ("novaImageParamResolution", "Resolution", "清晰度", "清晰度"),
    ("novaImageParamQuality", "Quality", "质量", "品質"),
    ("novaImageParamBackground", "Background", "背景", "背景"),
    ("novaImageParamCount", "Images", "张数", "張數"),
    ("novaImageParamCompression", "Compression quality", "压缩质量", "壓縮品質"),
    ("novaImageParamFormat", "Format", "格式", "格式"),
    ("novaImageValueAuto", "Auto", "自动", "自動"),
    ("novaImageValueLow", "Low", "低", "低"),
    ("novaImageValueMedium", "Medium", "中", "中"),
    ("novaImageValueHigh", "High", "高", "高"),
    ("novaImageValueXhigh", "Extra high", "超高", "超高"),
    ("novaImageValueMax", "Max", "最高", "最高"),
    ("novaImageValueTransparent", "Transparent", "透明", "透明"),
    ("novaImageValueOpaque", "Opaque", "不透明", "不透明"),
    ("novaImageValueOn", "On", "开", "開"),
    ("novaImageValueOff", "Off", "关", "關"),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("image_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
