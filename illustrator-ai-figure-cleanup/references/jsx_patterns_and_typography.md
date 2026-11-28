# ExtendScript Patterns, Vector Cleanup Rules & Publication Typography

Reference manual for `illustrator-ai-figure-cleanup`.

---

## 1. Module 1 — Safe Removal of Redundant Shapes, Lines, Masks & White Backgrounds

When cleaning R / `ggplot2` / `patchwork` / `cairo_pdf` vector imports in Illustrator, collect
candidates in a read-only pass first, then delete in reverse order. Never delete blindly.

### A. Redundant White Background Rectangles
- **Safe to delete**:
  - 4-point closed axis-aligned `PathItem` rectangle with `!stroked`, solid white fill (`RGB 255/255/255`, `CMYK 0/0/0/0`, or `Gray 0`, tolerance `<= 1`), `opacity >= 99`, and located at the **bottom** of its layer/group (full-artboard, plot-panel, or legend background).
- **Protected whitelist (DO NOT delete)**:
  - Any white shape with `stroked == true` (boxplots, legend frames, callout boxes, hollow markers).
  - White shapes layered **above** data/lines (white-core hollow scatter points, violin inner dots, white heatmap grid lines, text halo pads behind statistical brackets).
  - Semi-transparent (`opacity < 100`) overlays.

### B. Invisible Placeholders, Stray Points, Empty TextFrames & Duplicate Lines
- **Safe to delete**:
  - Non-clipping, non-guide `PathItem` with `!filled && !stroked`.
  - Stray single-point paths (`pathPoints.length <= 1`, `!filled && !stroked`) and zero-area degenerate paths (`w == 0 && h == 0`).
  - `opacity == 0` invisible paths.
  - Empty or whitespace-only `TextFrame`s **not** referenced by a Phase-2 merge recipe.
  - Duplicate overlapping axis/border lines within the same parent group (identical endpoints within `0.05 pt`, same stroke color and stroke width — keep 1, remove duplicates).

### C. Redundant Clipping Masks (`GroupItem.clipped === true`)
- **Safe to release & remove mask path**:
  1. Empty clip group (only the `clipping == true` path exists, zero content items).
  2. Pure-text wrapper clip group where all text bounds lie strictly inside the clip rectangle.
  3. **Non-clipping wrapper mask**: compute union `contentBounds` of all non-clipping children; if `contentBounds` sits strictly inside `clipBounds` (within `0.5 pt` margin), the mask clips nothing — move children out of the group (or ungroup) and remove the mask path.
  4. Duplicate nested identical-bounds masks: keep only the innermost effective mask.
- **Protected masks (DO NOT release)**:
  1. Any clip group containing a `RasterItem` or `PlacedItem` (microscopy, H&E, Western blot crops, rasterized heatmaps).
  2. Any plot-panel mask whose `contentBounds` extends outside `clipBounds` by `> 0.5 pt` (actively cropping overflowing scatter points, fitted lines, or error bands).

---

## 2. Module 2 & 3 — Crash-Free ES3 ExtendScript Snippets

### Clone Colors by Value (Required before mutating `.contents`)

```javascript
function cloneColor(col) {
    if (!col) return null;
    try {
        var tn = col.typename;
        if (tn === "RGBColor") {
            var c1 = new RGBColor();
            c1.red = col.red; c1.green = col.green; c1.blue = col.blue;
            return c1;
        }
        if (tn === "CMYKColor") {
            var c2 = new CMYKColor();
            c2.cyan = col.cyan; c2.magenta = col.magenta;
            c2.yellow = col.yellow; c2.black = col.black;
            return c2;
        }
        if (tn === "GrayColor") {
            var c3 = new GrayColor();
            c3.gray = col.gray;
            return c3;
        }
        if (tn === "NoColor") return new NoColor();
    } catch (e) {}
    return null;
}
```

### Split Over-Merged Frame Using Precomputed ATE `/21 /1` Offsets

```javascript
var attr0 = snapshotSingleCharAttr(orig.characters[0].characterAttributes, null);
for (var s = 0; s < rec.segs.length; s++) {
    var seg = rec.segs[s];
    var piece = orig.duplicate(); // zero args keeps exact layer/group/matrix
    piece.contents = seg.text;    // atomic replace, no characters[].remove()
    applyAttrToCharRange(piece.textRange.characterAttributes, attr0, 0);
    if (Math.abs(seg.offset) > 0.0001) {
        piece.translate(seg.offset * ux, seg.offset * uy);
    }
}
orig.remove();
```

### Relative `baselineShift` Formulas for Merging Sub/Superscripts

In Adobe Illustrator ExtendScript DOM (`+X` right, `+Y` up):
- Horizontal (`L → R`): `dBaseline = frag.anchor[1] - base.anchor[1]`
- Vertical bottom-to-top (`+90° CCW`, reading `+Y`): `dBaseline = -(frag.anchor[0] - base.anchor[0])`
- Vertical top-to-bottom (`-90° CW`, reading `-Y`): `dBaseline = (frag.anchor[0] - base.anchor[0])`
- Snap tiny jitter `Math.abs(dBaseline) < 0.15` to `0`; force `dBaseline = 0` on pure space fragments.
- Stacked sub/superscript (e.g., `Σpᵢ²`): compute `tracking = -Math.round((subAdvWidthPt / subFontSizePt) * 1000)` on the subscript character (`-222` for `ArialMT 4.9 pt` `"i"` with `1.08887 pt` advance).

