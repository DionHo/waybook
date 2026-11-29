#!/usr/bin/env python3
"""Lists the UI strings in the Swift sources as String Catalog keys.

Run from the repository root: python3 tools/extract_strings.py WaybookPhone AppShared ...
Interpolations become %@ (strings) or %lld (integers, guessed from the expression), the way
Xcode keys them. Used to keep Localizable.xcstrings complete without Xcode's own extraction.
"""
import re
import sys
from pathlib import Path

CALLS = (r'(?:Text|Label|Button|Toggle|Picker|LabeledContent|Section|TextField|DatePicker|Stepper|'
         r'ContentUnavailableView|navigationTitle|confirmationDialog|alert|Menu|Marker)')
PATTERNS = [
    re.compile(CALLS + r'\(\s*"((?:[^"\\]|\\.)*)"'),
    re.compile(r'String\(localized:\s*"((?:[^"\\]|\\.)*)"'),
    re.compile(r'LocalizedStringKey\(\s*"((?:[^"\\]|\\.)*)"'),
    re.compile(r'(?:title|text):\s*"((?:[^"\\]|\\.)*)"'),
    re.compile(r'return\s+"((?:[^"\\]|\\.)*)"'),
    re.compile(r'(?:LocalizedStringResource|IntentDescription)\s*(?:=|\()\s*"((?:[^"\\]|\\.)*)"'),
    re.compile(r'dialog:\s*"((?:[^"\\]|\\.)*)"'),
    re.compile(r'phrases:\s*\["((?:[^"\\]|\\.)*)"'),
    re.compile(r'shortTitle:\s*"((?:[^"\\]|\\.)*)"'),
    re.compile(r'\?\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"'),
]
SYMBOL_WORDS = {"airplane", "bicycle", "briefcase", "waveform", "tablecells", "circle", "eye", "photo", "video"}
INT_PATTERN = re.compile(r"\.count\b|\bInt\(|\.week\b(?!\s*\()|openItems|\.line\b|\.unchanged\b")


def key(literal: str) -> str:
    def repl(m):
        expr = m.group(1)
        if expr == ".applicationName":
            return "${applicationName}"
        return "%lld" if INT_PATTERN.search(expr) else "%@"
    out, depth, i, buf = [], 0, 0, literal
    # Replace \( ... ) with balanced parentheses.
    result = ""
    while i < len(buf):
        if buf.startswith("\\(", i):
            j, depth = i + 2, 1
            while j < len(buf) and depth:
                depth += {"(": 1, ")": -1}.get(buf[j], 0)
                j += 1
            result += repl(re.match(r"(.*)", buf[i + 2:j - 1]))
            i = j
        else:
            result += buf[i]
            i += 1
    return result.replace('\\"', '"').replace("\\n", "\n")


def main(dirs):
    keys = set()
    for d in dirs:
        for f in Path(d).rglob("*.swift"):
            src = f.read_text()
            for p in PATTERNS:
                for m in p.finditer(src):
                    for g in m.groups():
                        if not g or g.startswith(("waybook://", "-Waybook")):
                            continue
                        k = key(g)
                        letters = re.sub(r"%(@|lld)|\$\{applicationName\}", "", k)
                        if not re.search(r"[A-Za-z]{2}", letters):
                            continue  # format-only, nothing to translate
                        if re.fullmatch(r"[a-z0-9]+(\.[a-z0-9]+)+", k) or re.fullmatch(r"[a-z]{2}-[A-Z]{2}", k):
                            continue  # SF Symbol names and locale identifiers
                        if k in SYMBOL_WORDS or k.startswith("„"):
                            continue
                        keys.add(k)
    for k in sorted(keys):
        print(k)


if __name__ == "__main__":
    main(sys.argv[1:])
