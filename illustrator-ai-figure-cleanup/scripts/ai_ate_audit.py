#!/usr/bin/env python3
"""Cross-platform read-only auditor for native Adobe Illustrator (.ai) files.

Works natively on Windows, macOS, and Linux without WSL2 or MinerU.
Decompresses AI24/AI30 ZStandard /AIPrivateData streams using the first
available backend:
  1. Python 3.14+ stdlib `compression.zstd` (zero external dependencies)
  2. `zstandard` package (`pip install zstandard`)
  3. `pyzstd` package (`pip install pyzstd`)
  4. `zstd` CLI on PATH
  5. System shared library via ctypes (zstd.dll / libzstd.dylib / libzstd.so.1)
"""

import argparse
import base64
import ctypes
import glob
import json
import math
import os
import re
import shutil
import subprocess
import sys
import zlib


def _zstd_decompress_ctypes(data: bytes) -> bytes:
    candidates = []
    if sys.platform == "win32":
        candidates = ["zstd.dll", "libzstd.dll"]
    elif sys.platform == "darwin":
        candidates = [
            "libzstd.dylib",
            "/opt/homebrew/lib/libzstd.dylib",
            "/usr/local/lib/libzstd.dylib",
        ]
    else:
        candidates = ["libzstd.so.1", "libzstd.so"]

    lib = None
    for cand in candidates:
        try:
            lib = ctypes.CDLL(cand)
            break
        except OSError:
            continue
    if lib is None:
        raise OSError("No system libzstd shared library found")

    lib.ZSTD_createDStream.restype = ctypes.c_void_p
    lib.ZSTD_freeDStream.argtypes = [ctypes.c_void_p]
    lib.ZSTD_initDStream.argtypes = [ctypes.c_void_p]
    lib.ZSTD_initDStream.restype = ctypes.c_size_t
    lib.ZSTD_isError.argtypes = [ctypes.c_size_t]
    lib.ZSTD_isError.restype = ctypes.c_uint

    class ZSTD_inBuffer(ctypes.Structure):
        _fields_ = [("src", ctypes.c_void_p), ("size", ctypes.c_size_t), ("pos", ctypes.c_size_t)]

    class ZSTD_outBuffer(ctypes.Structure):
        _fields_ = [("dst", ctypes.c_void_p), ("size", ctypes.c_size_t), ("pos", ctypes.c_size_t)]

    lib.ZSTD_decompressStream.argtypes = [
        ctypes.c_void_p,
        ctypes.POINTER(ZSTD_outBuffer),
        ctypes.POINTER(ZSTD_inBuffer),
    ]
    lib.ZSTD_decompressStream.restype = ctypes.c_size_t

    dstream = lib.ZSTD_createDStream()
    lib.ZSTD_initDStream(dstream)
    in_buf_arr = ctypes.create_string_buffer(data, len(data))
    in_buf = ZSTD_inBuffer(ctypes.addressof(in_buf_arr), len(data), 0)
    out_chunk = ctypes.create_string_buffer(1024 * 1024)
    chunks = []
    try:
        while in_buf.pos < in_buf.size:
            out_buf = ZSTD_outBuffer(ctypes.addressof(out_chunk), len(out_chunk), 0)
            ret = lib.ZSTD_decompressStream(dstream, ctypes.byref(out_buf), ctypes.byref(in_buf))
            if lib.ZSTD_isError(ret):
                raise RuntimeError(f"zstd error {ret} at pos {in_buf.pos}")
            if out_buf.pos:
                chunks.append(out_chunk.raw[: out_buf.pos])
            if ret == 0 and in_buf.pos >= in_buf.size:
                break
    finally:
        lib.ZSTD_freeDStream(dstream)
    return b"".join(chunks)


def zstd_decompress(data: bytes) -> tuple[bytes, str]:
    # 1. Python 3.14+ stdlib compression.zstd
    try:
        from compression import zstd as std_zstd  # type: ignore
        return std_zstd.decompress(data), "stdlib:compression.zstd"
    except Exception:
        pass

    # 2. python-zstandard
    try:
        import zstandard  # type: ignore
        dctx = zstandard.ZstdDecompressor()
        with dctx.stream_reader(data) as reader:
            return reader.read(), "pkg:zstandard"
    except Exception:
        pass

    # 3. pyzstd
    try:
        import pyzstd  # type: ignore
        return pyzstd.decompress(data), "pkg:pyzstd"
    except Exception:
        pass

    # 4. zstd CLI
    zstd_bin = shutil.which("zstd")
    if zstd_bin:
        proc = subprocess.run([zstd_bin, "-d", "-c"], input=data, capture_output=True)
        if proc.returncode == 0:
            return proc.stdout, f"cli:{zstd_bin}"

    # 5. system libzstd via ctypes
    try:
        return _zstd_decompress_ctypes(data), "ctypes:libzstd"
    except Exception:
        pass

    raise RuntimeError(
        "No Zstandard decoder available. Install Python 3.14+, run `pip install zstandard`, "
        "install the `zstd` CLI, or use the bundled zero-Python `scripts/ai_audit_in_illustrator.jsx` "
        "directly inside Adobe Illustrator (Ctrl+F12 / Cmd+F12)."
    )


