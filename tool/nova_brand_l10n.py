"""Replace the user-visible brand name in ARB translation values.

Usage (run from the nova/ repo root):
    python tool/nova_brand_l10n.py Kelivo Nova

Only the *value* of non-metadata keys is touched. Keys, "@key" metadata,
URLs and the keys listed in KEEP_KEYS stay exactly as upstream wrote them,
so the diff against upstream stays small and easy to re-apply after merges.
"""

import re
import sys
from pathlib import Path

# Keys whose values must keep the upstream name (they refer to upstream's
# community groups or to upstream's own built-in search service).
KEEP_KEYS = {
    "aboutPageQQGroupOne",
    "aboutPageQQGroupTwo",
    "aboutPageQQGroupThree",
    "searchServiceNameKelivo",
}

# One ARB entry per line: "key": "value",
LINE_RE = re.compile(r'^(\s*"(?P<key>[^"@][^"]*)"\s*:\s*")(?P<value>(?:[^"\\]|\\.)*)("\s*,?\s*)$')
URL_RE = re.compile(r"https?://\S+|[\w.-]+\.(?:com|org|net|io)/\S*")


def replace_outside_urls(value: str, old: str, new: str) -> str:
    parts = []
    last = 0
    for match in URL_RE.finditer(value):
        parts.append(value[last:match.start()].replace(old, new))
        parts.append(match.group(0))
        last = match.end()
    parts.append(value[last:].replace(old, new))
    return "".join(parts)


def process(path: Path, old: str, new: str) -> int:
    raw = path.read_bytes().decode("utf-8")
    newline = "\r\n" if "\r\n" in raw else "\n"
    changed = 0
    out = []
    for line in raw.split(newline):
        m = LINE_RE.match(line)
        if m and m.group("key") not in KEEP_KEYS and old in m.group("value"):
            value = replace_outside_urls(m.group("value"), old, new)
            if value != m.group("value"):
                line = m.group(1) + value + m.group(4)
                changed += 1
        out.append(line)
    path.write_bytes(newline.join(out).encode("utf-8"))
    return changed


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit("usage: brand_l10n.py <old> <new>")
    old, new = sys.argv[1], sys.argv[2]
    files = sorted(Path("lib/l10n").glob("app_*.arb"))
    if not files:
        sys.exit("no lib/l10n/app_*.arb found; run from the repo root")
    for f in files:
        print(f"{f}: {process(f, old, new)} values changed")


if __name__ == "__main__":
    main()
