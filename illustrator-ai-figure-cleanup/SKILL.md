---
name: illustrator-ai-figure-cleanup
description: >-
  Cross-platform workflow (Windows, macOS, Linux; no WSL2 or MinerU required) to audit, clean, and
  standardize native Adobe Illustrator (.ai) scientific figures (AI 2020–2026 / AI24–30) exported
  from R/ggplot2/Python PDF/SVG without altering intended glyphs, sizes, or positions. Use when
  fixing over-merged tick/category text frames, merging over-split vertical or math/sub-superscript
  text labels, safely removing redundant white background rectangles, invisible placeholders, stray
  points, duplicate overlapping lines, or non-clipping wrapper masks, enforcing unified publication
  typography (Arial + italics + safe SymbolMT handling), or avoiding Adobe Illustrator 2026
  ExtendScript crash pitfalls (ucrtbase.dll 0xc0000409).
---

# Illustrator Scientific Figure Cleanup (`.ai` + ExtendScript)

Portable, cross-platform procedure (Windows, macOS, Linux — **no WSL2 and no MinerU required**) for
cleaning and standardizing native Adobe Illustrator `.ai` scientific figures while preserving 100%
native editability, layers, font sizes, glyphs, and `0.00 pt` visual alignment.

## 1. Non-Negotiable Architecture Rules

1. **Never hack `.ai` PDF streams or raw `AIPrivateData` directly**:
   - Native `.ai` files (AI 2020–2026) store both a PDF-compatible stream and `/AIPrivateData*`
     (`%AI24_ZStandard_Data` + `AI11TextDocument` ATE binary/ASCII85 data). Illustrator reads
     `AIPrivateData` on open, ignoring PDF-only edits; stripping or hand-patching ATE risks
     corrupting layers and text editability.
   - **Required pipeline**: read-only ATE audit → generate crash-free ES3 ExtendScript (`.jsx`) →
     run natively inside Adobe Illustrator (`Ctrl+F12` on Windows / `Cmd+F12` on macOS) → dual-layer
     verification (ATE + rendered PDF `Tm` coordinates).
2. **Universal execution inside Adobe Illustrator (`Ctrl+F12` / `Cmd+F12`)**:
   - Always run the generated `.jsx` from inside Illustrator via **`File → Scripts → Other Script...`**
     (`Ctrl+F12` on Windows, `Cmd+F12` on macOS). This works identically across Windows and macOS
     and avoids Windows sandbox COM desktop isolation (`CO_E_SERVER_EXEC_FAILURE` across
     `WinSta0\exebox-...` vs `WinSta0\Default`).
3. **Illustrator 2026 (30.1) crash red lines (`ucrtbase.dll` `0xc0000409`)**:
   - **NEVER** call `textFrame.createOutline()` on a freshly duplicated/edited `TextFrame`.
   - **NEVER** loop `tf.characters[i].remove()` to delete substrings; assign `piece.contents = segText`
     atomically after `orig.duplicate()`.
   - **NEVER** iterate `doc.pageItems` blindly to unlock objects in scatter/UMAP figures (tens of
     thousands of dots); unlock only `doc.layers` plus ancestor containers of targeted objects.
   - **ALWAYS** deep-clone `RGBColor` / `CMYKColor` / `GrayColor` values before overwriting
     `tf.contents`, so no stale native color pointer is reused.
4. **ExtendScript ES3 & encoding rules**:
   - Strictly ES3: no `let`, `const`, `=>`, `.forEach`, `.map`, `.filter`, `.includes`,
     `.startsWith`, `.endsWith`, `.trim`, or `JSON.*`.
   - Save `.jsx` as **UTF-8 with BOM**, pure ASCII source with `\uXXXX` escapes for all non-ASCII
     paths and symbols (`\u2212` `−`, `\u2265` `≥`, `\u0394` `Δ`, `\u03c1` `ρ`, `\u00d7` `×`,
     `\u2013` `–`).
   - Always copy original `.ai` files to a timestamped `backup_<YYYYMMDD_HHMMSS>/` folder before
     editing, and flush step-by-step progress to `trace.log` (`open("a") -> write -> close()`).

## 2. Standard 4-Step Workflow

### Step 1 — Cross-Platform Read-Only Audit (No WSL2 / No MinerU Required)

Run [ai_ate_audit.py](./scripts/ai_ate_audit.py) directly with native Python (Windows / macOS /
Linux). It automatically selects the first available Zstandard backend:
`Python 3.14+ stdlib compression.zstd` → `pip` package `zstandard` / `pyzstd` → `zstd` CLI →
system shared library (`zstd.dll` / `libzstd.dylib` / `libzstd.so.1`):

```bash
python "<skill_dir>/scripts/ai_ate_audit.py" \
  --dir "<path_to_ai_folder>" \
  --out "<workspace>/Antigravity_temp/ai_text_audit/ai_audit.json"
```

- **Fallback if a machine has Python < 3.14 and no `zstd` decoder**: either install the lightweight
  wheel (`pip install zstandard`) or run the bundled zero-Python read-only script
  [ai_audit_in_illustrator.jsx](./scripts/ai_audit_in_illustrator.jsx) inside Adobe Illustrator
  (`Ctrl+F12` / `Cmd+F12`) to dump `ai_illustrator_audit.json`.

Review the audit output for:
1. **Over-merged text frames** (`|tracking| >= 250` on a non-final char, or `>= 5` consecutive spaces),
   exact ATE `/21 /1` character advance offsets (`0.0001 pt`), rotation angle, and left alignment
   (`/10 /0 == 4`).
