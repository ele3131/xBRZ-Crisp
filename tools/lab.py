#!/usr/bin/env python3
"""Unified local research, debugging, verification, and benchmarking CLI for xBRZ Crisp.

Auto-enforces LP_NATIVE_VECTOR_WIDTH=128 for Mesa llvmpipe, auto-discovers up to 55
scenes (docs/img + tools/assets/micro + ~/.cache/xbrz-crisp/suite50 via XBRZ_SUITE_DIR),
and shares a two-tier content-addressed cache under build/cache/:
  - build/cache/passes/<H_k>/<sid>.npy  (1x RGBA8 per-pass outputs, prefix-hashed)
  - build/cache/<sha12>/<sid>.png       (6x RGB final renders)

Subcommands:
    python3 tools/lab.py quick [--ref HEAD] [--top 15] [--scene SUB] [--cards OUT.png]
    python3 tools/lab.py diff [--ref HEAD] [--top 15] [--workers 1] [--cards OUT.png]
    python3 tools/lab.py check [--ref HEAD] [--full] [--workers 1]
    python3 tools/lab.py trace <scene> <x> <y> | <x1,y1> [x2,y2 ...] | --diff-only [--ref REF]
    python3 tools/lab.py bisect <scene> <x> <y> [--ref HEAD] [--radius 2]
    python3 tools/lab.py bench [--ref HEAD] [--iters 7] [--profiles 300,100]
    python3 tools/lab.py studio [--ref HEAD] [--preset desktop|compact|full] [--out PATH]
    python3 tools/lab.py cache-gc [--keep 6]
"""
import argparse
import concurrent.futures
import glob
import hashlib
import importlib.util
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

os.environ.setdefault("LP_NATIVE_VECTOR_WIDTH", "128")

TOOLS_DIR = Path(__file__).resolve().parent
REPO_ROOT = TOOLS_DIR.parent
SRC_DIR = TOOLS_DIR / "src"
CACHE_ROOT = REPO_ROOT / "build" / "cache"
PASS_CACHE_ROOT = CACHE_ROOT / "passes"
DEFAULT_SUITE_DIR = Path(os.environ.get("XBRZ_SUITE_DIR", str(Path.home() / ".cache" / "xbrz-crisp" / "suite50")))

sys.path.insert(0, str(TOOLS_DIR))
import numpy as np
from PIL import Image, ImageDraw
from verify import HeadlessGLES

PASSES = ("point", "pass0", "resolve", "match", "pass1")
SHADER_REL_PATHS = [f"shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-{p}.glsl" for p in PASSES]

# Rec. 2020 YCbCr weights matching tools/src/color.inc
LUMA_W = np.array([0.2627, 0.6780, 0.0593], dtype=np.float64)
SCALE_B = 0.5 / (1.0 - 0.0593)
SCALE_R = 0.5 / (1.0 - 0.2627)


def rgb_to_ycbcr(rgb: tuple[int, int, int]) -> tuple[float, float, float]:
    r, g, b = rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0
    y = r * LUMA_W[0] + g * LUMA_W[1] + b * LUMA_W[2]
    return y, SCALE_B * (b - y), SCALE_R * (r - y)


def maybe_build_shaders(no_build: bool = False) -> list[str]:
    """Regenerate shaders/ in-process when tools/src/*.inc or tools/build-shaders.py is newer."""
    if no_build:
        return []
    gen_paths = [REPO_ROOT / rel for rel in SHADER_REL_PATHS]
    stale = any(not p.is_file() for p in gen_paths)
    if not stale:
        min_gen = min(p.stat().st_mtime for p in gen_paths)
        src_paths = list(SRC_DIR.glob("*.inc")) + [TOOLS_DIR / "build-shaders.py"]
        max_src = max((p.stat().st_mtime for p in src_paths if p.is_file()), default=0.0)
        stale = max_src > min_gen
    if not stale:
        return []
    spec = importlib.util.spec_from_file_location("xbrz_build_shaders", TOOLS_DIR / "build-shaders.py")
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    changed = mod.build_all(quiet=True)
    if changed:
        print(f"[lab build] Regenerated {len(changed)} changed shader files.")
    return changed


def discover_scenes(extra_dir: str | None = None, docs_only: bool = False) -> dict[str, Path]:
    scenes: dict[str, Path] = {}
    for p in sorted(glob.glob(str(REPO_ROOT / "docs/img/*-original.png"))):
        scenes["docs_" + Path(p).name.replace("-original.png", "")] = Path(p)
    if docs_only:
        return scenes
    for p in sorted(glob.glob(str(REPO_ROOT / "tools/assets/micro/*-original.png"))):
        scenes["micro_" + Path(p).name.replace("-original.png", "")] = Path(p)
    ed = Path(extra_dir) if extra_dir else DEFAULT_SUITE_DIR
    if ed.is_dir():
        for p in sorted(glob.glob(str(ed / "*.png"))):
            scenes["s50_" + Path(p).stem] = Path(p)
    return scenes


def resolve_scene(scenes: dict[str, Path], query: str) -> tuple[str, Path]:
    if query in scenes:
        return query, scenes[query]
    matches = [(k, v) for k, v in scenes.items() if query in k]
    if len(matches) == 1:
        return matches[0]
    if not matches:
        sys.exit(f"Scene not found: {query!r}. Available ({len(scenes)}): {', '.join(sorted(scenes)[:10])} ...")
    sys.exit(f"Ambiguous scene {query!r}: matches {[m[0] for m in matches[:8]]}")


def get_shader_sources(ref: str | None) -> list[str]:
    if ref is None:
        return [(REPO_ROOT / rel).read_text(encoding="utf-8") for rel in SHADER_REL_PATHS]
    return [
        subprocess.check_output(["git", "show", f"{ref}:{rel}"], cwd=str(REPO_ROOT)).decode("utf-8")
        for rel in SHADER_REL_PATHS
    ]


def sources_hash(sources: list[str], salt: str = "crisp20") -> str:
    h = hashlib.sha256(salt.encode("utf-8"))
    for s in sources:
        h.update(b"\0")
        h.update(s.encode("utf-8"))
    return h.hexdigest()[:12]


def prefix_hashes(sources: list[str], salt: str = "crisp20") -> list[str]:
    """Return cumulative 12-hex hashes [H_0..H_3] for intermediate passes point..match."""
    return [sources_hash(sources[: k + 1], f"{salt}_p{k}") for k in range(len(sources) - 1)]


def _atomic_save_npy(dst: Path, arr: np.ndarray) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_name(f".{dst.stem}.{os.getpid()}.tmp.npy")
    np.save(tmp, arr)
    tmp.replace(dst)


def _atomic_save_png(dst: Path, rgb: np.ndarray) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_name(f".{dst.stem}.{os.getpid()}.tmp.png")
    Image.fromarray(rgb, "RGB").save(tmp, compress_level=1)
    tmp.replace(dst)


