#!/usr/bin/env python3
"""Build a self-contained offline Studio v4 HTML comparator (Desktop + Mobile).

Usage examples (run from repo root):
  # Compare current working-tree shaders against git HEAD (default):
  python3 tools/studio/build_studio.py --out build/xbrz_crisp_studio.html

  # Build a Desktop App-safe (< 900 KB) diff-only comparator against a git tag:
  python3 tools/studio/build_studio.py --baseline-ref 4.1 --preset desktop --out build/v42_desktop.studio.html

  # Compare against pre-rendered 6x baseline PNGs in a cache directory:
  python3 tools/studio/build_studio.py --baseline-dir /path/to/baseline_6x --out build/studio.html
"""
import argparse
import base64
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
import glob
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

os.environ.setdefault("LP_NATIVE_VECTOR_WIDTH", "128")

STUDIO_DIR = Path(__file__).resolve().parent
REPO_ROOT = STUDIO_DIR.parents[1]
TOOLS_DIR = REPO_ROOT / "tools"
TEMPLATE_PATH = STUDIO_DIR / "studio_template.html"
DEFAULT_SUITE_DIR = Path(os.environ.get("XBRZ_SUITE_DIR", str(Path.home() / ".cache" / "xbrz-crisp" / "suite50")))

sys.path.insert(0, str(TOOLS_DIR))
import numpy as np
from PIL import Image
from verify import HeadlessGLES

SHADER_REL_PATHS = [
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-point.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-pass0.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-resolve.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-match.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-pass1.glsl",
]

PLACEHOLDER = "/*__STUDIO_DATA__*/[]"
META_PLACEHOLDER = "/*__STUDIO_META__*/{}"