def extract_ai_private(ai_path: str) -> tuple[bytes, str]:
    with open(ai_path, "rb") as f:
        data = f.read()
    streams = sorted(
        (int(m.group(1)), int(m.group(2)))
        for m in re.finditer(rb"/AIPrivateData(\d+)\s+(\d+)\s+0\s+R", data)
    )
    raw_chunks = []
    for _, objnum in streams:
        om = re.search(rb"\b" + str(objnum).encode() + rb"\s+0\s+obj\b(.*?)\bendobj\b", data, re.S)
        if not om:
            continue
        body = om.group(1)
        sm = re.search(rb"stream\r?\n(.*?)\r?\nendstream", body, re.S)
        if not sm:
            continue
        raw = sm.group(1)
        if b"/FlateDecode" in body.split(b"stream")[0]:
            raw = zlib.decompress(raw)
        raw_chunks.append(raw)
    joined = b"".join(raw_chunks)
    if joined.startswith(b"%AI24_ZStandard_Data"):
        pos = joined.find(b"\x28\xb5\x2f\xfd")
        return zstd_decompress(joined[pos:])
    if b"%AI12_CompressedData" in joined[:64]:
        pos = joined.find(b"%AI12_CompressedData") + len(b"%AI12_CompressedData")
        return zlib.decompress(joined[pos:]), "zlib:AI12"
    return joined, "raw"


def decode_ate(dec: bytes) -> bytes:
    m = re.search(rb"%AI11_BeginTextDocument(.*?)%AI11_EndTextDocument", dec, re.S)
    if not m:
        return b""
    blk = m.group(1)
    m2 = re.search(rb"/ASCII85Decode\s*,(.*?)~>", blk, re.S)
    if not m2:
        return blk
    a85 = re.sub(rb"(?m)^%", b"", m2.group(1))
    a85 = re.sub(rb"\s+", b"", a85)
    raw = base64.a85decode(a85, adobe=False)
    if raw[:2] in (b"\x78\x9c", b"\x78\xda", b"\x78\x01"):
        raw = zlib.decompress(raw)
    return raw


def unescape_ps(b: bytes) -> bytes:
    out = bytearray()
    i, n = 0, len(b)
    while i < n:
        if b[i] == 0x5C and i + 1 < n:
            nxt = b[i + 1]
            if nxt in b"01234567":
                oct_s = bytes([nxt])
                j = i + 2
                while j < min(i + 4, n) and b[j] in b"01234567":
                    oct_s += bytes([b[j]])
                    j += 1
                out.append(int(oct_s, 8) & 0xFF)
                i = j
            elif nxt == ord("r"):
                out.append(0x0D); i += 2
            elif nxt == ord("n"):
                out.append(0x0A); i += 2
            elif nxt == ord("t"):
                out.append(0x09); i += 2
            elif nxt == ord("b"):
                out.append(0x08); i += 2
            elif nxt == ord("f"):
                out.append(0x0C); i += 2
            else:
                out.append(nxt); i += 2
        else:
            out.append(b[i]); i += 1
    return bytes(out)


def parse_parens(buf: bytes, start: int):
    depth, i, n = 1, start + 1, len(buf)
    while i < n and depth > 0:
        if buf[i] == 0x5C:
            i += 2
            continue
        if buf[i] == ord("("):
            depth += 1
        elif buf[i] == ord(")"):
            depth -= 1
        i += 1
    return buf[start + 1 : i - 1], i