def _link_or_copy(src: Path, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    if dst.is_file():
        return
    try:
        os.link(src, dst)
    except OSError:
        tmp = dst.with_name(f".{dst.stem}.{os.getpid()}.tmp.png")
        shutil.copy2(src, tmp)
        tmp.replace(dst)


def ensure_cached_passes(
    ref: str | None,
    scenes: dict[str, Path],
    cache_root: Path = CACHE_ROOT,
    salt: str = "crisp20",
    srcs: list[str] | None = None,
) -> tuple[list[str], list[Path], list[str]]:
    """Ensure 1x RGBA8 .npy outputs for passes 0..3 exist in cache_root/passes/<H_k>/<sid>.npy.

    Only compiles and executes passes from the earliest missing pass onward (e.g. only `match`
    when match.inc changes). Zero EGL initialization on full cache hit.
    """
    if srcs is None:
        srcs = get_shader_sources(ref)
    n_inter = len(srcs) - 1
    hashes = prefix_hashes(srcs, salt)
    pdirs = [cache_root / "passes" / hk for hk in hashes]
    for d in pdirs:
        d.mkdir(parents=True, exist_ok=True)
        d.touch()

    # Determine earliest missing pass for each scene
    missing: list[tuple[str, Path, int]] = []
    for sid, sp in sorted(scenes.items()):
        first_miss = None
        for k in range(n_inter):
            if not (pdirs[k] / f"{sid}.npy").is_file():
                first_miss = k
                break
        if first_miss is not None:
            missing.append((sid, sp, first_miss))

    if not missing:
        return hashes, pdirs, srcs

    min_start = min(m[2] for m in missing)
    gles = HeadlessGLES()
    progs: list[int | None] = [None] * len(srcs)
    try:
        with tempfile.TemporaryDirectory(prefix="xbrz_lab_pass_") as td:
            for k in range(min_start, n_inter):
                fp = Path(td) / f"pass_{k}.glsl"
                fp.write_text(srcs[k], encoding="utf-8")
                progs[k] = gles.compile_program(str(fp), "#version 300 es", True)

        for sid, sp, start_p in missing:
            cached: dict[int, np.ndarray] = {}
            in_rgba = None
            if start_p == 0:
                in_rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
            else:
                for k in range(start_p):
                    cached[k] = np.load(pdirs[k] / f"{sid}.npy")
            _, outs = gles.render_pipeline_partial(
                progs, in_rgba, scale=6,
                start_pass=start_p, cached_passes=cached if start_p > 0 else None,
                run_pass1=False, return_passes=True,
            )
            for k in range(start_p, n_inter):
                _atomic_save_npy(pdirs[k] / f"{sid}.npy", outs[k])
    finally:
        for p in progs:
            if p is not None:
                gles.delete_program(p)
        gles.close()

    return hashes, pdirs, srcs


def _render_pass1_worker(args: tuple) -> list[tuple[str, str]]:
    """Worker process: compiles ONLY pass1 and renders 6x PNGs from cached point + match .npy files."""
    pass1_path, cache_dir, p0_dir, p3_dir, sids, lp_threads = args
    os.environ["LP_NATIVE_VECTOR_WIDTH"] = "128"
    if lp_threads is not None:
        os.environ["LP_NUM_THREADS"] = str(lp_threads)
    gles = HeadlessGLES()
    p4 = gles.compile_program(pass1_path, "#version 300 es", True)
    progs: list[int | None] = [None, None, None, None, p4]
    out = []
    try:
        cdir = Path(cache_dir)
        cdir.mkdir(parents=True, exist_ok=True)
        p0p, p3p = Path(p0_dir), Path(p3_dir)
        for sid in sids:
            dst = cdir / f"{sid}.png"
            if not dst.is_file():
                cached = {0: np.load(p0p / f"{sid}.npy"), 3: np.load(p3p / f"{sid}.npy")}
                rgb = gles.render_pipeline_partial(
                    progs, None, scale=6, start_pass=4, cached_passes=cached, run_pass1=True, return_passes=False,
                )
                _atomic_save_png(dst, rgb)
            out.append((sid, str(dst)))
    finally:
        gles.delete_program(p4)
        gles.close()
    return out


def ensure_cached_renders(
    ref: str | None,
    scenes: dict[str, Path],
    workers: int = 1,
    cache_root: Path = CACHE_ROOT,
    srcs: list[str] | None = None,
    pdirs: list[Path] | None = None,
    ref_link: tuple[list[str], list[Path], Path] | None = None,
) -> tuple[str, Path]:
    """Ensure 6x RGB PNGs exist in cache_root/<sha12>/<sid>.png using the 1x pass cache."""
    if srcs is None:
        srcs = get_shader_sources(ref)
    h = sources_hash(srcs, "crisp20")
    cdir = cache_root / h
    cdir.mkdir(parents=True, exist_ok=True)
    cdir.touch()
    missing_sids = [sid for sid in sorted(scenes.keys()) if not (cdir / f"{sid}.png").is_file()]
    if not missing_sids:
        return h, cdir

    if pdirs is None:
        missing_map = {sid: scenes[sid] for sid in missing_sids}
        _, pdirs, srcs = ensure_cached_passes(ref, missing_map, cache_root=cache_root, srcs=srcs)

    # Hardlink unchanged 6x PNGs from ref when pass1 source + (point, match) 1x outputs match
    if ref_link is not None:
        ref_srcs, ref_pdirs, ref_cdir = ref_link
        if srcs[-1] == ref_srcs[-1]:
            still_missing = []
            same_p0 = (pdirs[0] == ref_pdirs[0])
            same_p3 = (pdirs[-1] == ref_pdirs[-1])
            for sid in missing_sids:
                ref_png = ref_cdir / f"{sid}.png"
                if not ref_png.is_file():
                    still_missing.append(sid)
                    continue
                ok_p0 = same_p0 or np.array_equal(np.load(pdirs[0] / f"{sid}.npy"), np.load(ref_pdirs[0] / f"{sid}.npy"))
                ok_p3 = same_p3 or np.array_equal(np.load(pdirs[-1] / f"{sid}.npy"), np.load(ref_pdirs[-1] / f"{sid}.npy"))
                if ok_p0 and ok_p3:
                    _link_or_copy(ref_png, cdir / f"{sid}.png")
                else:
                    still_missing.append(sid)
            missing_sids = still_missing

    if not missing_sids:
        return h, cdir

    with tempfile.TemporaryDirectory(prefix="xbrz_lab_p1_") as td:
        p1_fp = Path(td) / "pass_4.glsl"
        p1_fp.write_text(srcs[-1], encoding="utf-8")
        w = max(1, min(workers, len(missing_sids)))
        if w == 1:
            _render_pass1_worker((str(p1_fp), str(cdir), str(pdirs[0]), str(pdirs[-1]), missing_sids, None))
        else:
            chunks = [missing_sids[i::w] for i in range(w)]
            with concurrent.futures.ProcessPoolExecutor(max_workers=w) as ex:
                list(ex.map(
                    _render_pass1_worker,
                    [(str(p1_fp), str(cdir), str(pdirs[0]), str(pdirs[-1]), c, 1) for c in chunks],
                ))
    return h, cdir


def decode_word(val: int, pass_name: str) -> str:
    if val == 0:
        return "0"
    if pass_name == "point":
        # 4 corners packed 2 bits each: x=bits6..7, y=bits4..5, w=bits2..3, z=bits0..1
        b = [val >> 6, (val >> 4) & 3, val & 3, (val >> 2) & 3]
        return f"pts=({b[0]},{b[1]},{b[2]},{b[3]})"
    bl = val & 3
    flags = []
    if pass_name == "pass0":
        bl_names = {0: "NONE", 1: "NORM", 2: "DOM", 3: "WEAK"}
    else:
        bl_names = {0: "NONE", 1: "NORM", 2: "THIN", 3: "SMALL"}
    flags.append(bl_names[bl])
    if val & 4:
        flags.append("LINE")
    if val & 8:
        flags.append("SEC")
    sh, st = bool(val & 16), bool(val & 64)
    b5, b7 = bool(val & 32), bool(val & 128)
    if sh:
        flags.append("SH")
    if st:
        flags.append("ST")
    if pass_name == "pass0":
        if b5:
            flags.append("TONE")
        if b7:
            flags.append("BLK")
    elif pass_name == "resolve":
        if b5:
            flags.append("LONG3")
        if b7:
            flags.append("LONG4")
    else:  # match
        if (sh or st) and b5 and b7:
            flags.append("ARC21")
        elif (not sh and not st) and b5 and not b7:
            flags.append("ARC45")
        else:
            if b5:
                flags.append("LONG3")
            if b7:
                flags.append("LONG4")
    return f"{val:3d}[{'|'.join(flags)}]"


def _cluster_coords(xs: np.ndarray, ys: np.ndarray, max_spots: int = 6, min_manhattan: int = 8) -> list[tuple[int, int]]:
    spots: list[tuple[int, int]] = []
    for x, y in zip(xs.tolist(), ys.tolist()):
        if all(abs(x - sx) + abs(y - sy) >= min_manhattan for sx, sy in spots):
            spots.append((int(x), int(y)))
            if len(spots) >= max_spots:
                break
    return spots


def _run_diff(args: argparse.Namespace, show_spots: bool = False) -> None:
    maybe_build_shaders(no_build=args.no_build)
    scenes = discover_scenes(args.extra_dir)
    if args.scene:
        scenes = {k: v for k, v in scenes.items() if args.scene in k}
        if not scenes:
            sys.exit(f"No scenes matching {args.scene!r}")
    t0 = time.perf_counter()

    ref_hashes, ref_pdirs, ref_srcs = ensure_cached_passes(args.ref, scenes)
    cur_hashes, cur_pdirs, cur_srcs = ensure_cached_passes(None, scenes)
    h_ref = sources_hash(ref_srcs, "crisp20")
    h_cur = sources_hash(cur_srcs, "crisp20")
    dir_ref = CACHE_ROOT / h_ref
    dir_cur = CACHE_ROOT / h_cur
    dir_ref.mkdir(parents=True, exist_ok=True)
    dir_cur.mkdir(parents=True, exist_ok=True)

    pass1_same = (ref_srcs[-1] == cur_srcs[-1])
    if pass1_same:
        # 1x pre-filter across all scenes (~4 ms): only changed scenes need 6x pass1 rendering!
        same_p0 = (ref_hashes[0] == cur_hashes[0])
        same_p3 = (ref_hashes[3] == cur_hashes[3])
        changed_sids: list[str] = []
        for sid in sorted(scenes.keys()):
            if same_p0 and same_p3:
                is_diff = False
            else:
                d0 = (not same_p0) and (not np.array_equal(np.load(ref_pdirs[0] / f"{sid}.npy"), np.load(cur_pdirs[0] / f"{sid}.npy")))
                d3 = (not same_p3) and (not np.array_equal(np.load(ref_pdirs[3] / f"{sid}.npy"), np.load(cur_pdirs[3] / f"{sid}.npy")))
                is_diff = d0 or d3
            if is_diff:
                changed_sids.append(sid)
            else:
                # Hardlink already-existing 6x PNGs so cur cache stays warm for Studio
                r_png = dir_ref / f"{sid}.png"
                c_png = dir_cur / f"{sid}.png"
                if r_png.is_file() and not c_png.is_file():
                    _link_or_copy(r_png, c_png)
                elif c_png.is_file() and not r_png.is_file():
                    _link_or_copy(c_png, r_png)
        check_scenes = {sid: scenes[sid] for sid in changed_sids}
    else:
        check_scenes = scenes

    only_1x = bool(getattr(args, "only_1x", False)) and pass1_same and not args.cards
    if only_1x:
        rows_1x = []
        total_tiles = 0
        for sid in sorted(check_scenes.keys()):
            d1 = np.any(np.load(ref_pdirs[3] / f"{sid}.npy") != np.load(cur_pdirs[3] / f"{sid}.npy"), axis=2)
            if ref_hashes[0] != cur_hashes[0]:
                d1 |= np.any(np.load(ref_pdirs[0] / f"{sid}.npy") != np.load(cur_pdirs[0] / f"{sid}.npy"), axis=2)
            tiles = int(d1.sum())
            if tiles > 0:
                ys, xs = np.where(d1)
                spots = _cluster_coords(xs, ys, max_spots=5) if show_spots else []
                rows_1x.append((tiles, sid, spots))
                total_tiles += tiles
        rows_1x.sort(key=lambda r: (-r[0], r[1]))
        dt = time.perf_counter() - t0
        tag = "lab quick --1x" if show_spots else "lab diff --1x"
        print(f"[{tag}] ref={args.ref}({h_ref}) -> work({h_cur}) | {len(rows_1x)}/{len(scenes)} scenes changed | {total_tiles} 1x tiles in {dt:.2f}s")
        for tiles, sid, spots in rows_1x[: args.top]:
            spot_str = (" | spots: " + " ".join(f"{x},{y}" for x, y in spots)) if spots else ""
            print(f"  {sid:26s} | {tiles:5d} 1x tiles{spot_str}")
        return

    if check_scenes:
        ensure_cached_renders(args.ref, check_scenes, workers=args.workers, srcs=ref_srcs, pdirs=ref_pdirs)
        ensure_cached_renders(
            None, check_scenes, workers=args.workers, srcs=cur_srcs, pdirs=cur_pdirs,
            ref_link=(ref_srcs, ref_pdirs, dir_ref),
        )

    def _diff_one(item: tuple[str, Path]):
        sid, sp = item
        ref = np.array(Image.open(dir_ref / f"{sid}.png").convert("RGB"), dtype=np.uint8)
        cur = np.array(Image.open(dir_cur / f"{sid}.png").convert("RGB"), dtype=np.uint8)
        diff = np.abs(cur.astype(np.int16) - ref.astype(np.int16))
        dmask = np.any(diff > args.tol, axis=2)
        dpx = int(dmask.sum())
        if dpx == 0:
            return None
        h1, w1 = ref.shape[0] // 6, ref.shape[1] // 6
        d1 = dmask.reshape(h1, 6, w1, 6).any(axis=(1, 3))
        tiles = int(d1.sum())
        max_d = int(diff.max())
        ys, xs = np.where(d1)
        spots = _cluster_coords(xs, ys, max_spots=5) if show_spots else []
        return (dpx, tiles, max_d, sid, sp, ref if args.cards else None, cur if args.cards else None, dmask if args.cards else None, spots)

    rows = []
    total_px = 0
    items_chk = sorted(check_scenes.items())
    n_io = min(4, max(1, os.cpu_count() or 2), max(1, len(items_chk)))
    if n_io > 1 and len(items_chk) > 1:
        with concurrent.futures.ThreadPoolExecutor(max_workers=n_io) as ex:
            results = list(ex.map(_diff_one, items_chk))
    else:
        results = [_diff_one(it) for it in items_chk]
    for r in results:
        if r is not None:
            rows.append(r)
            total_px += r[0]

    rows.sort(key=lambda r: (-r[0], r[3]))
    dt = time.perf_counter() - t0
    tag = "lab quick" if show_spots else "lab diff"
    print(f"[{tag}] ref={args.ref}({h_ref}) -> work({h_cur}) | {len(rows)}/{len(scenes)} scenes changed | {total_px} px (tol={args.tol}) in {dt:.2f}s")
    for dpx, tiles, max_d, sid, *_rest, spots in rows[: args.top]:
        spot_str = (" | spots: " + " ".join(f"{x},{y}" for x, y in spots)) if spots else ""
        print(f"  {sid:26s} | {dpx:6d} px ({tiles:4d} 1x tiles) | max_abs={max_d:3d}{spot_str}")

    if args.cards and rows:
        save_hotspot_cards(rows[: args.cards_n], Path(args.cards))


def cmd_diff(args: argparse.Namespace) -> None:
    _run_diff(args, show_spots=False)


def cmd_quick(args: argparse.Namespace) -> None:
    _run_diff(args, show_spots=True)


def save_hotspot_cards(rows: list, out_path: Path) -> None:
    """Save a 4-panel contact sheet (Orig 1x | Ref | Work | Diff) for top diff hotspots."""
    tile_w, tile_h = 192, 192  # 32x32 1x crop at 6x
    pad, hdr = 10, 26
    card_w = 4 * tile_w + 5 * pad
    card_h = hdr + tile_h + pad
    canvas = Image.new("RGB", (card_w, len(rows) * card_h + pad), (18, 22, 28))
    draw = ImageDraw.Draw(canvas)
    for idx, row in enumerate(rows):
        dpx, tiles, max_d, sid, sp, ref, cur, dmask = row[:8]
        orig = np.array(Image.open(sp).convert("RGB"), dtype=np.uint8)
        h1, w1 = orig.shape[:2]
        d1 = dmask.reshape(h1, 6, w1, 6).any(axis=(1, 3))
        ys, xs = np.where(d1)
        cx, cy = int(np.median(xs)), int(np.median(ys))
        cw, ch = min(32, w1), min(32, h1)
        x0 = max(0, min(w1 - cw, cx - cw // 2))
        y0 = max(0, min(h1 - ch, cy - ch // 2))
        x1, y1 = x0 + cw, y0 + ch
        oc = Image.fromarray(orig[y0:y1, x0:x1]).resize((cw * 6, ch * 6), Image.Resampling.NEAREST)
        rc = Image.fromarray(ref[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6])
        nc = Image.fromarray(cur[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6])
        dm = dmask[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
        vis = (cur[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6].astype(np.float32) * 0.35).astype(np.uint8)
        vis[dm] = np.array([255, 64, 180], dtype=np.uint8)
        dc = Image.fromarray(vis)

        y_top = pad + idx * card_h
        draw.text((pad, y_top + 4), f"#{idx+1} {sid} ({x0},{y0})..({x1},{y1}) | {dpx} px ({tiles} tiles) | Orig | Ref | Work | Diff", fill=(230, 238, 245))
        for j, im in enumerate((oc, rc, nc, dc)):
            canvas.paste(im.resize((tile_w, tile_h), Image.Resampling.NEAREST), (pad + j * (tile_w + pad), y_top + hdr))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)
    print(f"[lab diff] Wrote hotspot cards -> {out_path}")


def _d4_worker(args: tuple) -> tuple[dict[str, list], int]:
    shader_paths, items, lp_threads = args
    os.environ["LP_NATIVE_VECTOR_WIDTH"] = "128"
    if lp_threads is not None:
        os.environ["LP_NUM_THREADS"] = str(lp_threads)
    gles = HeadlessGLES()
    progs = [gles.compile_program(p, "#version 300 es", True) for p in shader_paths]
    fails: dict[str, list] = {"rot90": [], "rot180": [], "rot270": [], "flipH": []}
    max_d4 = 0
    try:
        for sid, sp in items:
            rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
            base = gles.render_pipeline(progs, rgba, scale=6)
            for name, fn, inv in (
                ("rot90",  lambda a: np.ascontiguousarray(np.rot90(a, 1)), lambda a: np.rot90(a, 3)),
                ("rot180", lambda a: np.ascontiguousarray(np.rot90(a, 2)), lambda a: np.rot90(a, 2)),
                ("rot270", lambda a: np.ascontiguousarray(np.rot90(a, 3)), lambda a: np.rot90(a, 1)),
                ("flipH",  lambda a: np.ascontiguousarray(np.fliplr(a)),   lambda a: np.fliplr(a)),
            ):
                got = inv(gles.render_pipeline(progs, fn(rgba), scale=6))
                d = int(np.max(np.abs(got.astype(np.int16) - base.astype(np.int16))))
                max_d4 = max(max_d4, d)
                if d > 1:
                    fails[name].append((sid, d))
    finally:
        for p in progs:
            gles.delete_program(p)
        gles.close()
    return fails, max_d4


def cmd_check(args: argparse.Namespace) -> None:
    maybe_build_shaders(no_build=args.no_build)
    t0 = time.perf_counter()
    scenes = discover_scenes(args.extra_dir, docs_only=not args.full)
    docs_scenes = {k: v for k, v in scenes.items() if k.startswith("docs_")}
    sh_paths = [str(REPO_ROOT / rel) for rel in SHADER_REL_PATHS]

    # 1. ES 1.00 vs ES 3.00 parity on docs scenes
    gles = HeadlessGLES()
    progs300 = [gles.compile_program(p, "#version 300 es", True) for p in sh_paths]
    progs100 = [gles.compile_program(p, "#version 100", True) for p in sh_paths]
    max_es = 0
    es_bad = []
    for sid, sp in sorted(docs_scenes.items()):
        rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
        o3 = gles.render_pipeline(progs300, rgba, scale=6)
        o1 = gles.render_pipeline(progs100, rgba, scale=6)
        d = int(np.max(np.abs(o3.astype(np.int16) - o1.astype(np.int16))))
        max_es = max(max_es, d)
        if d > 1:
            es_bad.append((sid, d))
    for p in progs100:
        gles.delete_program(p)

    # 2. Plain 4-pass vs --ref on docs scenes (instant skip when generated plain GLSL is byte-identical)
    plain_diff = 0
    plain_note = ""
    with tempfile.TemporaryDirectory(prefix="xbrz_lab_mp_") as td:
        mp_cur = Path(td) / "cur"
        mp_ref = Path(td) / "ref"
        subprocess.check_call([sys.executable, str(TOOLS_DIR / "make-multipass.py"), str(mp_cur)], stdout=subprocess.DEVNULL)
        tar_p = Path(td) / "ref.tar"
        with open(tar_p, "wb") as tf:
            subprocess.check_call(["git", "archive", args.ref], cwd=str(REPO_ROOT), stdout=tf)
        mp_ref.mkdir()
        subprocess.check_call(["tar", "-xf", str(tar_p), "-C", str(mp_ref)])
        subprocess.check_call([sys.executable, str(mp_ref / "tools" / "make-multipass.py"), str(mp_ref / "out")], cwd=str(mp_ref), stdout=subprocess.DEVNULL)
        c_dir = mp_cur / "glsl-shaders" / "xbrz" / "shaders" / "xbrz-freescale-multipass"
        r_dir = mp_ref / "out" / "glsl-shaders" / "xbrz" / "shaders" / "xbrz-freescale-multipass"
        mp_passes = ("point", "pass0", "resolve", "pass1")
        same_plain = all(
            (c_dir / f"xbrz-freescale-{p}.glsl").read_bytes() == (r_dir / f"xbrz-freescale-{p}.glsl").read_bytes()
            for p in mp_passes
        )
        if same_plain:
            plain_note = " (byte-identical shaders)"
        else:
            p_cur = [gles.compile_program(str(c_dir / f"xbrz-freescale-{p}.glsl"), "#version 300 es", False) for p in mp_passes]
            p_ref = [gles.compile_program(str(r_dir / f"xbrz-freescale-{p}.glsl"), "#version 300 es", False) for p in mp_passes]
            for sid, sp in sorted(docs_scenes.items()):
                rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
                a = gles.render_pipeline(p_cur, rgba, scale=6)
                b = gles.render_pipeline(p_ref, rgba, scale=6)
                if int(np.max(np.abs(a.astype(np.int16) - b.astype(np.int16)))) > 0:
                    plain_diff += 1
            for p in p_cur + p_ref:
                gles.delete_program(p)

    # 3. Full D4 across selected scenes (reuse already-JITed progs300 when workers == 1!)
    items = [(k, str(v)) for k, v in sorted(scenes.items())]
    w = max(1, min(args.workers, len(items)))
    fails_all: dict[str, list] = {"rot90": [], "rot180": [], "rot270": [], "flipH": []}
    max_d4 = 0
    if w == 1:
        try:
            for sid, sp in items:
                rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
                base = gles.render_pipeline(progs300, rgba, scale=6)
                for name, fn, inv in (
                    ("rot90",  lambda a: np.ascontiguousarray(np.rot90(a, 1)), lambda a: np.rot90(a, 3)),
                    ("rot180", lambda a: np.ascontiguousarray(np.rot90(a, 2)), lambda a: np.rot90(a, 2)),
                    ("rot270", lambda a: np.ascontiguousarray(np.rot90(a, 3)), lambda a: np.rot90(a, 1)),
                    ("flipH",  lambda a: np.ascontiguousarray(np.fliplr(a)),   lambda a: np.fliplr(a)),
                ):
                    got = inv(gles.render_pipeline(progs300, fn(rgba), scale=6))
                    d = int(np.max(np.abs(got.astype(np.int16) - base.astype(np.int16))))
                    max_d4 = max(max_d4, d)
                    if d > 1:
                        fails_all[name].append((sid, d))
        finally:
            for p in progs300:
                gles.delete_program(p)
            gles.close()
    else:
        for p in progs300:
            gles.delete_program(p)
        gles.close()
        chunks = [items[i::w] for i in range(w)]
        with concurrent.futures.ProcessPoolExecutor(max_workers=w) as ex:
            for fl, md in ex.map(_d4_worker, [(sh_paths, c, 1) for c in chunks]):
                max_d4 = max(max_d4, md)
                for k in fails_all:
                    fails_all[k].extend(fl[k])

    dt = time.perf_counter() - t0
    print(f"[lab check] ES 1.00 vs ES 3.00 ({len(docs_scenes)} docs): max_abs={max_es}, failures={len(es_bad)} {es_bad}")
    print(f"[lab check] Plain 4-pass vs {args.ref} ({len(docs_scenes)} docs): {plain_diff}/{len(docs_scenes)} changed{plain_note}")
    print(
        f"[lab check] Full D4 ({len(scenes)} scenes): "
        f"rot90={len(fails_all['rot90'])}, rot180={len(fails_all['rot180'])}, "
        f"rot270={len(fails_all['rot270'])}, flipH={len(fails_all['flipH'])}, max_abs={max_d4} (total {dt:.1f}s)"
    )
    if es_bad or plain_diff > 0 or any(fails_all.values()):
        for k, v in fails_all.items():
            if v:
                print(f"   D4 {k} failures:", v[:10])
        sys.exit(1)


def _load_scene_passes(ref: str | None, sid: str, sp: Path) -> list[np.ndarray]:
    """Load 1x RGBA8 arrays for passes 0..3 from pass cache (rendering only missing passes)."""
    _, pdirs, _ = ensure_cached_passes(ref, {sid: sp})
    return [np.load(d / f"{sid}.npy") for d in pdirs]


def _parse_trace_coords(raw_coords: list[str]) -> list[tuple[int, int]]:
    if not raw_coords:
        return []
    if len(raw_coords) == 2 and "," not in raw_coords[0] and "," not in raw_coords[1] and ":" not in raw_coords[0]:
        return [(int(raw_coords[0]), int(raw_coords[1]))]
    pts: list[tuple[int, int]] = []
    for tok in raw_coords:
        sep = "," if "," in tok else (":" if ":" in tok else None)
        if sep is None:
            sys.exit(f"Invalid coordinate {tok!r}. Expected `x y` or `x,y` pairs.")
        xs, ys = tok.split(sep, 1)
        pts.append((int(xs), int(ys)))
    return pts


def cmd_trace(args: argparse.Namespace) -> None:
    maybe_build_shaders(no_build=args.no_build)
    scenes = discover_scenes(args.extra_dir)
    sid, sp = resolve_scene(scenes, args.scene)
    rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
    h, w, _ = rgba.shape

    ref = args.ref
    if args.diff_only and ref is None:
        ref = "HEAD"

    passes_cur = _load_scene_passes(None, sid, sp)
    passes_ref = _load_scene_passes(ref, sid, sp) if ref is not None else None

    if args.diff_only:
        assert passes_ref is not None
        diff_mask = np.any(passes_cur[3] != passes_ref[3], axis=2) | np.any(passes_cur[0] != passes_ref[0], axis=2)
        ys, xs = np.where(diff_mask)
        coords = [(int(x), int(y)) for x, y in zip(xs.tolist(), ys.tolist())][: args.limit]
        if not coords:
            print(f"=== Trace {sid} ({w}x{h}) --diff-only vs {ref}: 0 differing 1x pixels ===")
            return
        print(f"=== Trace {sid} ({w}x{h}) --diff-only vs {ref}: showing {len(coords)}/{int(diff_mask.sum())} differing 1x pixels ===")
    else:
        coords = _parse_trace_coords(args.coords)
        if not coords:
            sys.exit("Provide `x y`, one or more `x,y` pairs, or `--diff-only`.")

    rad = args.radius
    show_grid = (not args.compact) or (len(coords) == 1)
    for cx, cy in coords:
        if not (0 <= cx < w and 0 <= cy < h):
            sys.exit(f"Coordinates ({cx},{cy}) out of bounds for {sid} ({w}x{h})")

        print(f"\n=== Trace {sid} ({w}x{h}) @ ({cx}, {cy}), radius={rad} ===")
        if show_grid:
            print("1x RGB neighborhood (with YCbCr at center):")
            for dy in range(-rad, rad + 1):
                row = []
                for dx in range(-rad, rad + 1):
                    xx, yy = cx + dx, cy + dy
                    if 0 <= xx < w and 0 <= yy < h:
                        r, g, b = int(rgba[yy, xx, 0]), int(rgba[yy, xx, 1]), int(rgba[yy, xx, 2])
                        tag = "*" if (dx == 0 and dy == 0) else " "
                        row.append(f"{tag}#{r:02X}{g:02X}{b:02X}")
                    else:
                        row.append(" -------")
                print(f"  y={cy+dy:3d}: " + " ".join(row))
        r0, g0, b0 = int(rgba[cy, cx, 0]), int(rgba[cy, cx, 1]), int(rgba[cy, cx, 2])
        yc = rgb_to_ycbcr((r0, g0, b0))
        print(f"  Center #{r0:02X}{g0:02X}{b0:02X} YCbCr = ({yc[0]:.3f}, {yc[1]:+.3f}, {yc[2]:+.3f})")

        print("Decision words at center (x=TL, y=TR, z=BR, w=BL):")
        for i, pname in enumerate(("point", "pass0", "resolve", "match")):
            px = passes_cur[i][cy, cx]
            if pname == "point":
                s_cur = decode_word(int(px[3]), pname)
                if passes_ref is not None:
                    s_ref = decode_word(int(passes_ref[i][cy, cx, 3]), pname)
                    mark = "  <-- DIFF" if s_cur != s_ref else ""
                    print(f"  {pname:8s}: work={s_cur:24s} | {ref}={s_ref}{mark}")
                else:
                    print(f"  {pname:8s}: {s_cur}")
            else:
                s_cur = "  ".join(f"{c}={decode_word(int(px[j]), pname)}" for j, c in enumerate("xyzw"))
                if passes_ref is not None:
                    pr = passes_ref[i][cy, cx]
                    s_ref = "  ".join(f"{c}={decode_word(int(pr[j]), pname)}" for j, c in enumerate("xyzw"))
                    mark = "  <-- DIFF" if not np.array_equal(px, pr) else ""
                    print(f"  {pname:8s} [work]: {s_cur}{mark}")
                    if mark:
                        print(f"  {pname:8s} [{ref}]: {s_ref}")
                else:
                    print(f"  {pname:8s}: {s_cur}")


def cmd_bisect(args: argparse.Namespace) -> None:
    maybe_build_shaders(no_build=args.no_build)
    scenes = discover_scenes(args.extra_dir)
    sid, sp = resolve_scene(scenes, args.scene)
    rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
    h, w, _ = rgba.shape
    cx, cy, rad = args.x, args.y, args.radius

    _, pdirs_cur, srcs_cur = ensure_cached_passes(None, {sid: sp})
    _, pdirs_ref, srcs_ref = ensure_cached_passes(args.ref, {sid: sp})
    p_cur = [np.load(d / f"{sid}.npy") for d in pdirs_cur]
    p_ref = [np.load(d / f"{sid}.npy") for d in pdirs_ref]

    _, dir_ref = ensure_cached_renders(args.ref, {sid: sp}, workers=1, srcs=srcs_ref, pdirs=pdirs_ref)
    _, dir_cur = ensure_cached_renders(
        None, {sid: sp}, workers=1, srcs=srcs_cur, pdirs=pdirs_cur,
        ref_link=(srcs_ref, pdirs_ref, dir_ref),
    )
    out_ref = np.array(Image.open(dir_ref / f"{sid}.png").convert("RGB"), dtype=np.uint8)
    out_cur = np.array(Image.open(dir_cur / f"{sid}.png").convert("RGB"), dtype=np.uint8)

    print(f"=== Bisect {sid} @ ({cx},{cy}) radius={rad}: {args.ref} -> working tree ===")
    first_div = None
    for i, pname in enumerate(("point", "pass0", "resolve", "match")):
        diffs = []
        for dy in range(-rad, rad + 1):
            for dx in range(-rad, rad + 1):
                xx, yy = cx + dx, cy + dy
                if 0 <= xx < w and 0 <= yy < h:
                    if pname == "point":
                        a, b = int(p_ref[i][yy, xx, 3]), int(p_cur[i][yy, xx, 3])
                        if a != b:
                            diffs.append((dx, dy, f"{a}->{b}"))
                    else:
                        a, b = p_ref[i][yy, xx], p_cur[i][yy, xx]
                        if not np.array_equal(a, b):
                            ch = [f"{c}:{int(a[j])}->{int(b[j])}" for j, c in enumerate("xyzw") if a[j] != b[j]]
                            diffs.append((dx, dy, ",".join(ch)))
        status = f"DIFF ({len(diffs)} pixels)" if diffs else "IDENTICAL"
        if diffs and first_div is None:
            first_div = pname
        print(f"  pass {i} ({pname:7s}): {status}")
        for dx, dy, desc in diffs[:12]:
            print(f"      ({cx+dx:3d},{cy+dy:3d}) [dx={dx:+d},dy={dy:+d}]: {desc}")

    blk_ref = out_ref[cy * 6 : (cy + 1) * 6, cx * 6 : (cx + 1) * 6]
    blk_cur = out_cur[cy * 6 : (cy + 1) * 6, cx * 6 : (cx + 1) * 6]
    d6 = int(np.any(blk_ref != blk_cur, axis=2).sum())
    if d6 > 0 and first_div is None:
        first_div = "pass1"
    print(f"  pass 4 (pass1  ): {'DIFF (' + str(d6) + '/36 subpixels at center)' if d6 else 'IDENTICAL at center'}")
    print(f"  => First diverging pass: {first_div or 'NONE (identical)'}")


def cmd_bench(args: argparse.Namespace) -> None:
    # CRITICAL: Never benchmark with GALLIVM_PERF=nopt! Restore full LLVM optimization before EGL init.
    os.environ.pop("GALLIVM_PERF", None)
    os.environ["LP_NUM_THREADS"] = "1"
    maybe_build_shaders(no_build=args.no_build)
    scenes = discover_scenes(args.extra_dir)
    bench_ids = ["docs_gs_village", "docs_gs2_battle", "docs_ffta", "docs_dbz_title", "docs_mc_eu", "docs_tales", "s50_md_sonic2", "s50_snes_ff6"]
    active = [(sid, scenes[sid]) for sid in bench_ids if sid in scenes]
    if not active:
        active = sorted(scenes.items())[:6]

    ref_srcs = get_shader_sources(args.ref)
    new_paths = [str(REPO_ROOT / rel) for rel in SHADER_REL_PATHS]

    with tempfile.TemporaryDirectory(prefix="xbrz_bench_") as td:
        ref_paths = []
        for i, src in enumerate(ref_srcs):
            fp = Path(td) / f"ref_{i}.glsl"
            fp.write_text(src, encoding="utf-8")
            ref_paths.append(str(fp))

        for prof in [p.strip() for p in args.profiles.split(",") if p.strip()]:
            hdr = "#version 300 es" if prof == "300" else "#version 100"
            gles = HeadlessGLES()
            try:
                t0 = time.perf_counter()
                ref_progs = [gles.compile_program(p, hdr, True) for p in ref_paths]
                c_ref = (time.perf_counter() - t0) * 1000.0
                t0 = time.perf_counter()
                new_progs = [gles.compile_program(p, hdr, True) for p in new_paths]
                c_new = (time.perf_counter() - t0) * 1000.0

                print(f"\n=== Profile: {hdr} (compile+link: {args.ref}={c_ref:.0f} ms, work={c_new:.0f} ms, 1-worker, full LLVM opt) ===")
                print(f"{'Scene':16s} | {'point':>13s} | {'pass0':>13s} | {'resolve':>13s} | {'match':>13s} | {'pass1':>13s} | {'TOTAL (ms)':>19s}")
                print("-" * 116)
                ref_pp_all, new_pp_all, ref_tot_all, new_tot_all = [], [], [], []
                for sid, sp in active:
                    rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
                    r_pp, r_tot = gles.render_pipeline_timed(ref_progs, rgba, scale=6, warmup=2, iters=args.iters)
                    n_pp, n_tot = gles.render_pipeline_timed(new_progs, rgba, scale=6, warmup=2, iters=args.iters)
                    ref_pp_all.append(r_pp); new_pp_all.append(n_pp)
                    ref_tot_all.append(r_tot); new_tot_all.append(n_tot)
                    cols = [f"{r:4.1f}->{n:4.1f}({(n-r)/r*100:+3.0f}%)" for r, n in zip(r_pp, n_pp)]
                    print(f"{sid:16s} | " + " | ".join(cols) + f" | {r_tot:5.1f}->{n_tot:5.1f} ({(n_tot-r_tot)/r_tot*100:+5.1f}%)")
                m_rpp = [statistics.mean(x[i] for x in ref_pp_all) for i in range(5)]
                m_npp = [statistics.mean(x[i] for x in new_pp_all) for i in range(5)]
                m_rt = statistics.mean(ref_tot_all)
                m_nt = statistics.mean(new_tot_all)
                cols = [f"{r:4.1f}->{n:4.1f}({(n-r)/r*100:+3.0f}%)" for r, n in zip(m_rpp, m_npp)]
                print("-" * 116)
                print(f"{'MEAN':16s} | " + " | ".join(cols) + f" | {m_rt:5.1f}->{m_nt:5.1f} ({(m_nt-m_rt)/m_rt*100:+5.1f}%)")
                for p in ref_progs + new_progs:
                    gles.delete_program(p)
            finally:
                gles.close()


def cmd_studio(args: argparse.Namespace) -> None:
    maybe_build_shaders(no_build=args.no_build)
    cmd = [
        sys.executable,
        str(TOOLS_DIR / "studio" / "build_studio.py"),
        "--baseline-ref", args.ref,
        "--preset", args.preset,
        "--out", args.out,
    ]
    if args.baseline_label:
        cmd += ["--baseline-label", args.baseline_label]
    if args.cand_label:
        cmd += ["--cand-label", args.cand_label]
    if args.title:
        cmd += ["--title", args.title]
    if args.extra_dir:
        cmd += ["--extra-dir", args.extra_dir]
    if args.desktop_budget:
        cmd += ["--desktop-budget", str(args.desktop_budget)]
    if args.fast_webp:
        cmd += ["--fast-webp"]
    if args.scenes_file:
        cmd += ["--scenes-file", args.scenes_file]
    if args.spots_file:
        cmd += ["--spots-file", args.spots_file]
    if args.encoding:
        cmd += ["--encoding", args.encoding]
    subprocess.check_call(cmd, cwd=str(REPO_ROOT))


def cmd_cache_gc(args: argparse.Namespace) -> None:
    if not CACHE_ROOT.is_dir():
        print("[lab cache-gc] Cache directory does not exist.")
        return
    special = {"passes", "webp", "verify"}
    dirs = [d for d in CACHE_ROOT.iterdir() if d.is_dir() and d.name not in special]
    dirs.sort(key=lambda d: d.stat().st_mtime, reverse=True)
    removed = 0
    freed_bytes = 0
    for d in dirs[args.keep :]:
        sz = sum(f.stat().st_size for f in d.rglob("*") if f.is_file())
        shutil.rmtree(d, ignore_errors=True)
        removed += 1
        freed_bytes += sz

    # Also prune old pass-cache directories (keep 4x args.keep prefix hashes)
    p_removed = 0
    if PASS_CACHE_ROOT.is_dir():
        pdirs = [d for d in PASS_CACHE_ROOT.iterdir() if d.is_dir()]
        pdirs.sort(key=lambda d: d.stat().st_mtime, reverse=True)
        for d in pdirs[args.keep * 4 :]:
            sz = sum(f.stat().st_size for f in d.rglob("*") if f.is_file())
            shutil.rmtree(d, ignore_errors=True)
            p_removed += 1
            freed_bytes += sz

    # Cap webp blob cache to 256 MiB by LRU mtime
    w_removed = 0
    webp_dir = CACHE_ROOT / "webp"
    if webp_dir.is_dir():
        wfiles = [f for f in webp_dir.iterdir() if f.is_file()]
        wfiles.sort(key=lambda f: f.stat().st_mtime, reverse=True)
        total_w = 0
        for f in wfiles:
            st = f.stat()
            total_w += st.st_size
            if total_w > 256 * 1024 * 1024:
                f.unlink(missing_ok=True)
                w_removed += 1
                freed_bytes += st.st_size

    print(
        f"[lab cache-gc] Kept {min(len(dirs), args.keep)} render sets; "
        f"removed {removed} render sets, {p_removed} pass dirs, {w_removed} webp blobs "
        f"({freed_bytes / (1024*1024):.1f} MiB freed)."
    )


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--extra-dir", default=None, help="Extra native 1x PNG directory (defaults to ~/.cache/xbrz-crisp/suite50)")
    ap.add_argument("--no-build", action="store_true", help="Skip auto-regenerating shaders/ when tools/src/*.inc changed")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_q = sub.add_parser("quick", help="Auto-build + pass-cached diff + exact (x,y) hotspot coordinates")
    p_q.add_argument("--ref", default="HEAD")
    p_q.add_argument("--top", type=int, default=15)
    p_q.add_argument("--tol", type=int, default=0, help="Per-channel tolerance (default: 0 bit-exact)")
    p_q.add_argument("--workers", type=int, default=1)
    p_q.add_argument("--scene", default=None, help="Filter scenes containing substring")
    p_q.add_argument("--1x", dest="only_1x", action="store_true", help="Report 1x decision-word tiles & spots only (skips 6x pass1/PNG completely)")
    p_q.add_argument("--cards", default=None, help="Optional PNG path to save top hotspot 4-panel contact sheet")
    p_q.add_argument("--cards-n", type=int, default=8)
    p_q.set_defaults(func=cmd_quick)

    p_diff = sub.add_parser("diff", help="Cached pixel diff across all scenes vs git ref")
    p_diff.add_argument("--ref", default="HEAD")
    p_diff.add_argument("--top", type=int, default=15)
    p_diff.add_argument("--tol", type=int, default=0, help="Per-channel tolerance (default: 0 bit-exact)")
    p_diff.add_argument("--workers", type=int, default=1)
    p_diff.add_argument("--scene", default=None, help="Filter scenes containing substring")
    p_diff.add_argument("--1x", dest="only_1x", action="store_true", help="Report 1x decision-word tiles only (skips 6x pass1/PNG completely)")
    p_diff.add_argument("--cards", default=None, help="Optional PNG path to save top hotspot 4-panel contact sheet")
    p_diff.add_argument("--cards-n", type=int, default=8)
    p_diff.set_defaults(func=cmd_diff)

    p_chk = sub.add_parser("check", help="ES 1.00/3.00 parity + Full D4 + Plain 4-pass check")
    p_chk.add_argument("--ref", default="HEAD")
    p_chk.add_argument("--full", action="store_true", help="Run Full D4 across all 55 scenes (default: 12 docs/img)")
    p_chk.add_argument("--workers", type=int, default=1)
    p_chk.set_defaults(func=cmd_check)

    p_tr = sub.add_parser("trace", help="Dump 1x RGB/YCbCr neighborhood and decoded 5-pass words (zero-EGL via pass cache)")
    p_tr.add_argument("scene")
    p_tr.add_argument("coords", nargs="*", help="Either `x y` or one or more `x,y` pairs (omit with --diff-only)")
    p_tr.add_argument("--ref", default=None, help="Optional git ref to compare decision words against")
    p_tr.add_argument("--diff-only", action="store_true", help="Auto-trace pixels differing from --ref (default HEAD)")
    p_tr.add_argument("--limit", type=int, default=12, help="Max pixels to dump with --diff-only")
    p_tr.add_argument("--radius", type=int, default=2)
    p_tr.add_argument("--compact", action="store_true", help="Skip 5x5 RGB grid when tracing multiple coordinates")
    p_tr.set_defaults(func=cmd_trace)

    p_bi = sub.add_parser("bisect", help="Pinpoint first pass diverging from --ref at (x, y)")
    p_bi.add_argument("scene")
    p_bi.add_argument("x", type=int)
    p_bi.add_argument("y", type=int)
    p_bi.add_argument("--ref", default="HEAD")
    p_bi.add_argument("--radius", type=int, default=2)
    p_bi.set_defaults(func=cmd_bisect)

    p_bn = sub.add_parser("bench", help="1-worker idle-CPU per-pass + total latency benchmark vs git ref")
    p_bn.add_argument("--ref", default="HEAD")
    p_bn.add_argument("--iters", type=int, default=7)
    p_bn.add_argument("--profiles", default="300,100", help="Comma-separated GLSL ES profiles (300,100)")
    p_bn.set_defaults(func=cmd_bench)

    p_st = sub.add_parser("studio", help="Build offline Studio v5 HTML comparator")
    p_st.add_argument("--ref", default="HEAD")
    p_st.add_argument("--preset", choices=("desktop", "compact", "full"), default="desktop")
    p_st.add_argument("--out", default=str(REPO_ROOT / "build" / "xbrz_crisp.studio.html"))
    p_st.add_argument("--baseline-label", default=None)
    p_st.add_argument("--cand-label", default="Novo")
    p_st.add_argument("--title", default=None)
    p_st.add_argument("--desktop-budget", type=int, default=None)
    p_st.add_argument("--fast-webp", action="store_true", help="Use fast lossless WebP (q=0, m=0) for rapid previews")
    p_st.add_argument("--scenes-file", default=None, help="Optional declarative scenes JSON catalog")
    p_st.add_argument("--spots-file", default=None, help="Optional round-specific autoSpots/notes JSON overlay")
    p_st.add_argument("--encoding", choices=("b85", "b64"), default=None, help="Embedded WebP encoding (b85 default, or b64)")
    p_st.set_defaults(func=cmd_studio)

    p_gc = sub.add_parser("cache-gc", help="Prune old shader-hash cache directories under build/cache/")
    p_gc.add_argument("--keep", type=int, default=6)
    p_gc.set_defaults(func=cmd_cache_gc)

    args = ap.parse_args()
    if args.cmd != "bench":
        os.environ.setdefault("GALLIVM_PERF", "nopt")
    args.func(args)


if __name__ == "__main__":
    main()