# Curated Golden Sun + multi-console showcase items.
# Items whose sceneId is not present (e.g., optional --extra-dir scenes) are skipped cleanly.
DEFAULT_ITEMS = [
    # ---- Golden Sun dedicated section ----
    dict(id="gs1_isaac_vil", cat="gs", sceneId="docs_gs_village", priority=True,
         title="GS1 Vila — Isaac", badge="C1 + R26",
         note="Curvas C1 preservadas (pixels cheios como na 4.1) sem forçar inclinações extras.",
         box=(108, 68, 136, 96),
         autoSpots=[{"x": 124, "y": 82, "label": "Pescoço"}, {"x": 123, "y": 83, "label": "Gola"}, {"x": 122, "y": 84, "label": "Peito"}]),
    dict(id="gs1_fireball", cat="gs", sceneId="docs_gs_menu",
         title="GS1 Menu — Fireball", badge="Regra 49",
         note="Remove a mordida azul no anel amarelo do ícone Fireball.",
         box=(116, 30, 146, 52),
         autoSpots=[{"x": 125, "y": 37, "label": "Fireball R49"}]),
    dict(id="gs1_hud_hp", cat="gs", sceneId="docs_gs_battle",
         title="GS1 Batalha — HUD HP/PP", badge="Regra 44",
         note="Remove as lascas azuis na sombra preta dentro de todos os 'HP'.",
         box=(138, 0, 238, 28),
         autoSpots=[{"x": 147, "y": 12, "label": "HP Isaac"}, {"x": 195, "y": 12, "label": "HP Garet"}]),
    dict(id="gs1_slimes", cat="gs", sceneId="docs_gs_battle",
         title="GS1 Batalha — Slimes", badge="Sprites",
         note="Verifica contornos, olhos e focinhos dos 3 Slimes.",
         box=(42, 95, 96, 128),
         autoSpots=[{"x": 52, "y": 108, "label": "Olho Slime"}, {"x": 75, "y": 105, "label": "Slime Meio"}]),
    dict(id="gs2_hud_jenna", cat="gs", sceneId="docs_gs2_battle",
         title="GS2 Batalha — HUD Jenna", badge="Regra 44",
         note="Remove lascas azuis no 'H'/'6' e a lasca cinza na barra #0000FF sob o '4'.",
         box=(138, 0, 238, 28),
         autoSpots=[{"x": 147, "y": 12, "label": "HP Jenna"}, {"x": 169, "y": 12, "label": "'6' R44"}, {"x": 169, "y": 23, "label": "Barra PP"}]),
    dict(id="gs2_jenna_sheba", cat="gs", sceneId="docs_gs2_battle", priority=True,
         title="GS2 Batalha — Espada, Jenna & Sheba", badge="Espada 4.3",
         note="Sobreposição (165,81), cavalete cinza (165,82) e beliscões (159,93)/(164,82) corrigidos na 4.3.",
         box=(156, 78, 212, 122),
         autoSpots=[{"x": 165, "y": 82, "label": "Cavalete (165,82)"}, {"x": 165, "y": 81, "label": "Sobrep. (165,81)"}, {"x": 159, "y": 93, "label": "(159,93)"}, {"x": 164, "y": 82, "label": "(164,82)"}]),
    dict(id="gs2_felix_cape", cat="gs", sceneId="docs_gs2_battle", priority=True,
         title="GS2 Batalha — Capa do Felix", badge="4.3 Fix",
         note="Sobra preta fantasma (132,114) removida na 4.3 e dobras azuis preservadas.",
         box=(122, 94, 158, 126),
         autoSpots=[{"x": 132, "y": 114, "label": "(132,114)"}, {"x": 132, "y": 112, "label": "Bainha Felix"}]),
    dict(id="gs2_jp_jenna", cat="gs", sceneId="s50_gba_gs2_jp_snap", priority=True,
         title="GS2 Overworld JP — Jenna", badge="4.3 Fix",
         note="Regressão (132,131) corrigida na 4.3; vestido roxo e cabelo da Jenna.",
         box=(116, 98, 160, 142),
         autoSpots=[{"x": 132, "y": 131, "label": "(132,131)"}, {"x": 134, "y": 127, "label": "Vestido Roxo"}, {"x": 135, "y": 118, "label": "Cabelo Jenna"}]),
    dict(id="gs1_camelot", cat="gs", sceneId="s50_gba_gs1_title",
         title="GS1 Título — 'CAMELOT'", badge="Regra 10",
         note="Curva interna do 'C' em 'CAMELOT' limpa sem dente branco quadrado.",
         box=(138, 136, 214, 158),
         autoSpots=[{"x": 151, "y": 147, "label": "'C' CAMELOT"}]),
    dict(id="gs2_wheel", cat="gs", sceneId="s50_gba_gs2_title", priority=True,
         title="GS2 Título — Roda Dourada", badge="4.3 Fix",
         note="Rampas lineares (64,38)/(63,41) e pixel preto (56,19) preservados na 4.3.",
         box=(6, 8, 96, 96),
         autoSpots=[{"x": 56, "y": 19, "label": "(56,19)"}, {"x": 64, "y": 38, "label": "(64,38)"}, {"x": 63, "y": 41, "label": "(63,41)"}]),
    dict(id="gs1_village_full", cat="gs", sceneId="docs_gs_village",
         title="GS1 Vila — Cena Completa", badge="240×160",
         note="Cena completa da vila de Vale (grama, sprites, casa, ponte).",
         box=None,
         autoSpots=[{"x": 14, "y": 115, "label": "Rampa 2:1→45° (14,115)"}, {"x": 14, "y": 110, "label": "Rosa (14,110)"}, {"x": 15, "y": 108, "label": "Cinza (15,108)"}, {"x": 12, "y": 112, "label": "Azul (12,112)"}]),
    dict(id="gs1_menu_full", cat="gs", sceneId="docs_gs_menu",
         title="GS1 Menu — Cena Completa", badge="240×160",
         note="Menu Psinergia completo: ícones, mini-sprites e sombras suaves das letras.",
         box=None,
         autoSpots=[{"x": 125, "y": 37, "label": "Fireball"}]),
    dict(id="gs1_battle_full", cat="gs", sceneId="docs_gs_battle",
         title="GS1 Batalha — Cena Completa", badge="240×160",
         note="Batalha completa de Golden Sun 1 (HUD, Slimes, Garet, Isaac, árvores).",
         box=None,
         autoSpots=[{"x": 147, "y": 12, "label": "HP Isaac"}, {"x": 52, "y": 108, "label": "Olho Slime"}]),
    dict(id="gs2_battle_full", cat="gs", sceneId="docs_gs2_battle",
         title="GS2 Batalha — Cena Completa", badge="240×160",
         note="Batalha completa de Golden Sun 2 (HUD, Wild Wolf, Felix, Jenna, Sheba).",
         box=None,
         autoSpots=[{"x": 147, "y": 12, "label": "HP Jenna"}, {"x": 169, "y": 23, "label": "Barra PP"}]),

    # ---- Multi-console regression & feature checks ----
    dict(id="bats_3", cat="other", sceneId="s50_bats_1x", priority=True,
         title="3 Morcegos — Coerência", badge="4.3 P1+P2a",
         note="Os 3 morcegos têm a asa direita 100% coerente e a curva interna (23,14) preservada.",
         box=None,
         autoSpots=[{"x": 23, "y": 14, "label": "(23,14)"}, {"x": 9, "y": 8, "label": "Morcego 1"}, {"x": 37, "y": 8, "label": "Morcego 3"}]),
    dict(id="ffta_roof_win", cat="other", sceneId="docs_ffta", priority=True,
         title="FFTA — Telhado, Janelas & Beiral", badge="4.3",
         note="Janelas sem efeito serpente, borda do telhado contínua e beiral half20 sem serrilhado.",
         box=(18, 22, 132, 72),
         autoSpots=[{"x": 114, "y": 38, "label": "Janela (114,38)"}, {"x": 39, "y": 43, "label": "Telhado (39,43)"}, {"x": 96, "y": 31, "label": "Beiral (96,31)"}]),
    dict(id="dbz_buu_head", cat="other", sceneId="docs_dbz_title", priority=True,
         title="DBZ — Cabeça do Buu & AA", badge="4.3 R17+R1",
         note="R17 fecha o entalhe do Buu (163,101) e R1 WEAK 2:1 suaviza o AA diagonal (149,115).",
         box=(128, 74, 198, 126),
         autoSpots=[{"x": 163, "y": 101, "label": "Buu (163,101)"}, {"x": 149, "y": 115, "label": "Spot #3 AA (149,115)"}]),
    dict(id="metroid_ridge", cat="other", sceneId="s50_gba_metroid_z", priority=True,
         title="Metroid ZM — THIN & LONG4", badge="4.3 LONG",
         note="Remove lasca THIN órfã (45,150) e recupera degrau 4:1 de contraste médio (96,123).",
         box=(34, 108, 114, 158),
         autoSpots=[{"x": 45, "y": 150, "label": "THIN órfã (45,150)"}, {"x": 96, "y": 123, "label": "LONG4 (96,123)"}]),
    dict(id="mc_kiosk_curb", cat="other", sceneId="docs_mc_kiosk", priority=True,
         title="Minish Cap Kiosk — Guia & Chapéu", badge="4.3 LONG3",
         note="Chapéu do Link (P2a) e degrau 3:1 médio na guia (7,120).",
         box=(0, 88, 64, 140),
         autoSpots=[{"x": 7, "y": 120, "label": "Guia (7,120)"}]),
    dict(id="mc_link", cat="other", sceneId="docs_mc_eu",
         title="Zelda: Minish Cap — Link", badge="GBA",
         note="Sobrancelha (Regra 10) e rosto do Link sem regressão.",
         box=(102, 48, 142, 88),
         autoSpots=[{"x": 122, "y": 68, "label": "Sobrancelha Link"}]),
    dict(id="kof98_gauge", cat="other", sceneId="micro_kof98_gauge",
         title="KOF '98 — Gauge 50% Mesh", badge="Neo Geo",
         note="Malha 50% (Regra 46) 100% quadrada até bordas e cantos.",
         box=None, autoSpots=[]),
    dict(id="cv_aria_hud", cat="other", sceneId="docs_cv_aria",
         title="Castlevania: Aria of Sorrow", badge="GBA",
         note="Moldura dourada, barras retas e '280' suave.",
         box=(0, 0, 112, 34), autoSpots=[{"x": 26, "y": 18, "label": "Canto (26,18)"}]),
    dict(id="ffta_boy", cat="other", sceneId="docs_ffta", priority=True,
         title="FFTA — Garoto & Pá (Spots #2–#6)", badge="4.3 Fix",
         note="Lascas (162,69), azul (157,75), diagonais (155,75)/(156,78) e rampa escura (138,75) corrigidos na 4.3.",
         box=(80, 60, 168, 130),
         autoSpots=[{"x": 162, "y": 69, "label": "Spot #2 (162,69)"}, {"x": 157, "y": 75, "label": "Spot #3 (157,75)"}, {"x": 155, "y": 75, "label": "Spot #4 (155,75)"}, {"x": 156, "y": 78, "label": "Spot #5 (156,78)"}, {"x": 138, "y": 75, "label": "Spot #6 (138,75)"}]),
    dict(id="tales_stone", cat="other", sceneId="docs_tales",
         title="Tales of Phantasia — Pedras", badge="GBA",
         note="Textura de pedras e rosto do Cless.",
         box=(90, 56, 174, 112), autoSpots=[]),
    dict(id="dbz_title", cat="other", sceneId="docs_dbz_title",
         title="DBZ: Buu's Fury — Título", badge="GBA",
         note="Cabelo e traços finos em alta densidade.",
         box=(4, 48, 84, 108), autoSpots=[{"x": 59, "y": 89, "label": "Diag (59,89)"}]),
    dict(id="fire_emblem", cat="other", sceneId="s50_gba_fire_emblem", priority=True,
         title="Fire Emblem — Spots #7/#8 & Cavalo", badge="4.3 Fix",
         note="Arco simétrico (131,57), diagonal branca fechada (134,60) e cavalo/armadura/tijolo alinhados à 4.1.",
         box=(126, 52, 200, 112),
         autoSpots=[{"x": 131, "y": 57, "label": "Spot #7 (131,57)"}, {"x": 134, "y": 60, "label": "Spot #8 (134,60)"}, {"x": 158, "y": 69, "label": "(158,69)"}, {"x": 153, "y": 63, "label": "(153,63)"}]),
    dict(id="md_ps4", cat="other", sceneId="s50_md_ps4",
         title="Phantasy Star IV — Texturas", badge="Mega Drive",
         note="Pedras e folhagem de alta complexidade.",
         box=(228, 4, 304, 60), autoSpots=[]),
]


