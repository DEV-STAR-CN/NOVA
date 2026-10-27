"""Writes tool/l10n/image_tool_keys.json for nova_add_l10n_keys.py (image_generate local tool)."""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    ("novaImageToolTitle", "Image generation", "生图", "生圖"),
    ("novaImageToolSubtitle",
     "Let the agent draw with the models in Settings → Image services. Tap the gear to manage them.",
     "让智能体用「设置 → 生图服务」里的模型画图，点齿轮管理这些模型。",
     "讓智慧體用「設定 → 生圖服務」裡的模型畫圖，點齒輪管理這些模型。"),
    ("novaImageToolGenerating", "Generating image", "生成图片", "生成圖片"),
    ("novaImageToolLookup", "Looking up image model", "查询生图模型", "查詢生圖模型"),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("image_tool_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