def parse_ate_all(ate: bytes):
    fonts = []
    for m in re.finditer(rb"/99\s+/CoolTypeFont.*?/0\s*\(\xfe\xff", ate, re.S):
        raw, _ = parse_parens(ate, m.end() - 3)
        fonts.append(unescape_ps(raw)[2:].decode("utf-16-be", "replace"))

    first_story_m = re.search(rb"<<\s*/0\s*<<\s*/0\s*\(\xfe\xff[^\)]*?\x00\r\)", ate)
    frames_by_id = {}
    if first_story_m:
        pre = ate[: first_story_m.start()]
        for idx, mm in enumerate(
            re.finditer(
                rb"/2\s*\[\s*([-\d.eE]+)\s+([-\d.eE]+)\s+([-\d.eE]+)\s+([-\d.eE]+)\s+([-\d.eE]+)\s+([-\d.eE]+)\s*\]",
                pre,
            )
        ):
            frames_by_id[idx] = [float(mm.group(k)) for k in range(1, 7)]

    stories = []
    pos = first_story_m.start() if first_story_m else 0
    while True:
        idx = ate.find(b"<< /0 << /0 (\xfe\xff", pos)
        if idx < 0:
            break
        raw_s, pend = parse_parens(ate, idx + 12)
        u = unescape_ps(raw_s)
        txt = u[2:].decode("utf-16-be", "replace") if u.startswith(b"\xfe\xff") else u.decode("latin1", "replace")
        nxt_idx = ate.find(b"<< /0 << /0 (\xfe\xff", pend)
        seg = ate[pend : nxt_idx if nxt_idx >= 0 else len(ate)]

        runs = []
        sr_m = re.search(rb"/6\s*<<\s*/0\s*\[(.*?)\]\s*>>\s*/10\b", seg, re.S)
        if sr_m:
            for rm in re.finditer(rb"/6\s*<<(.*?)>>\s*>>\s*>>\s*/1\s+(\d+)\s*>>", sr_m.group(1), re.S):
                props = rm.group(1)
                rlen = int(rm.group(2))
                f_m = re.search(rb"(?:^|\s)/0\s+(\d+)\b", props)
                sz_m = re.search(rb"(?:^|\s)/1\s+([-\d.]+)\b", props)
                hs_m = re.search(rb"(?:^|\s)/6\s+([-\d.]+)\b", props)
                vs_m = re.search(rb"(?:^|\s)/7\s+([-\d.]+)\b", props)
                tr_m = re.search(rb"(?:^|\s)/8\s+([-\d.]+)\b", props)
                f_idx = int(f_m.group(1)) if f_m else -1
                runs.append(
                    {
                        "len": rlen,
                        "font": fonts[f_idx] if 0 <= f_idx < len(fonts) else str(f_idx),
                        "size": float(sz_m.group(1)) if sz_m else 0.0,
                        "hScale": round(float(hs_m.group(1)) * 100, 2) if hs_m else 100.0,
                        "vScale": round(float(vs_m.group(1)) * 100, 2) if vs_m else 100.0,
                        "tracking": float(tr_m.group(1)) if tr_m else 0.0,
                    }
                )

        m10 = re.search(rb"/10\s*<<\s*/0\s*(\d+)", seg)
        just_val = int(m10.group(1)) if m10 else -1
        m21 = re.search(rb"/21\s*<<\s*/0\s*\[[^\]]*\]\s*/1\s*\[\s*([^\]]+)\]", seg)
        advs = [round(float(x), 4) for x in m21.group(1).split()] if m21 else []

        fid_m = re.search(rb"/99\s+/F\s+/10\s+(\d+)", seg)
        fid = int(fid_m.group(1)) if fid_m else -1
        anc_m = re.search(rb"/99\s+/F\s+/10\s+\d+\s+/0\s*<<\s*/0\s*\[\s*([-\d.]+)\s+([-\d.]+)\s*\]", seg)
        anc = [round(float(anc_m.group(1)), 2), round(float(anc_m.group(2)), 2)] if anc_m else None
        mat = frames_by_id.get(fid)
        angle = round(math.degrees(math.atan2(mat[1], mat[0])), 1) if mat else 0.0

        stories.append(
            {
                "story_idx": len(stories),
                "text": txt,
                "runs": runs,
                "just": just_val,
                "advs": advs,
                "anc": anc,
                "angle": angle,
            }
        )
        pos = pend
    return fonts, stories


def inspect_pdf_tm(ai_path: str, keywords: list[str]) -> list[str]:
    """Inspect raw PDF content-stream Tm/Tj lines (pure stdlib zlib, no PDF libs)."""
    with open(ai_path, "rb") as f:
        data = f.read()
    hits = []
    for m in re.finditer(rb"(\d+)\s+0\s+obj\b(.*?)\bendobj\b", data, re.S):
        body = m.group(2)
        if b"AIPrivateData" in body or b"stream" not in body:
            continue
        sm = re.search(rb"stream\r?\n(.*?)\r?\nendstream", body, re.S)
        if not sm:
            continue
        raw = sm.group(1)
        if b"/FlateDecode" in body.split(b"stream")[0]:
            try:
                raw = zlib.decompress(raw)
            except Exception:
                continue
        if b"BT" not in raw or b"Tm" not in raw:
            continue
        lines = raw.decode("latin1", "replace").splitlines()
        for i, ln in enumerate(lines):
            if any(k in ln for k in keywords):
                lo = max(0, i - 2)
                hi = min(len(lines), i + 3)
                hits.append(f"[obj {m.group(1).decode()} L{i}] " + " | ".join(lines[lo:hi]))
    return hits