def resolve_extra_dir(extra_dir: str | None, no_extra: bool = False) -> str | None:
    if no_extra:
        return None
    if extra_dir:
        return extra_dir
    if DEFAULT_SUITE_DIR.is_dir():
        return str(DEFAULT_SUITE_DIR)
    return None


def discover_scenes(extra_dir: str | None) -> dict[str, Path]:
    scenes: dict[str, Path] = {}
    for p in sorted(glob.glob(str(REPO_ROOT / "docs/img/*-original.png"))):
        name = "docs_" + Path(p).name.replace("-original.png", "")
        scenes[name] = Path(p)
    for p in sorted(glob.glob(str(REPO_ROOT / "tools/assets/micro/*-original.png"))):
        name = "micro_" + Path(p).name.replace("-original.png", "")
        scenes[name] = Path(p)
    if extra_dir:
        for p in sorted(glob.glob(str(Path(extra_dir) / "*.png"))):
            name = "s50_" + Path(p).stem
            scenes[name] = Path(p)
    return scenes


def shader_sources_hash(sources: list[str], salt: str = "crisp20") -> str:
    h = hashlib.sha256(salt.encode("utf-8"))
    for s in sources:
        h.update(b"\0")
        h.update(s.encode("utf-8"))
    return h.hexdigest()[:12]


def plain_sources_hash() -> str:
    paths = [
        TOOLS_DIR / "make-multipass.py",
        TOOLS_DIR / "src" / "header.inc",
        TOOLS_DIR / "src" / "bits.inc",
        TOOLS_DIR / "src" / "point.inc",
        TOOLS_DIR / "src" / "pass0.inc",
        TOOLS_DIR / "src" / "resolve.inc",
        TOOLS_DIR / "src" / "pass1.inc",
    ]
    return "plain_" + shader_sources_hash([p.read_text(encoding="utf-8") for p in paths if p.is_file()], "xbrz19_v2")


def encode_webp_uri(rgb: np.ndarray) -> str:
    buf = io.BytesIO()
    # quality=75, method=4 is 100% lossless bit-exact, 40-60x faster than q=100/m=6, with identical/smaller bytes
    Image.fromarray(rgb, "RGB").save(buf, format="WEBP", lossless=True, quality=75, method=4)
    return "data:image/webp;base64," + base64.b64encode(buf.getvalue()).decode("ascii")


def encode_webp_rgba_uri(rgba: np.ndarray) -> str:
    buf = io.BytesIO()
    Image.fromarray(rgba, "RGBA").save(buf, format="WEBP", lossless=True, quality=75, method=4)
    return "data:image/webp;base64," + base64.b64encode(buf.getvalue()).decode("ascii")


def render_crisp(gles: HeadlessGLES, progs, rgba: np.ndarray) -> np.ndarray:
    return gles.render_pipeline(progs, np.ascontiguousarray(rgba), scale=6, minc=20.0, diag=100.0, tol=15.0, steep=3.2, dom=3.8)


def render_xbrz(gles: HeadlessGLES, progs, rgba: np.ndarray) -> np.ndarray:
    return gles.render_pipeline(progs, np.ascontiguousarray(rgba), scale=6, minc=0.0, diag=0.0, tol=30.0, steep=2.4, dom=3.6)