2. **Over-split text frames** (especially `±90°` vertical axis titles and math/sub-superscript
   fragments like `-log10 P`, `CD8+ CD44+ CD62L-`, `Σpi²`, `10-3`, `Δ = ...`, `ρ = ...`).
3. **Typography anomalies** (font inventory, `SymbolMT` usage, non-Arial fonts, distorted
   horizontal/vertical scale != 100%).

### Step 2 — Generate & Validate Safe ES3 `.jsx`

Write the project-specific `.jsx` under `<workspace>/Antigravity_temp/ai_text_fix/` following the
4-module execution order and safety whitelists in
[jsx_patterns_and_typography.md](./references/jsx_patterns_and_typography.md):

1. **Backup + selective unlock** (`File.copy()` to timestamped backup; handle both already-open and
   closed docs cleanly).
2. **Module 1 (Optional Vector/Mask Cleanup)** — remove only verified junk:
   - Unstroked solid-white background rectangles sitting at the bottom of canvas/panel/legend
     (protect stroked white boxes, hollow scatter markers, white heatmap grid lines, and opacity < 100
     layers).
   - Invisible placeholders (`!filled && !stroked && !clipping`), zero-size paths, stray single
     anchor points, duplicate exact-overlap axis lines, and empty text frames not needed by merges.
   - Redundant clipping masks ONLY when empty or when `contentBounds` lies strictly inside
     `clipBounds` (never release masks clipping `RasterItem`/`PlacedItem` micrographs/WB blots or
     overflowing plot geometry).
3. **Module 2 (Phase 1 — Split Over-Merged Frames FIRST)**:
   - Match by `(rawText, firstBreakTracking)` and use precomputed ATE `/21 /1` offsets with
     `orig.duplicate()` → `piece.contents = seg.text` → restore cloned char attrs with `tracking = 0`
     → `piece.translate(offset * ux, offset * uy)`.
4. **Module 3 (Phase 2 — Merge Over-Split Frames SECOND)**:
   - Use explicit per-file whitelist recipes (`MERGE_RECIPES`) + geometric proximity so neighboring
     independent labels (e.g., volcano gene names, `(n = 13)`/`(n = 12)`) are never falsely merged.
   - Preserve every character's `textFont`, `size`, scale, cloned `fillColor`, and exact relative
     `baselineShift` (`fa[1] - ba[1]` for horizontal; `-(fa[0] - ba[0])` for bottom-to-top vertical).
   - For stacked sub/superscript (e.g. `Σpᵢ²`), apply negative `tracking = -(advWidth / size) * 1000`
     measured from ATE `/21 /1`.
5. **Module 4 (Optional Typography Standardization)**:
   - Standardize to `Arial` (`ArialMT` / `Arial-BoldMT` / `Arial-ItalicMT`), reset distorted H/V
     scaling to `100%`, harmonize panel/title/axis/tick font sizes across figures, and apply standard
     italics (stats *P*, *q*, *n*, *r*; species-cased genes; *in vivo*/*in vitro*).
   - **SymbolMT protection**: NEVER blindly switch `SymbolMT` to `ArialMT` without first remapping
     Symbol codepoints to Unicode (e.g. `S -> Σ`, `a -> α`, `g -> γ`, `m -> μ`, `- -> −`).

Validate the generated `.jsx` natively before handing it to the user:

```bash
python "<skill_dir>/scripts/validate_es3_jsx.py" "<path_to_generated.jsx>"
```

### Step 3 — User Runs Script in Adobe Illustrator

Instruct the user to press **`Ctrl+F12`** (Windows) or **`Cmd+F12`** (macOS) via
`File → Scripts → Other Script...`, select the generated `.jsx`, and confirm completion.

### Step 4 — Dual-Layer Post-Fix Verification

Re-run [ai_ate_audit.py](./scripts/ai_ate_audit.py) natively (add `--pdf-grep "(keyword1)" "(keyword2)"`
to spot-check rendered PDF `Tm` coordinates using pure Python stdlib `zlib` — no MinerU or external
PDF libraries needed):

```bash
python "<skill_dir>/scripts/ai_ate_audit.py" \
  --dir "<path_to_ai_folder>" \
  --pdf-grep "(log)" "(CD8)"
```

Confirm:
1. `0` remaining cross-word high-tracking (`|tracking| >= 250`) or multi-space (`>= 5`) frames.
2. Every merged target string exists with intact per-character fonts and sizes.
3. Rendered PDF `Tm` coordinates match original positions within `0.00–0.05 pt`.

## 3. Source-Level Prevention (R / `ggplot2`)

When generating new figures in R, use the `theme_pub()` pattern in
[jsx_patterns_and_typography.md](./references/jsx_patterns_and_typography.md) (`element_blank()` for
plot/panel/legend/strip backgrounds, `Arial` family, Unicode superscripts/subscripts instead of
`plotmath` `expression()`, `cairo_pdf` or `svglite`) to prevent ~80% of downstream Illustrator issues.

## 4. Portability Across Machines

This `illustrator-ai-figure-cleanup/` folder is self-contained (zero WSL2, zero MinerU, zero
hardcoded user paths). Copy the folder to `~/.gemini/config/skills/illustrator-ai-figure-cleanup/`
(or `<workspace>/.agents/skills/illustrator-ai-figure-cleanup/`) on any Windows, macOS, or Linux
machine.