---

## 3. Module 4 — Publication Typography & `SymbolMT` Safety

### Target Hierarchy (1:1 Final Print Width: Single Column 85 mm / Double Column 170–180 mm)

| Element | Font | Size | Rules |
|---|---|---|---|
| Panel letters (`A`, `B`, `C`…) | `Arial-BoldMT` | `9–10 pt` | Identical across all main & supplemental figures |
| Subplot / group titles | `Arial-BoldMT` or `ArialMT` | `7–8 pt` | Uniform within same tier |
| Axis titles (X / Y) | `ArialMT` | `7 pt` (`6.5–7.5 pt`) | Single unbroken frame (including vertical labels) |
| Axis ticks / categories / legend | `ArialMT` | `6–6.5 pt` (`>= 5 pt`) | Separate frames per tick/category |
| In-plot stats & gene callouts | `ArialMT` / `Arial-ItalicMT` | `5.5–6.5 pt` | Sub/superscript at `~70%` of base size |
| Scale transform | — | `H = 100%, V = 100%` | Never stretch or squash glyphs |

### Mandatory Italics vs Upright
- **Italic (`Arial-ItalicMT`)**: statistical symbols (*P*, *q*, *n*, *r*, *R*², *t*, *F*), human genes (ALL-CAPS italic: *CX3CR1*, *IFNG*, *GZMB*), mouse genes (Title-case italic: *Tnf*, *Il1b*, *Stat1*, *Apoe*⁻/⁻), Latin phrases (*in vivo*, *in vitro*).
- **Upright (`ArialMT`)**: proteins (IFN-γ, STAT1, CD8, CD44, CD62L, CD69, CD25), cell subsets (CD8⁺ TEM), Greek symbols (α, β, γ, Δ, ρ, μ), numbers and units (mm, μM, %).

### `SymbolMT` Pitfall & Safe Mapping Table

Never blindly reassign `SymbolMT` characters to `ArialMT` without converting the underlying character codepoint first:

| Raw char in `SymbolMT` | Visual Glyph | Safe Unicode in `ArialMT` | Escape for ES3 `.jsx` |
|---|---|---|---|
| `S` | Σ | `Σ` | `\u03a3` |
| `D` | Δ | `Δ` | `\u0394` |
| `a` | α | `α` | `\u03b1` |
| `b` | β | `β` | `\u03b2` |
| `g` | γ | `γ` | `\u03b3` |
| `m` | μ | `μ` | `\u03bc` |
| `r` | ρ | `ρ` | `\u03c1` |
| `-` | − (minus) | `−` | `\u2212` |
| `£` (`0xA3`) | ≤ | `≤` | `\u2264` |
| `³` (`0xB3`) | ≥ | `≥` | `\u2265` |
| `´` (`0xB4`) | × | `×` | `\u00d7` |
| `±` (`0xB1`) | ± | `±` | `\u00b1` |

When unifying fonts across a figure, replace non-Arial/non-Symbol fonts (`Helvetica`, `TimesNewRomanPSMT`, `Calibri`, `AdobeSongStd-Light`, etc.) with the matching weight/style of `Arial`, and either remap `SymbolMT` via the table above or protect `SymbolMT` glyphs explicitly.

---

## 4. Source-Level Prevention in R / `ggplot2`

```r
theme_pub <- function(base_size = 7, base_family = "Arial") {
  ggplot2::theme_classic(base_size = base_size, base_family = base_family) +
    ggplot2::theme(
      plot.background   = ggplot2::element_blank(),
      panel.background  = ggplot2::element_blank(),
      legend.background = ggplot2::element_blank(),
      legend.key        = ggplot2::element_blank(),
      strip.background  = ggplot2::element_blank(),
      plot.title        = ggplot2::element_text(size = 7.5, face = "bold", color = "black"),
      axis.title        = ggplot2::element_text(size = 7,   color = "black"),
      axis.text         = ggplot2::element_text(size = 6.5, color = "black"),
      legend.title      = ggplot2::element_text(size = 6.5, color = "black"),
      legend.text       = ggplot2::element_text(size = 6,   color = "black"),
      axis.line         = ggplot2::element_line(linewidth = 0.4, color = "black"),
      axis.ticks        = ggplot2::element_line(linewidth = 0.4, color = "black")
    )
}
```

- Prefer native Unicode (`"CD8\u207a CD44\u207a CD62L\u207b"`, `"\u2212log\u2081\u2080 FDR"`, `"log\u2082 fold change"`) over `plotmath` `expression()`.
- Export with `cairo_pdf(..., family = "Arial")` or `svglite::svglite()`.
- Never align two group titles inside one string using spaces; use separate `annotate()` calls or `patchwork` titles.