def _render_batch_worker(payload_args: tuple) -> dict[tuple[str, str], np.ndarray | None]:
    """Compile only needed GLSL stages (deduplicated across shader groups) and render assigned jobs."""
    shader_groups, jobs, cache_root_str, lp_threads = payload_args
    os.environ["LP_NATIVE_VECTOR_WIDTH"] = "128"
    if lp_threads is not None:
        os.environ["LP_NUM_THREADS"] = str(lp_threads)
    cache_root = Path(cache_root_str) if cache_root_str else None
    gles = HeadlessGLES()
    prog_by_src: dict[tuple[str, bool], int] = {}
    group_progs: dict[str, list[int]] = {}
    rgba_cache: dict[str, np.ndarray] = {}
    results: dict[tuple[str, str], np.ndarray | None] = {}
    try:
        with tempfile.TemporaryDirectory(prefix="xbrz_w_") as td:
            td_p = Path(td)
            needed_groups = sorted({gkey for (gkey, _, _, _) in jobs})
            for gkey in needed_groups:
                srcs, param_uniform, _ = shader_groups[gkey]
                progs = []
                for idx, src in enumerate(srcs):
                    s_hash = hashlib.sha256(src.encode("utf-8")).hexdigest()[:12]
                    pkey = (s_hash, param_uniform)
                    if pkey not in prog_by_src:
                        sp = td_p / f"{s_hash}_{int(param_uniform)}_{idx}.glsl"
                        sp.write_text(src, encoding="utf-8")
                        prog_by_src[pkey] = gles.compile_program(str(sp), "#version 300 es", param_uniform)
                    progs.append(prog_by_src[pkey])
                group_progs[gkey] = progs

            for gkey, hash_key, scene_id, scene_path in jobs:
                if scene_path not in rgba_cache:
                    rgba_cache[scene_path] = np.ascontiguousarray(
                        np.array(Image.open(scene_path).convert("RGBA"), dtype=np.uint8)
                    )
                rgba = rgba_cache[scene_path]
                _, _, mode = shader_groups[gkey]
                if mode == "xbrz":
                    rgb = render_xbrz(gles, group_progs[gkey], rgba)
                else:
                    rgb = render_crisp(gles, group_progs[gkey], rgba)
                if cache_root and hash_key:
                    cp = cache_root / hash_key / f"{scene_id}.png"
                    cp.parent.mkdir(parents=True, exist_ok=True)
                    tmp_cp = cp.with_name(f".{scene_id}.{os.getpid()}.tmp.png")
                    Image.fromarray(rgb, "RGB").save(tmp_cp, compress_level=1)
                    tmp_cp.replace(cp)
                    results[(hash_key, scene_id)] = None
                else:
                    results[(hash_key, scene_id)] = rgb
    finally:
        for p in prog_by_src.values():
            gles.delete_program(p)
        gles.close()
    return results


def validate_html_js(html_text: str) -> None:
    if not shutil.which("node"):
        return
    scripts = re.findall(r"<script(?:\s[^>]*)?>(.*?)</script>", html_text, flags=re.S)
    with tempfile.TemporaryDirectory() as td:
        for idx, body in enumerate(scripts):
            js_path = Path(td) / f"script_{idx}.js"
            js_path.write_text(body, encoding="utf-8")
            subprocess.run(["node", "--check", str(js_path)], check=True)


def assemble_html(template_path: Path, payload: list[dict], meta: dict, out_path: Path, budget_kb: int | None = None) -> tuple[str, list[dict]]:
    tpl = template_path.read_text(encoding="utf-8")
    if PLACEHOLDER not in tpl:
        raise RuntimeError(f"Placeholder {PLACEHOLDER!r} not found in template")
    meta_json = json.dumps(meta, separators=(",", ":"), ensure_ascii=False)
    tpl_with_meta = tpl.replace(META_PLACEHOLDER, meta_json, 1) if META_PLACEHOLDER in tpl else tpl
    base_bytes = len(tpl_with_meta.replace(PLACEHOLDER, "[\n\n]", 1).encode("utf-8"))

    # Serialize each item ONCE for O(N) budget trimming instead of re-serializing on every drop
    entries = []
    for it in payload:
        clean = {k: v for k, v in it.items() if not k.startswith("_")}
        js = json.dumps(clean, separators=(",", ":"))
        entries.append((it, js, len(js.encode("utf-8"))))

    total_bytes = base_bytes + sum(e[2] for e in entries) + max(0, len(entries) - 1) * 2
    if budget_kb and budget_kb > 0:
        limit = budget_kb * 1024

        def drop_rank(entry: tuple[dict, str, int]) -> tuple[int, int, int]:
            it = entry[0]
            if it["id"].startswith("auto_"):
                tier = 0
            elif it["id"].endswith("_full"):
                tier = 1
            elif it.get("_priority"):
                tier = 4
            elif it["cat"] != "gs":
                tier = 2
            else:
                tier = 3
            return (tier, it["dpx"], -it["w1"] * it["h1"])

        while total_bytes > limit and len(entries) > 1:
            victim = min(entries, key=drop_rank)
            entries.remove(victim)
            total_bytes -= victim[2] + 2
            print(f"  [budget] dropped {victim[0]['id']:18s} (diff={victim[0]['dpx']} px) to fit <= {budget_kb} KB")

    data_json = "[\n" + ",\n".join(e[1] for e in entries) + "\n]"
    html = tpl_with_meta.replace(PLACEHOLDER, data_json, 1)
    validate_html_js(html)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(html, encoding="utf-8")
    return html, [e[0] for e in entries]


def _encode_layer_opt(arr: np.ndarray, mask: np.ndarray, target_key: str, patch_key: str) -> tuple[str, str] | None:
    n_diff = int(mask.sum())
    if n_diff == 0:
        return None
    area = arr.shape[0] * arr.shape[1]
    # < 20% diff: transparent lossless WebP patch is always much smaller than full frame
    if n_diff * 5 < area:
        patch = np.zeros((arr.shape[0], arr.shape[1], 4), dtype=np.uint8)
        patch[mask, :3] = arr[mask]
        patch[mask, 3] = 255
        return (patch_key, encode_webp_rgba_uri(patch))
    # >= 50% diff: full RGB lossless WebP is smaller and faster than RGBA patch
    if n_diff * 2 >= area:
        return (target_key, encode_webp_uri(arr))
    patch = np.zeros((arr.shape[0], arr.shape[1], 4), dtype=np.uint8)
    patch[mask, :3] = arr[mask]
    patch[mask, 3] = 255
    patch_uri = encode_webp_rgba_uri(patch)
    full_uri = encode_webp_uri(arr)
    return (patch_key, patch_uri) if len(patch_uri) < len(full_uri) else (target_key, full_uri)


