"""Insert new ARB entries after an anchor key, keeping each file's line endings.

Usage (run from the nova/ repo root):
    python tool/nova_add_l10n_keys.py [keys.json]

keys.json maps key -> {"en": ..., "zh": ..., "zh_Hans": ..., "zh_Hant": ...}.
Without an argument the inline NEW_KEYS below are used. Already-present keys are skipped, so the
script is safe to re-run.
"""

import json
import sys
from pathlib import Path

ANCHOR = "multiKeyPageDelete"

# key -> {locale file suffix: value}
NEW_KEYS = {
    "chatInputBarSwitchKeyTooltip": {
        "en": "Switch API key", "zh": "切换 Key",
        "zh_Hans": "切换 Key", "zh_Hant": "切換 Key",
    },
    "chatInputBarSwitchKeyHint": {
        "en": "If the chosen key fails, the other keys are tried automatically.",
        "zh": "选中的 Key 出错时，会自动改用其他 Key。",
        "zh_Hans": "选中的 Key 出错时，会自动改用其他 Key。",
        "zh_Hant": "選中的 Key 出錯時，會自動改用其他 Key。",
    },
}


def main() -> None:
    keys = NEW_KEYS
    if len(sys.argv) > 1:
        keys = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    for suffix in ("en", "zh", "zh_Hans", "zh_Hant"):
        path = Path(f"lib/l10n/app_{suffix}.arb")
        raw = path.read_bytes().decode("utf-8")
        newline = "\r\n" if "\r\n" in raw else "\n"
        existing = json.loads(raw)
        lines = raw.split(newline)
        idx = next(
            i for i, line in enumerate(lines) if line.lstrip().startswith(f'"{ANCHOR}"')
        )
        indent = lines[idx][: len(lines[idx]) - len(lines[idx].lstrip())]
        added = []
        for key, values in keys.items():
            if key in existing:
                continue
            value = json.dumps(values[suffix], ensure_ascii=False)
            added.append(f'{indent}"{key}": {value},')
        if not lines[idx].rstrip().endswith(","):
            lines[idx] = lines[idx].rstrip() + ","
        lines[idx + 1 : idx + 1] = added
        path.write_bytes(newline.join(lines).encode("utf-8"))
        json.loads(path.read_bytes().decode("utf-8"))  # must still be valid JSON
        print(f"{path}: added {len(added)}")


if __name__ == "__main__":
    main()
