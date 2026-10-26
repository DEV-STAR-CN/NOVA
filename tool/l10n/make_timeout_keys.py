"""Writes tool/l10n/timeout_keys.json for nova_add_l10n_keys.py (first-token timeout)."""
import json
from pathlib import Path

# key, en, zh_Hans, zh_Hant
ROWS = [
    ("novaFirstOutputTimeoutTitle", "Resend when the first token is slow", "首字超时重试", "首字逾時重試"),
    ("novaFirstOutputTimeoutSubtitle",
     "If a streamed reply shows nothing in time, stop it and send again: up to 3 times per key, then another key. The last try waits until the longest wait, then shows TIMEOUT.",
     "流式回复迟迟没有首字时，中断并重新发送：每个 Key 最多 3 次，之后换其他 Key。最后一次会一直等到最长等待时间，然后提示 TIMEOUT。",
     "串流回覆遲遲沒有首字時，中斷並重新發送：每個 Key 最多 3 次，之後換其他 Key。最後一次會一直等到最長等待時間，然後提示 TIMEOUT。"),
    ("novaFirstOutputTimeoutSeconds", "First-token timeout (seconds)", "首字超时（秒）", "首字逾時（秒）"),
    ("novaFirstOutputMaxWaitSeconds", "Longest wait (seconds)", "最长等待（秒）", "最長等待（秒）"),
    ("novaSlowReplyPromptTitle", "The reply is slow", "回复有点慢", "回覆有點慢"),
    ("novaSlowReplyPromptBody",
     "This request has waited 30 seconds without a reply. Turn on first-token retry? When nothing arrives in time, Nova sends the request again or switches to another key.",
     "这次请求已经等了 30 秒还没有回复。要打开首字超时重试吗？没有及时收到首字时，Nova 会自动重新发送或换其他 Key。",
     "這次請求已經等了 30 秒還沒有回覆。要開啟首字逾時重試嗎？沒有及時收到首字時，Nova 會自動重新發送或換其他 Key。"),
    ("novaSlowReplyEnabledToast",
     "First-token retry is on. Change it in Settings → Auto retry.",
     "已打开首字超时重试，可在 设置 → 自动重试 中修改",
     "已開啟首字逾時重試，可在 設定 → 自動重試 中修改"),
]

out = {
    key: {"en": en, "zh": hans, "zh_Hans": hans, "zh_Hant": hant}
    for key, en, hans, hant in ROWS
}
Path(__file__).with_name("timeout_keys.json").write_text(
    json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(len(out), "keys")