def _encode_item_payload(spec: dict) -> dict:
    orig_crop = spec["orig_crop"]
    oc = spec["oc"]
    nc = spec["nc"]
    xc = spec["xc"]
    nxc = spec["nxc"]
    diff_mask = spec["diff_mask"]
    xbrz_mask = spec["xbrz_mask"]
    next_mask = spec["next_mask"]
    item_obj = dict(spec["meta"])
    item_obj["orig"] = encode_webp_uri(orig_crop)
    item_obj["new"] = encode_webp_uri(nc)
    for arr, mask, tk, pk in (
        (oc, diff_mask, "old", "oldPatch"),
        (xc, xbrz_mask, "xbrz", "xbrzPatch"),
    ):
        res = _encode_layer_opt(arr, mask, tk, pk)
        if res is not None:
            item_obj[res[0]] = res[1]
    if nxc is not None and next_mask is not None:
        res = _encode_layer_opt(nxc, next_mask, "next", "nextPatch")
        if res is not None:
            item_obj[res[0]] = res[1]
    return item_obj


def main() -> None:
    t_start = time.perf_counter()
    ap = argparse.ArgumentParser(description="Build offline Studio v4 HTML comparator.")
    ap.add_argument("--baseline-ref", default="HEAD", help="Git ref for 'Antes' baseline shaders (default: HEAD)")
    ap.add_argument("--baseline-dir", default=None, help="Optional directory of cached 6x baseline PNGs (<sceneId>.png)")
    ap.add_argument("--baseline-label", default=None, help="Short label for baseline layer (default: baseline-ref or 'Antes')")
    ap.add_argument("--cand-label", default="Novo", help="Short label for candidate layer (default: 'Novo')")
    ap.add_argument("--cand2-shaders-root", default=None, help="Optional second candidate repo/proto root containing shaders/shaders_glsl/...")
    ap.add_argument("--cand2-dir", default=None, help="Optional directory of cached 6x PNGs for second candidate (<sceneId>.png)")
    ap.add_argument("--cand2-label", default=None, help="Short label for optional second candidate layer (e.g. '4.3')")
    ap.add_argument("--title", default=None, help="Custom page & header title")
    ap.add_argument("--extra-dir", default=None, help="Optional directory of extra native 1x PNG scenes (auto-uses ~/.cache/xbrz-crisp/suite50 if present)")
    ap.add_argument("--extra-scene", action="append", default=[], help="Optional extra single 1x PNG scene path (registered as s50_<stem>)")
    ap.add_argument("--no-extra", action="store_true", help="Disable auto-discovery of extra suite50 scenes")
    ap.add_argument("--cache-dir", default=str(REPO_ROOT / "build" / "cache"), help="Content-addressed 6x PNG render cache directory ('' to disable)")
    ap.add_argument("--template", default=str(TEMPLATE_PATH), help="Path to studio_template.html")
    ap.add_argument("--data-out", default=None, help="Optional path to save raw JSON data payload")
    ap.add_argument("--preset", choices=("compact", "desktop", "full"), default=None, help="Shortcut presets: desktop (--only-diffs --compact --desktop-budget 900), compact, full")
    ap.add_argument("--only-diffs", action="store_true", help="Hide 0-px items and replace with other scenes that have diffs")
    ap.add_argument("--auto-fill", type=int, default=4, help="Max extra diff-bearing scenes to auto-add with --only-diffs (default: 4)")
    ap.add_argument("--compact", action="store_true", default=True, help="Keep HTML compact by focusing full-screen scenes onto 100x80 diff crops (default: on)")
    ap.add_argument("--full-frames", action="store_true", help="Keep full 240x160 full-screen scenes instead of 100x80 diff crops")
    ap.add_argument("--desktop-budget", type=int, default=None, help="Enforce max output HTML size in KB (e.g. 900 for Desktop App preview)")
    ap.add_argument("--workers", type=int, default=min(4, os.cpu_count() or 2), help="Parallel worker count for uncached renders & WebP encoding")
    ap.add_argument("--out", default=str(REPO_ROOT / "build/xbrz_crisp_studio.html"), help="Output HTML path")
    args = ap.parse_args()

    workers = max(1, int(args.workers))
    skip_full_dups = False
    if args.preset == "desktop":
        args.only_diffs = True
        args.compact = True
        skip_full_dups = True
        if args.desktop_budget is None:
            args.desktop_budget = 900
    elif args.preset == "full":
        args.full_frames = True
    elif args.preset == "compact":
        args.compact = True

    if args.full_frames:
        args.compact = False
        skip_full_dups = False

    extra_dir = resolve_extra_dir(args.extra_dir, no_extra=args.no_extra)
    scenes = discover_scenes(extra_dir)
    for ep in args.extra_scene:
        ep_p = Path(ep)
        if ep_p.is_file():
            scenes["s50_" + ep_p.stem] = ep_p

    active_items = [it for it in DEFAULT_ITEMS if it["sceneId"] in scenes]
    if skip_full_dups:
        cropped_scenes = {it["sceneId"] for it in active_items if not it["id"].endswith("_full")}
        active_items = [
            it for it in active_items
            if not (it["id"].endswith("_full") and it["sceneId"] in cropped_scenes)
        ]
    if not active_items:
        raise RuntimeError("No matching scenes found.")

    cache_root = Path(args.cache_dir) if args.cache_dir else None

    new_srcs = [(REPO_ROOT / rel).read_text(encoding="utf-8") for rel in SHADER_REL_PATHS]
    new_hash = shader_sources_hash(new_srcs, "crisp20")

    old_srcs = None
    old_hash = None
    if not args.baseline_dir:
        old_srcs = [
            subprocess.check_output(["git", "show", f"{args.baseline_ref}:{rel}"], cwd=str(REPO_ROOT)).decode("utf-8")
            for rel in SHADER_REL_PATHS
        ]
        old_hash = shader_sources_hash(old_srcs, "crisp20")

    has_next = bool(args.cand2_shaders_root or args.cand2_dir)
    next_srcs = None
    next_hash = None
    if args.cand2_shaders_root:
        c2_root = Path(args.cand2_shaders_root)
        next_srcs = [(c2_root / rel).read_text(encoding="utf-8") for rel in SHADER_REL_PATHS]
        next_hash = shader_sources_hash(next_srcs, "crisp20")

    p_hash = plain_sources_hash()
    plain_srcs_cache: list[str] | None = None

    def get_plain_srcs() -> list[str]:
        nonlocal plain_srcs_cache
        if plain_srcs_cache is None:
            with tempfile.TemporaryDirectory(prefix="xbrz_mp_") as td:
                mp_dir = Path(td) / "mp"
                subprocess.check_call([sys.executable, str(TOOLS_DIR / "make-multipass.py"), str(mp_dir)], stdout=subprocess.DEVNULL)
                mp_glsl = mp_dir / "glsl-shaders" / "xbrz" / "shaders" / "xbrz-freescale-multipass"
                plain_srcs_cache = [(mp_glsl / f"xbrz-freescale-{p}.glsl").read_text(encoding="utf-8") for p in ("point", "pass0", "resolve", "pass1")]
        return plain_srcs_cache

    def has_xbrzcpp(scene_id: str) -> Path | None:
        src_p = scenes[scene_id]
        if src_p.name.endswith("-original.png"):
            cpp_p = src_p.with_name(src_p.name.replace("-original.png", "-xbrzcpp.png"))
            if cpp_p.is_file():
                with Image.open(src_p) as s_im, Image.open(cpp_p) as c_im:
                    if c_im.size == (s_im.size[0] * 6, s_im.size[1] * 6):
                        return cpp_p
        return None

    def is_cached(hash_key: str | None, scene_id: str) -> bool:
        return bool(cache_root and hash_key and (cache_root / hash_key / f"{scene_id}.png").is_file())

    mem_renders: dict[tuple[str, str], np.ndarray] = {}

    def prefetch_renders(scene_ids: list[str], need_xbrz: bool) -> None:
        """Batch-render all cache misses in parallel across worker processes (zero GLES init on cache hit)."""
        jobs: list[tuple[str, str, str, str]] = []
        shader_groups: dict[str, tuple[list[str], bool, str]] = {}
        seen_jobs: set[tuple[str, str]] = set()

        def enqueue(gkey: str, hash_key: str, sid: str, srcs_fn, param_uniform: bool, mode: str) -> None:
            if (hash_key, sid) in seen_jobs or (hash_key, sid) in mem_renders or is_cached(hash_key, sid):
                return
            seen_jobs.add((hash_key, sid))
            if gkey not in shader_groups:
                shader_groups[gkey] = (srcs_fn(), param_uniform, mode)
            jobs.append((gkey, hash_key, sid, str(scenes[sid])))

        for sid in scene_ids:
            enqueue("new", new_hash, sid, lambda: new_srcs, False, "crisp")
            if not args.baseline_dir and old_srcs is not None and old_hash is not None:
                enqueue("old", old_hash, sid, lambda: old_srcs, False, "crisp")
            if args.cand2_shaders_root and next_srcs is not None and next_hash is not None:
                enqueue("next", next_hash, sid, lambda: next_srcs, False, "crisp")
            if need_xbrz and has_xbrzcpp(sid) is None:
                enqueue("plain", p_hash, sid, get_plain_srcs, True, "xbrz")

        if not jobs:
            pass
        else:
            cache_str = str(cache_root) if cache_root else None
            by_group: dict[str, list[tuple[str, str, str, str]]] = {}
            for jb in jobs:
                by_group.setdefault(jb[0], []).append(jb)
            # When only 1 shader group misses, run 1 process with llvmpipe's native multi-threading
            # (compiles each shader stage ONCE and uses all CPU cores cleanly).
            # When >=2 groups miss, bin-pack whole shader groups across worker processes with LP_NUM_THREADS=1
            # so each shader group is compiled only ONCE and processes don't oversubscribe CPU cores.
            if workers <= 1 or len(by_group) == 1:
                res = _render_batch_worker((shader_groups, jobs, cache_str, None))
                for k, v in res.items():
                    if v is not None:
                        mem_renders[k] = v
            else:
                n_proc = min(workers, len(by_group))
                shards: list[list[tuple[str, str, str, str]]] = [[] for _ in range(n_proc)]
                for grp_jobs in sorted(by_group.values(), key=len, reverse=True):
                    target = min(range(n_proc), key=lambda idx: len(shards[idx]))
                    shards[target].extend(grp_jobs)
                with ProcessPoolExecutor(max_workers=n_proc) as ex:
                    for res in ex.map(_render_batch_worker, [(shader_groups, sh, cache_str, 1) for sh in shards]):
                        for k, v in res.items():
                            if v is not None:
                                mem_renders[k] = v

        # Parallel-decode all needed cached PNGs from disk across threads (zlib/PIL releases the GIL)
        if cache_root and workers > 1:
            to_load: list[tuple[str, str, Path]] = []
            seen_load: set[tuple[str, str]] = set()
            for sid in scene_ids:
                keys = [new_hash]
                if not args.baseline_dir and old_hash:
                    keys.append(old_hash)
                if args.cand2_shaders_root and next_hash:
                    keys.append(next_hash)
                if need_xbrz and has_xbrzcpp(sid) is None:
                    keys.append(p_hash)
                for hk in keys:
                    if (hk, sid) not in mem_renders and (hk, sid) not in seen_load:
                        cp = cache_root / hk / f"{sid}.png"
                        if cp.is_file():
                            seen_load.add((hk, sid))
                            to_load.append((hk, sid, cp))
            if to_load:
                def _load_one(item: tuple[str, str, Path]):
                    hk, sid, cp = item
                    return (hk, sid), np.array(Image.open(cp).convert("RGB"), dtype=np.uint8)
                with ThreadPoolExecutor(max_workers=workers) as ex:
                    for k, arr in ex.map(_load_one, to_load):
                        mem_renders[k] = arr

    def load_cached(hash_key: str, scene_id: str) -> np.ndarray:
        if (hash_key, scene_id) in mem_renders:
            return mem_renders[(hash_key, scene_id)]
        assert cache_root is not None
        return np.array(Image.open(cache_root / hash_key / f"{scene_id}.png").convert("RGB"), dtype=np.uint8)

    orig_cache: dict[str, np.ndarray] = {}
    scene_renders: dict[str, tuple[np.ndarray, np.ndarray | None, np.ndarray, np.ndarray, np.ndarray | None]] = {}

    def get_renders(scene_id: str, need_xbrz: bool = True):
        if scene_id not in scene_renders:
            if scene_id not in orig_cache:
                orig_cache[scene_id] = np.array(Image.open(scenes[scene_id]).convert("RGB"), dtype=np.uint8)
            orig = orig_cache[scene_id]
            h1, w1 = orig.shape[:2]
            new_c = load_cached(new_hash, scene_id)
            if args.baseline_dir:
                old_c = np.array(Image.open(Path(args.baseline_dir) / f"{scene_id}.png").convert("RGB"), dtype=np.uint8)
            else:
                assert old_hash is not None
                old_c = load_cached(old_hash, scene_id)
            next_c = None
            if args.cand2_dir:
                next_c = np.array(Image.open(Path(args.cand2_dir) / f"{scene_id}.png").convert("RGB"), dtype=np.uint8)
            elif args.cand2_shaders_root:
                assert next_hash is not None
                next_c = load_cached(next_hash, scene_id)
            xbrz = None
            if need_xbrz:
                cpp_p = has_xbrzcpp(scene_id)
                if cpp_p is not None:
                    arr = np.array(Image.open(cpp_p).convert("RGB"), dtype=np.uint8)
                    if arr.shape == (h1 * 6, w1 * 6, 3):
                        xbrz = arr
                if xbrz is None:
                    xbrz = load_cached(p_hash, scene_id)
            scene_renders[scene_id] = (orig, xbrz, old_c, new_c, next_c)
        elif need_xbrz and scene_renders[scene_id][1] is None:
            orig, _, old_c, new_c, next_c = scene_renders[scene_id]
            h1, w1 = orig.shape[:2]
            xbrz = None
            cpp_p = has_xbrzcpp(scene_id)
            if cpp_p is not None:
                arr = np.array(Image.open(cpp_p).convert("RGB"), dtype=np.uint8)
                if arr.shape == (h1 * 6, w1 * 6, 3):
                    xbrz = arr
            if xbrz is None:
                xbrz = load_cached(p_hash, scene_id)
            scene_renders[scene_id] = (orig, xbrz, old_c, new_c, next_c)
        return scene_renders[scene_id]

    t_render_start = time.perf_counter()
    active_scene_ids = list(dict.fromkeys(it["sceneId"] for it in active_items))
    prefetch_renders(active_scene_ids, need_xbrz=True)

    encode_specs: list[dict] = []
    shown_scenes: set[str] = set()

    def prepare_item(it: dict) -> dict | None:
        orig, xbrz, old_c, new_c, next_c = get_renders(it["sceneId"], need_xbrz=True)
        assert xbrz is not None
        h1, w1 = orig.shape[:2]
        badge = it["badge"]
        if it["box"] is None:
            if args.compact and w1 * h1 > 100 * 80:
                dm_all = np.any(old_c != new_c, axis=2)
                if next_c is not None:
                    dm_all = dm_all | np.any(new_c != next_c, axis=2)
                ys, xs = np.where(dm_all)
                if len(xs) > 0:
                    cx = int(np.median(xs) // 6)
                    cy = int(np.median(ys) // 6)
                    cw, ch = min(100, w1), min(80, h1)
                    x0 = max(0, min(w1 - cw, cx - cw // 2))
                    y0 = max(0, min(h1 - ch, cy - ch // 2))
                    x1, y1 = x0 + cw, y0 + ch
                    badge = f"{cw}×{ch}"
                else:
                    x0, y0, x1, y1 = 0, 0, w1, h1
            else:
                x0, y0, x1, y1 = 0, 0, w1, h1
        else:
            x0, y0, x1, y1 = max(0, it["box"][0]), max(0, it["box"][1]), min(w1, it["box"][2]), min(h1, it["box"][3])

        oc = old_c[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
        nc = new_c[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
        xc = xbrz[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
        diff_mask = np.any(oc != nc, axis=2)
        dpx = int(diff_mask.sum())
        dpx_next = 0
        next_mask = None
        nxc = None
        if next_c is not None:
            nxc = next_c[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
            next_mask = np.any(nxc != nc, axis=2)
            dpx_next = int(next_mask.sum())
        if args.only_diffs and dpx == 0 and dpx_next == 0:
            print(f"  [skip ] {it['id']:18s} ({x1-x0:3d}x{y1-y0:3d}) diff=    0 px")
            return None

        xbrz_mask = np.any(xc != nc, axis=2)
        orig_crop = orig[y0:y1, x0:x1]
        orig6 = np.repeat(np.repeat(orig_crop, 6, axis=0), 6, axis=1)
        dpx_pairs = {
            "old_new": dpx,
            "xbrz_new": int(xbrz_mask.sum()),
            "orig_new": int(np.any(orig6 != nc, axis=2).sum()),
        }
        if nxc is not None and next_mask is not None:
            dpx_pairs["new_next"] = dpx_next
            dpx_pairs["old_next"] = int(np.any(oc != nxc, axis=2).sum())
            dpx_pairs["xbrz_next"] = int(np.any(xc != nxc, axis=2).sum())
        spots = [s for s in it["autoSpots"] if x0 <= s["x"] < x1 and y0 <= s["y"] < y1]
        extra_str = f" next={dpx_next:4d} px" if next_c is not None else ""
        print(f"  [{it['cat']:5s}] {it['id']:18s} ({x1-x0:3d}x{y1-y0:3d}) diff={dpx:5d} px{extra_str}")
        return {
            "orig_crop": orig_crop,
            "oc": oc,
            "nc": nc,
            "xc": xc,
            "nxc": nxc,
            "diff_mask": diff_mask,
            "xbrz_mask": xbrz_mask,
            "next_mask": next_mask,
            "meta": {
                "id": it["id"],
                "cat": it["cat"],
                "sceneId": it["sceneId"],
                "title": it["title"],
                "badge": badge,
                "note": it["note"],
                "ox": x0,
                "oy": y0,
                "w1": x1 - x0,
                "h1": y1 - y0,
                "dpx": dpx,
                "dpxPairs": dpx_pairs,
                "autoSpots": spots,
                "_priority": bool(it.get("priority")),
            },
        }

    for it in active_items:
        spec = prepare_item(it)
        if spec is not None:
            encode_specs.append(spec)
            shown_scenes.add(it["sceneId"])

    if args.only_diffs and args.auto_fill > 0:
        remaining_sids = [sid for sid in sorted(scenes.keys()) if sid not in shown_scenes]
        prefetch_renders(remaining_sids, need_xbrz=False)
        extra_cands = []
        for sid in remaining_sids:
            orig, _, old_c, new_c, next_c = get_renders(sid, need_xbrz=False)
            diff6 = np.any(old_c != new_c, axis=2)
            if next_c is not None:
                diff6 = diff6 | np.any(new_c != next_c, axis=2)
            if not np.any(diff6):
                continue
            h1, w1 = orig.shape[:2]
            diff1 = diff6.reshape(h1, 6, w1, 6).any(axis=(1, 3))
            ys, xs = np.where(diff1)
            best_x, best_y, best_cnt = int(xs[0]), int(ys[0]), -1
            for tx, ty in zip(xs.tolist(), ys.tolist()):
                cnt = int(((np.abs(xs - tx) <= 40) & (np.abs(ys - ty) <= 30)).sum())
                if cnt > best_cnt:
                    best_cnt, best_x, best_y = cnt, tx, ty
            half_w, half_h = min(40, w1 // 2), min(30, h1 // 2)
            x0 = max(0, min(w1 - 2 * half_w, best_x - half_w))
            y0 = max(0, min(h1 - 2 * half_h, best_y - half_h))
            x1 = min(w1, x0 + max(2 * half_w, min(w1, 80)))
            y1 = min(h1, y0 + max(2 * half_h, min(h1, 60)))
            box_dpx = int(diff6[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6].sum())
            in_box = [(int(tx), int(ty)) for tx, ty in zip(xs.tolist(), ys.tolist()) if x0 <= tx < x1 and y0 <= ty < y1]
            auto_spots = []
            for tx, ty in in_box:
                if all(abs(tx - s["x"]) + abs(ty - s["y"]) > 8 for s in auto_spots):
                    auto_spots.append({"x": tx, "y": ty, "label": f"Diff ({tx},{ty})"})
                    if len(auto_spots) >= 3:
                        break
            extra_cands.append((box_dpx, sid, (x0, y0, x1, y1), auto_spots))

        extra_cands.sort(key=lambda t: (-t[0], t[1]))
        chosen_auto = extra_cands[: args.auto_fill]
        if chosen_auto:
            prefetch_renders([t[1] for t in chosen_auto], need_xbrz=True)
            for _, sid, box, auto_spots in chosen_auto:
                pretty = sid.replace("s50_", "").replace("docs_", "").replace("micro_", "").replace("_", " ").title()
                cat = "gs" if ("gs1" in sid or "gs2" in sid or "gs_" in sid) else "other"
                spec = prepare_item(dict(
                    id=f"auto_{sid}",
                    cat=cat,
                    sceneId=sid,
                    title=pretty,
                    badge="Auto Diff",
                    note=f"Recorte automático focado na maior concentração de diffs em {sid}.",
                    box=box,
                    autoSpots=auto_spots,
                ))
                if spec is not None:
                    encode_specs.append(spec)
                    shown_scenes.add(sid)

    t_render_done = time.perf_counter()

    # Parallel lossless WebP encoding (libwebp C extension releases the GIL)
    if workers > 1 and len(encode_specs) > 1:
        with ThreadPoolExecutor(max_workers=workers) as ex:
            payload = list(ex.map(_encode_item_payload, encode_specs))
    else:
        payload = [_encode_item_payload(sp) for sp in encode_specs]

    t_encode_done = time.perf_counter()

    old_short = args.baseline_label or (args.baseline_ref if not args.baseline_dir else "Antes")
    new_short = args.cand_label
    next_short = args.cand2_label or ("4.3" if has_next else None)
    default_title = (
        f"xBRZ Crisp Studio ({old_short} vs {new_short} vs {next_short})"
        if has_next else f"xBRZ Crisp Studio ({old_short} → {new_short})"
    )
    meta = {
        "title": args.title or default_title,
        "oldShort": old_short,
        "oldLabel": f"Crisp ({old_short})",
        "newShort": new_short,
        "newLabel": f"Crisp ({new_short})",
        "xbrzShort": "xBRZ 1.9",
        "xbrzLabel": "xBRZ 1.9",
    }
    if has_next and next_short:
        meta["nextShort"] = next_short
        meta["nextLabel"] = f"Crisp ({next_short})"

    out_path = Path(args.out)
    _, kept = assemble_html(Path(args.template), payload, meta, out_path, budget_kb=args.desktop_budget)
    if args.data_out:
        clean_kept = [{k: v for k, v in it.items() if not k.startswith("_")} for it in kept]
        data_json = "[\n" + ",\n".join(json.dumps(it, separators=(",", ":")) for it in clean_kept) + "\n]"
        Path(args.data_out).write_text(data_json, encoding="utf-8")
    t_end = time.perf_counter()
    print(
        f"Wrote {out_path} ({out_path.stat().st_size / 1024:.1f} KB, {len(kept)} items) — node --check OK! "
        f"[render/load {t_render_done - t_render_start:.2f}s | webp {t_encode_done - t_render_done:.2f}s | total {t_end - t_start:.2f}s]"
    )


if __name__ == "__main__":
    main()
