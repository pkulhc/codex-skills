#!/usr/bin/env python3
"""Static validator for Adobe Illustrator 2026 ES3 ExtendScript (.jsx) files.

Checks:
  1. UTF-8 with BOM encoding (required for reliable Windows ExtendScript parsing)
  2. Pure ASCII source (all non-ASCII paths/symbols escaped as \\uXXXX)
  3. Balanced (), [], {} outside comments/strings/regexes
  4. Zero ES6+ constructs unsupported by ExtendScript ES3
  5. Zero Illustrator 2026 crash-prone API patterns (.createOutline, characters[].remove, doc.pageItems)
"""

import argparse
import pathlib
import re
import sys


def strip_js_literals(s: str) -> str:
    out, i, n, state = [], 0, len(s), "code"
    while i < n:
        c = s[i]
        nxt = s[i + 1] if i + 1 < n else ""
        if state == "code":
            if c == "/" and nxt == "/":
                state = "lc"; i += 2; continue
            if c == "/" and nxt == "*":
                state = "bc"; i += 2; continue
            if c == '"':
                state = "dq"; i += 1; continue
            if c == "'":
                state = "sq"; i += 1; continue
            if c == "/" and nxt not in ("/", "*"):
                prev = "".join(out[-12:]).rstrip()
                if prev.endswith(("=", "(", "[", ",", ":", "!", ";", "return", "test", "exec", "replace")):
                    state = "re"; i += 1; continue
            out.append(c)
        elif state == "lc":
            if c == "\n":
                state = "code"; out.append("\n")
        elif state == "bc":
            if c == "*" and nxt == "/":
                state = "code"; i += 2; continue
        elif state == "dq":
            if c == "\\": i += 2; continue
            if c == '"': state = "code"
        elif state == "sq":
            if c == "\\": i += 2; continue
            if c == "'": state = "code"
        elif state == "re":
            if c == "\\": i += 2; continue
            if c == "/": state = "code"
        i += 1
    if state != "code":
        raise ValueError(f"Unclosed literal or comment: state={state}")
    return "".join(out)


def validate_jsx(path: pathlib.Path, allow_page_items: bool = False) -> list:
    errors = []
    raw = path.read_bytes()
    if not raw.startswith(b"\xef\xbb\xbf"):
        errors.append("Missing UTF-8 BOM (EF BB BF)")
        text = raw.decode("utf-8", errors="replace")
    else:
        text = raw[3:].decode("utf-8")

    non_ascii = [(i, repr(c)) for i, c in enumerate(text) if ord(c) > 127]
    if non_ascii:
        errors.append(f"Found {len(non_ascii)} unescaped non-ASCII chars (use \\uXXXX), first: {non_ascii[:5]}")

    try:
        stripped = strip_js_literals(text)
    except ValueError as e:
        errors.append(str(e))
        return errors

    stack = []
    pairs = {"(": ")", "[": "]", "{": "}"}
    for pos, ch in enumerate(stripped):
        if ch in pairs:
            stack.append((ch, pos))
        elif ch in pairs.values():
            if not stack or pairs[stack[-1][0]] != ch:
                errors.append(f"Bracket mismatch at stripped offset {pos}: unexpected {ch!r}")
                break
            stack.pop()
    if stack:
        errors.append(f"Unclosed brackets: {stack[:5]}")

    es6_patterns = [
        (r"\blet\b", "ES6 let"),
        (r"\bconst\b", "ES6 const"),
        (r"=>", "ES6 arrow function"),
        (r"\.forEach\(", "ES5 Array.forEach"),
        (r"\.map\(", "ES5 Array.map"),
        (r"\.filter\(", "ES5 Array.filter"),
        (r"\.includes\(", "ES6 includes"),
        (r"\.startsWith\(", "ES6 startsWith"),
        (r"\.endsWith\(", "ES6 endsWith"),
        (r"\.trim\(", "ES5 String.trim"),
        (r"\bJSON\.", "JSON object unavailable in ES3"),
    ]
    for pat, label in es6_patterns:
        if re.search(pat, stripped):
            errors.append(f"Forbidden non-ES3 construct: {label}")

    crash_patterns = [
        (r"\.createOutline\s*\(", "Illustrator 2026 crash risk: .createOutline()"),
        (r"characters\s*\[[^\]]+\]\s*\.remove\s*\(", "Illustrator 2026 crash risk: characters[].remove()"),
    ]
    if not allow_page_items:
        crash_patterns.append((r"\bdoc\.pageItems\b", "Avoid full doc.pageItems loop (unlock layers + targeted ancestors only)"))
    for pat, label in crash_patterns:
        if re.search(pat, stripped):
            errors.append(label)

    return errors


def main():
    ap = argparse.ArgumentParser(description="Validate ES3 compliance and Illustrator 2026 crash safety of a .jsx script.")
    ap.add_argument("jsx_file", type=pathlib.Path)
    ap.add_argument("--allow-page-items", action="store_true")
    args = ap.parse_args()

    errs = validate_jsx(args.jsx_file, allow_page_items=args.allow_page_items)
    if errs:
        print("VALIDATION FAILED:")
        for e in errs:
            print("  -", e)
        sys.exit(1)
    print(f"VALIDATION PASSED: {args.jsx_file} ({args.jsx_file.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