def analyze_file(ai_path: str, tracking_thresh: float = 250.0, space_thresh: int = 5):
    dec, backend = extract_ai_private(ai_path)
    ate = decode_ate(dec)
    fonts, stories = parse_ate_all(ate)

    over_merged = []
    rotated_90 = []
    distorted_scale = []
    used_fonts = {}

    for st in stories:
        txt = st["text"].rstrip("\r")
        for r in st["runs"]:
            used_fonts[r["font"]] = used_fonts.get(r["font"], 0) + r["len"]
            if abs(r["hScale"] - 100.0) > 0.5 or abs(r["vScale"] - 100.0) > 0.5:
                distorted_scale.append(
                    {"idx": st["story_idx"], "text": txt, "hScale": r["hScale"], "vScale": r["vScale"]}
                )

        if abs(abs(st["angle"]) - 90.0) < 5.0:
            r0 = st["runs"][0] if st["runs"] else {"font": "", "size": 0}
            rotated_90.append(
                {"idx": st["story_idx"], "angle": st["angle"], "anc": st["anc"], "font": r0["font"], "size": r0["size"], "text": txt}
            )

        segs = []
        first_tr = 0
        cpos = 0
        cur = 0
        for r in st["runs"]:
            if abs(r["tracking"]) >= tracking_thresh and (cpos + r["len"]) < len(st["text"]) - 1:
                if first_tr == 0:
                    first_tr = round(r["tracking"])
                end_i = cpos + r["len"] - 1
                segs.append((cur, end_i))
                cur = end_i + 1
            cpos += r["len"]
        if segs:
            segs.append((cur, len(txt) - 1))
        elif re.search(rf" {{{space_thresh},}}", txt):
            last = 0
            for mm in re.finditer(rf" {{{space_thresh},}}", txt):
                if mm.start() > last:
                    segs.append((last, mm.start() - 1))
                last = mm.end()
            if last < len(txt):
                segs.append((last, len(txt) - 1))

        if len(segs) > 1:
            seg_info = []
            for s_i, e_i in segs:
                sub = txt[s_i : e_i + 1]
                while e_i > s_i and sub.endswith(" "):
                    e_i -= 1
                    sub = txt[s_i : e_i + 1]
                if not sub.strip():
                    continue
                seg_info.append({"text": sub, "offset": st["advs"][s_i] if s_i < len(st["advs"]) else None})
            if len(seg_info) > 1:
                over_merged.append(
                    {
                        "idx": st["story_idx"],
                        "text": txt,
                        "firstTr": first_tr,
                        "angle": st["angle"],
                        "just": st["just"],
                        "segs": seg_info,
                    }
                )

    return {
        "file": os.path.basename(ai_path),
        "backend": backend,
        "story_count": len(stories),
        "fonts_used": used_fonts,
        "over_merged": over_merged,
        "rotated_90": rotated_90,
        "distorted_scale": distorted_scale,
    }


def main():
    ap = argparse.ArgumentParser(description="Cross-platform read-only audit of native Adobe Illustrator (.ai) files.")
    ap.add_argument("--dir", help="Directory containing .ai files")
    ap.add_argument("--files", nargs="*", help="Specific .ai file paths")
    ap.add_argument("--out", help="Optional JSON output path")
    ap.add_argument("--pdf-grep", nargs="*", help="Optional keywords to inspect in rendered PDF Tm streams")
    ap.add_argument("--tracking-thresh", type=float, default=250.0)
    ap.add_argument("--space-thresh", type=int, default=5)
    args = ap.parse_args()

    targets = list(args.files or [])
    if args.dir:
        targets.extend(sorted(glob.glob(os.path.join(args.dir, "*.ai"))))
    if not targets:
        ap.error("Provide --dir or --files")

    results = {}
    for p in targets:
        res = analyze_file(p, args.tracking_thresh, args.space_thresh)
        results[res["file"]] = res
        non_arial = [f for f in res["fonts_used"] if not f.startswith("Arial")]
        print(
            f"{res['file']:16s}: stories={res['story_count']:4d} | over_merged={len(res['over_merged']):2d} "
            f"| vert90={len(res['rotated_90']):2d} | distorted={len(res['distorted_scale']):2d} "
            f"| non_Arial={non_arial} ({res['backend']})"
        )
        for m in res["over_merged"]:
            print(
                f"   [SPLIT ang={m['angle']:5.1f} tr={m['firstTr']:5d} just={m['just']}] "
                f"{m['text']!r} -> {[(s['text'], s['offset']) for s in m['segs']]}"
            )
        if args.pdf_grep:
            for hit in inspect_pdf_tm(p, args.pdf_grep):
                print("   [PDF Tm]", hit)

    if args.out:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        with open(args.out, "w", encoding="utf-8") as fp:
            json.dump(results, fp, ensure_ascii=False, indent=2)
        print("Wrote JSON:", args.out)


if __name__ == "__main__":
    main()
