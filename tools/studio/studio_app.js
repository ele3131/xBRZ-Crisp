(function () {
  "use strict";

  const emptyStateEl = document.getElementById("empty-state");
  let bootstrapped = false;

  window.addEventListener("error", function (ev) {
    const msg = String((ev && ev.message) || ev || "");
    if (msg.indexOf("ResizeObserver") !== -1) return;
    if (!bootstrapped && emptyStateEl) {
      emptyStateEl.hidden = false;
      emptyStateEl.innerHTML =
        "<div><strong>Erro ao carregar comparador</strong><span>" +
        msg.replace(/[<>&]/g, function (c) { return c === "<" ? "&lt;" : c === ">" ? "&gt;" : "&amp;"; }) +
        "</span></div>";
    }
  });

  function readJsonScript(id, fallback) {
    const el = document.getElementById(id);
    if (!el) return fallback;
    const txt = (el.textContent || "").trim();
    if (!txt || txt.indexOf("/*__STUDIO_") === 0) return fallback;
    try {
      return JSON.parse(txt);
    } catch (_e) {
      return null;
    }
  }

  const RAW_META = readJsonScript("studio-meta", {});
  const RAW_DATA = readJsonScript("studio-data", []);
  if (RAW_DATA === null || !Array.isArray(RAW_DATA)) {
    if (emptyStateEl) {
      emptyStateEl.hidden = false;
      emptyStateEl.innerHTML =
        "<div><strong>Arquivo HTML incompleto / truncado no download</strong>" +
        "<span>Tente baixar novamente ou abrir em outro navegador.</span></div>";
    }
    return;
  }

  // Safe localStorage wrapper (never throws in sandboxed / opaque-origin iframes)
  const safeStorage = {
    get: function (k) {
      try { return window.localStorage ? window.localStorage.getItem(k) : null; } catch (_e) { return null; }
    },
    set: function (k, v) {
      try { if (window.localStorage) window.localStorage.setItem(k, v); } catch (_e) {}
    }
  };

  // Pure printable-ASCII Base85 decoder (RFC 1924 with '<' mapped to "'")
  const B85_ALPH = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#$%&()*+-;'=>?@^_`{|}~";
  const B85_DEC = new Int8Array(128).fill(-1);
  for (let i = 0; i < B85_ALPH.length; i++) B85_DEC[B85_ALPH.charCodeAt(i)] = i;

  function b85Decode(s) {
    const len = s.length;
    const full = Math.floor(len / 5);
    const rem = len - full * 5;
    const outLen = full * 4 + (rem ? rem - 1 : 0);
    const out = new Uint8Array(outLen);
    let si = 0, oi = 0;
    for (let i = 0; i < full; i++) {
      const v =
        (((B85_DEC[s.charCodeAt(si)] * 85 + B85_DEC[s.charCodeAt(si + 1)]) * 85 +
          B85_DEC[s.charCodeAt(si + 2)]) * 85 +
          B85_DEC[s.charCodeAt(si + 3)]) * 85 +
        B85_DEC[s.charCodeAt(si + 4)];
      si += 5;
      out[oi++] = (v >>> 24) & 255;
      out[oi++] = (v >>> 16) & 255;
      out[oi++] = (v >>> 8) & 255;
      out[oi++] = v & 255;
    }
    if (rem) {
      let v = 0;
      for (let j = 0; j < rem; j++) v = v * 85 + B85_DEC[s.charCodeAt(si + j)];
      for (let j = rem; j < 5; j++) v = v * 85 + 84;
      if (rem >= 2) out[oi++] = (v >>> 24) & 255;
      if (rem >= 3) out[oi++] = (v >>> 16) & 255;
      if (rem >= 4) out[oi++] = (v >>> 8) & 255;
    }
    return out;
  }

  function bytesToBase64(bytes) {
    let bin = "";
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
      bin += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
    }
    return btoa(bin);
  }

  function resolveMediaUrl(specStr, urlBag) {
    if (!specStr) return "";
    if (specStr.indexOf("data:") === 0) return specStr;
    if (specStr.indexOf("w85:") === 0) {
      const bytes = b85Decode(specStr.slice(4));
      try {
        const url = URL.createObjectURL(new Blob([bytes], { type: "image/webp" }));
        if (urlBag) urlBag.push(url);
        return url;
      } catch (_e) {
        return "data:image/webp;base64," + bytesToBase64(bytes);
      }
    }
    return specStr;
  }

  function parsePatchSpec(val, w6, h6) {
    if (!val) return null;
    if (Array.isArray(val) && val.length >= 5) {
      return { x: val[0], y: val[1], w: val[2], h: val[3], src: val[4] };
    }
    if (typeof val === "string") {
      return { x: 0, y: 0, w: w6, h: h6, src: val };
    }
    return null;
  }

  const STORAGE_KEY = "xbrz_crisp_studio_v4_pins";
  const DRAG_THRESHOLD = 6;
  const MAX_CACHED_SCENES = 6;
  const META = (RAW_META && typeof RAW_META === "object") ? RAW_META : {};
  const HAS_NEXT = !!(META.nextShort || META.nextLabel);

  const LAYERS = {
    orig: { label: "Original 1×", short: "Orig 1×", color: "#b88cff" },
    xbrz: { label: META.xbrzLabel || "xBRZ 1.9", short: META.xbrzShort || "xBRZ 1.9", color: "#58a6ff" },
    old:  { label: META.oldLabel  || "Crisp (Antes)", short: META.oldShort || "Antes", color: "#ff8672" },
    new:  { label: META.newLabel  || "Crisp Novo (Depois)", short: META.newShort || "Novo", color: "#3fd278" },
    diff: { label: "Mapa Diff", short: "Diff", color: "#ff5ca8" }
  };
  if (HAS_NEXT) {
    LAYERS.next = { label: META.nextLabel || "Crisp (Próx)", short: META.nextShort || "Próx", color: "#38e8ff" };
  }

  if (META.title) {
    document.title = META.title;
    const brandEl = document.querySelector(".brand-title");
    if (brandEl) brandEl.textContent = META.title;
  }

  function updateLayerBtn(key, kbd) {
    const btn = document.querySelector('.layer-btn[data-layer="' + key + '"]');
    if (!btn || !LAYERS[key]) return;
    btn.hidden = false;
    btn.title = LAYERS[key].label + " (Tecla " + kbd + ")";
    if (key === "diff") {
      btn.innerHTML =
        '<span class="dot" style="background:var(--c-diff)"></span>' +
        LAYERS[key].short +
        '<span class="diff-badge" id="dock-diff-badge" hidden>0</span>' +
        '<span class="kbd">' + kbd + "</span>";
    } else {
      btn.innerHTML =
        '<span class="dot" style="background:var(--c-' + key + ')"></span>' +
        LAYERS[key].short +
        '<span class="kbd">' + kbd + "</span>";
    }
  }
  if (META.oldShort || META.oldLabel) updateLayerBtn("old", "3");
  if (META.newShort || META.newLabel) updateLayerBtn("new", "4");
  if (META.xbrzShort || META.xbrzLabel) updateLayerBtn("xbrz", "2");
  if (HAS_NEXT) {
    updateLayerBtn("next", "5");
    updateLayerBtn("diff", "6");
  }
  document.querySelectorAll(".pair-chip").forEach(function (chip) {
    const a = chip.getAttribute("data-a"), b = chip.getAttribute("data-b");
    if ((a === "next" || b === "next") && HAS_NEXT) chip.hidden = false;
    if (LAYERS[a] && LAYERS[b]) {
      chip.textContent = LAYERS[a].short + " ↔ " + LAYERS[b].short;
      chip.title = "Alternar entre " + LAYERS[a].label + " e " + LAYERS[b].label + " ao clicar na imagem";
    }
  });

  // Normalize incoming items cleanly
  const ITEMS = RAW_DATA.map(function (raw, idx) {
    const ox = Number.isFinite(raw.ox) ? raw.ox : 0;
    const oy = Number.isFinite(raw.oy) ? raw.oy : 0;
    const w1 = Math.max(1, Number(raw.w1) || 1);
    const h1 = Math.max(1, Number(raw.h1) || 1);
    const w6 = w1 * 6;
    const h6 = h1 * 6;
    const sceneId = raw.sceneId || raw.id || ("scene_" + idx);
    const id = raw.id || (sceneId + "_" + idx);
    return {
      idx: idx,
      id: String(id),
      cat: raw.cat === "gs" ? "gs" : "other",
      sceneId: String(sceneId),
      title: raw.title || sceneId,
      badge: raw.badge || "",
      note: raw.note || "",
      ox: ox,
      oy: oy,
      w1: w1,
      h1: h1,
      w6: w6,
      h6: h6,
      dpx: Number.isFinite(raw.dpx) ? raw.dpx : 0,
      dpxPairs: (raw.dpxPairs && typeof raw.dpxPairs === "object") ? raw.dpxPairs : null,
      autoSpots: Array.isArray(raw.autoSpots) ? raw.autoSpots : [],
      orig: raw.orig || "",
      new: raw.new || "",
      newPatch: parsePatchSpec(raw.newPatch, w6, h6),
      old: raw.old || "",
      oldPatch: parsePatchSpec(raw.oldPatch, w6, h6),
      xbrz: raw.xbrz || "",
      xbrzPatch: parsePatchSpec(raw.xbrzPatch, w6, h6),
      next: raw.next || "",
      nextPatch: parsePatchSpec(raw.nextPatch, w6, h6),
      diff: raw.diff || ""
    };
  });

  // State
  const state = {
    filter: "gs",
    itemIdx: 0,
    activeLayer: "new",
    pairA: "old",
    pairB: "new",
    holdingOrig: false,
    pinMode: false,
    showGrid: false,
    drawerOpen: window.innerWidth >= 860,
    scale: 1,
    panX: 0,
    panY: 0,
    hoverPixel: null,
    selectedPinUid: null,
    activeSpotIdx: -1,
    pulseTarget: null,
    pins: [],
    clearConfirmTimer: null
  };

  // LRU scene image cache: itemId -> entry
  const imgCache = new Map();
  let idlePreloadHandle = 0;

  // DOM helpers
  const $ = function (id) { return document.getElementById(id); };
  const stageEl = $("stage");
  const canvas = $("stage-canvas");
  const ctx = canvas.getContext("2d", { alpha: false });
  const pinLayerEl = $("pin-layer");
  const sceneStripEl = $("scene-strip");
  const sceneNoteEl = $("scene-note");
  const sceneMetaEl = $("scene-meta");
  const autoSpotsEl = $("autospots");
  const statusPillEl = $("status-pill");
  const statusDotEl = $("status-dot");
  const statusNameEl = $("status-name");
  const statusHintEl = $("status-hint");
  const coordSwatchEl = $("coord-swatch");
  const coordXyEl = $("coord-xy");
  const coordZoomEl = $("coord-zoom");
  const loadingPillEl = $("loading-pill");
  const loadingTextEl = $("loading-text");
  const zoomValEl = $("zoom-val");
  const pinsPanelEl = $("pins-panel");
  const sheetScrimEl = $("sheet-scrim");
  const pinsListEl = $("pins-list");
  const pinCountEl = $("pin-count");
  const panelPinCountEl = $("panel-pin-count");
  const btnDrawerEl = $("btn-drawer");
  const btnPinModeEl = $("btn-pin-mode");
  const btnGridEl = $("btn-grid");
  const btnHoldOrigEl = $("btn-hold-orig");
  const btnClearPinsEl = $("btn-clear-pins");
  const toastEl = $("toast");
  const copyModalEl = $("copy-modal");
  const copyTextareaEl = $("copy-textarea");
  const helpModalEl = $("help-modal");

  let animRaf = 0;
  let pulseRaf = 0;
  let toastTimer = 0;
  let stageW = 1, stageH = 1, dpr = 1;

  function isMobile() { return window.innerWidth < 860; }
  function currentItem() { return ITEMS[state.itemIdx] || null; }
  function displayedLayer() { return state.holdingOrig ? "orig" : state.activeLayer; }
  function visibleItems() {
    if (state.filter === "all") return ITEMS;
    return ITEMS.filter(function (it) { return it.cat === state.filter; });
  }

  function showToast(msg) {
    toastEl.textContent = msg;
    toastEl.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { toastEl.classList.remove("show"); }, 2200);
  }

  function formatCompactCount(n) {
    if (n >= 10000) return (n / 1000).toFixed(1) + "k";
    return String(n);
  }

  // Persistence
  function loadPins() {
    const raw = safeStorage.get(STORAGE_KEY);
    if (!raw) return;
    try {
      const parsed = JSON.parse(raw);
      if (!Array.isArray(parsed)) return;
      state.pins = parsed.filter(function (p) {
        return p && typeof p.sceneId === "string" && Number.isFinite(p.x) && Number.isFinite(p.y);
      }).map(function (p, i) {
        return {
          uid: p.uid || ("pin_" + Date.now() + "_" + i),
          itemId: p.itemId || "",
          sceneId: p.sceneId,
          sceneTitle: p.sceneTitle || p.sceneId,
          x: Math.round(p.x),
          y: Math.round(p.y),
          lx: Number.isFinite(p.lx) ? Math.round(p.lx) : 0,
          ly: Number.isFinite(p.ly) ? Math.round(p.ly) : 0,
          note: typeof p.note === "string" ? p.note : ""
        };
      });
    } catch (_e) {
      state.pins = [];
    }
  }

  function savePins() {
    try {
      safeStorage.set(STORAGE_KEY, JSON.stringify(state.pins));
    } catch (_e) {}
  }

  function pinLocalCoordsOnItem(pin, item) {
    if (!item) return null;
    if (pin.itemId === item.id) {
      const lx = pin.x - item.ox;
      const ly = pin.y - item.oy;
      if (lx >= 0 && lx < item.w1 && ly >= 0 && ly < item.h1) return { lx: lx, ly: ly };
      if (pin.lx >= 0 && pin.lx < item.w1 && pin.ly >= 0 && pin.ly < item.h1) return { lx: pin.lx, ly: pin.ly };
      return null;
    }
    if (pin.sceneId === item.sceneId) {
      const lx = pin.x - item.ox;
      const ly = pin.y - item.oy;
      if (lx >= 0 && lx < item.w1 && ly >= 0 && ly < item.h1) return { lx: lx, ly: ly };
    }
    return null;
  }

  function pinsForItem(item) {
    if (!item) return [];
    const out = [];
    for (let i = 0; i < state.pins.length; i++) {
      const pin = state.pins[i];
      const loc = pinLocalCoordsOnItem(pin, item);
      if (loc) out.push({ pin: pin, num: i + 1, lx: loc.lx, ly: loc.ly });
    }
    return out;
  }

  // Image Lazy Decoder + LRU Eviction
  function isImgReady(img) {
    if (!img) return false;
    if (typeof HTMLCanvasElement !== "undefined" && img instanceof HTMLCanvasElement) {
      return img.width > 0 && img.height > 0;
    }
    return !!img.complete && img.naturalWidth > 0;
  }

  function releaseEntry(entry) {
    if (!entry) return;
    if (entry._urls) {
      for (let i = 0; i < entry._urls.length; i++) {
        try { URL.revokeObjectURL(entry._urls[i]); } catch (_e) {}
      }
      entry._urls.length = 0;
    }
    ["new", "old", "xbrz", "next", "diff"].forEach(function (k) {
      const v = entry[k];
      if (v && typeof HTMLCanvasElement !== "undefined" && v instanceof HTMLCanvasElement) {
        v.width = 0;
        v.height = 0;
      }
    });
    if (entry._diffs) {
      Object.keys(entry._diffs).forEach(function (dk) {
        const c = entry._diffs[dk];
        if (c && typeof HTMLCanvasElement !== "undefined" && c instanceof HTMLCanvasElement) {
          c.width = 0;
          c.height = 0;
        }
      });
    }
  }

  function evictLRUIfNeeded(keepId) {
    while (imgCache.size > MAX_CACHED_SCENES) {
      let victimKey = null;
      for (const k of imgCache.keys()) {
        if (k !== keepId) { victimKey = k; break; }
      }
      if (!victimKey) break;
      const ent = imgCache.get(victimKey);
      imgCache.delete(victimKey);
      releaseEntry(ent);
    }
  }

  function getOrCreateEntry(item) {
    let entry = imgCache.get(item.id);
    if (entry) {
      // Refresh LRU position
      imgCache.delete(item.id);
      imgCache.set(item.id, entry);
      return entry;
    }
    entry = { _urls: [], _started: {}, _diffs: {}, _origPixels: null };
    imgCache.set(item.id, entry);
    evictLRUIfNeeded(item.id);
    return entry;
  }

  function getOrigPixelRGB(item, lx, ly) {
    const entry = imgCache.get(item.id);
    if (!entry || !isImgReady(entry.orig)) return null;
    if (!entry._origPixels) {
      try {
        const oc = document.createElement("canvas");
        oc.width = item.w1;
        oc.height = item.h1;
        const octx = oc.getContext("2d", { willReadFrequently: true });
        octx.imageSmoothingEnabled = false;
        octx.drawImage(entry.orig, 0, 0, item.w1, item.h1);
        entry._origPixels = octx.getImageData(0, 0, item.w1, item.h1).data;
        oc.width = 0;
        oc.height = 0;
      } catch (_e) {
        return null;
      }
    }
    const idx = (ly * item.w1 + lx) * 4;
    const d = entry._origPixels;
    if (idx < 0 || idx + 2 >= d.length) return null;
    return [d[idx], d[idx + 1], d[idx + 2]];
  }

  function loadRawImage(entry, slotKey, mediaSpec, onReady) {
    if (!mediaSpec || entry._started[slotKey]) return;
    entry._started[slotKey] = true;
    const im = new Image();
    im.decoding = "async";
    entry[slotKey] = im;
    im.onload = onReady;
    im.onerror = onReady;
    im.src = resolveMediaUrl(mediaSpec, entry._urls);
  }

  function tryCompositeNew(entry, item) {
    if (isImgReady(entry.new)) return true;
    if (item.new) return false;
    if (!item.newPatch) {
      if (isImgReady(entry.orig)) {
        entry.new = entry.orig;
        return true;
      }
      return false;
    }
    if (isImgReady(entry.orig) && isImgReady(entry._newPatch)) {
      const c = document.createElement("canvas");
      c.width = item.w6;
      c.height = item.h6;
      const cctx = c.getContext("2d");
      cctx.imageSmoothingEnabled = false;
      cctx.drawImage(entry.orig, 0, 0, item.w6, item.h6);
      cctx.drawImage(entry._newPatch, item.newPatch.x, item.newPatch.y, item.newPatch.w, item.newPatch.h);
      entry.new = c;
      entry._newPatch = null;
      return true;
    }
    return false;
  }

  function tryCompositeDerived(entry, item, key, patchField, privKey) {
    if (isImgReady(entry[key])) return true;
    if (item[key]) return false;
    const pspec = item[patchField];
    if (!pspec) {
      if (isImgReady(entry.new)) {
        entry[key] = entry.new;
        return true;
      }
      return false;
    }
    if (isImgReady(entry.new) && isImgReady(entry[privKey])) {
      const c = document.createElement("canvas");
      c.width = item.w6;
      c.height = item.h6;
      const cctx = c.getContext("2d");
      cctx.imageSmoothingEnabled = false;
      cctx.drawImage(entry.new, 0, 0, item.w6, item.h6);
      cctx.drawImage(entry[privKey], pspec.x, pspec.y, pspec.w, pspec.h);
      entry[key] = c;
      entry[privKey] = null;
      return true;
    }
    return false;
  }

  function onAssetLoaded(item, entry) {
    tryCompositeNew(entry, item);
    tryCompositeDerived(entry, item, "old", "oldPatch", "_oldPatch");
    tryCompositeDerived(entry, item, "xbrz", "xbrzPatch", "_xbrzPatch");
    if (HAS_NEXT) tryCompositeDerived(entry, item, "next", "nextPatch", "_nextPatch");
    if (currentItem() && currentItem().id === item.id) {
      drawStage();
      updateCoordHUD();
    }
  }

  function requestLayer(item, layerKey) {
    if (!item) return null;
    const entry = getOrCreateEntry(item);
    const cb = function () { onAssetLoaded(item, entry); };

    if (layerKey === "orig") {
      loadRawImage(entry, "orig", item.orig, cb);
      return entry;
    }
    if (layerKey === "new") {
      if (item.new) {
        loadRawImage(entry, "new", item.new, cb);
      } else {
        loadRawImage(entry, "orig", item.orig, cb);
        if (item.newPatch) loadRawImage(entry, "_newPatch", item.newPatch.src, cb);
        tryCompositeNew(entry, item);
      }
      return entry;
    }
    if (layerKey === "old" || layerKey === "xbrz" || layerKey === "next") {
      const patchField = layerKey + "Patch";
      const privKey = "_" + layerKey + "Patch";
      if (item[layerKey]) {
        loadRawImage(entry, layerKey, item[layerKey], cb);
      } else {
        requestLayer(item, "new");
        if (item[patchField]) loadRawImage(entry, privKey, item[patchField].src, cb);
        tryCompositeDerived(entry, item, layerKey, patchField, privKey);
      }
      return entry;
    }
    if (layerKey === "diff") {
      if (item.diff) {
        loadRawImage(entry, "diff", item.diff, cb);
      } else {
        requestLayer(item, state.pairA);
        requestLayer(item, state.pairB);
      }
      return entry;
    }
    return entry;
  }

  function scheduleIdlePreload(item) {
    if (idlePreloadHandle) {
      if (typeof cancelIdleCallback === "function") cancelIdleCallback(idlePreloadHandle);
      else clearTimeout(idlePreloadHandle);
      idlePreloadHandle = 0;
    }
    const work = function () {
      idlePreloadHandle = 0;
      const cur = currentItem();
      if (!cur || cur.id !== item.id) return;
      requestLayer(cur, "orig");
      requestLayer(cur, "old");
      requestLayer(cur, "xbrz");
      if (HAS_NEXT) requestLayer(cur, "next");
    };
    if (typeof requestIdleCallback === "function") {
      idlePreloadHandle = requestIdleCallback(work, { timeout: 350 });
    } else {
      idlePreloadHandle = setTimeout(work, 120);
    }
  }

  function ensureDiffCanvas(entry, item) {
    if (!entry || !item) return false;
    if (item.diff) return isImgReady(entry.diff);
    const kA = (state.pairA && LAYERS[state.pairA]) ? state.pairA : "old";
    const kB = (state.pairB && LAYERS[state.pairB]) ? state.pairB : "new";
    const dKey = kA + "_" + kB;
    if (entry._diffs[dKey]) {
      entry.diff = entry._diffs[dKey];
      return true;
    }
    requestLayer(item, kA);
    requestLayer(item, kB);
    const imgA = entry[kA];
    const imgB = entry[kB];
    if (!isImgReady(imgA) || !isImgReady(imgB)) return false;

    const w = item.w6;
    const h = item.h6;
    const cB = document.createElement("canvas");
    cB.width = w;
    cB.height = h;
    const bctx = cB.getContext("2d", { willReadFrequently: true });
    bctx.imageSmoothingEnabled = false;
    bctx.drawImage(imgB, 0, 0, w, h);
    const bData = bctx.getImageData(0, 0, w, h);
    const bd = bData.data;

    let ad = null;
    if (imgA !== imgB) {
      const cA = document.createElement("canvas");
      cA.width = w;
      cA.height = h;
      const actx = cA.getContext("2d", { willReadFrequently: true });
      actx.imageSmoothingEnabled = false;
      actx.drawImage(imgA, 0, 0, w, h);
      ad = actx.getImageData(0, 0, w, h).data;
      cA.width = 0;
      cA.height = 0;
    }

    for (let i = 0; i < bd.length; i += 4) {
      if (ad && (ad[i] !== bd[i] || ad[i + 1] !== bd[i + 1] || ad[i + 2] !== bd[i + 2])) {
        bd[i] = 255;
        bd[i + 1] = 55;
        bd[i + 2] = 130;
        bd[i + 3] = 255;
      } else {
        bd[i] = (bd[i] * 115) >> 8;
        bd[i + 1] = (bd[i + 1] * 115) >> 8;
        bd[i + 2] = (bd[i + 2] * 115) >> 8;
        bd[i + 3] = 255;
      }
    }
    bctx.putImageData(bData, 0, 0);
    entry._diffs[dKey] = cB;
    entry.diff = cB;
    return true;
  }

  // Coordinate conversions
  function screenToWorld(sx, sy) {
    return { wx: (sx - state.panX) / state.scale, wy: (sy - state.panY) / state.scale };
  }
  function worldToScreen(wx, wy) {
    return { sx: wx * state.scale + state.panX, sy: wy * state.scale + state.panY };
  }
  function screenToNativePixel(sx, sy) {
    const item = currentItem();
    if (!item) return null;
    const w = screenToWorld(sx, sy);
    const lx = Math.floor(w.wx / 6);
    const ly = Math.floor(w.wy / 6);
    if (lx < 0 || ly < 0 || lx >= item.w1 || ly >= item.h1) return null;
    return { lx: lx, ly: ly, gx: item.ox + lx, gy: item.oy + ly };
  }

  function computeFitScale(item) {
    if (!item) return 1;
    const pad = isMobile() ? 20 : 44;
    const availW = Math.max(60, stageW - pad * 2);
    const availH = Math.max(60, stageH - pad * 2);
    return Math.min(availW / item.w6, availH / item.h6);
  }
  function clampScale(s, item) {
    const fit = computeFitScale(item);
    const minS = Math.min(0.25, fit * 0.5);
    return Math.max(minS, Math.min(24, s));
  }
  function stopAnim() {
    if (animRaf) { cancelAnimationFrame(animRaf); animRaf = 0; }
  }

  function fitView(animate) {
    const item = currentItem();
    if (!item) return;
    const s = clampScale(computeFitScale(item), item);
    const px = (stageW - item.w6 * s) * 0.5;
    const py = (stageH - item.h6 * s) * 0.5;
    if (animate) {
      animateCamera(s, px, py);
    } else {
      stopAnim();
      state.scale = s;
      state.panX = px;
      state.panY = py;
      updateZoomUI();
      drawStage();
      renderStagePins();
    }
  }

  function setScaleAround(newScale, anchorSx, anchorSy) {
    const item = currentItem();
    if (!item) return;
    stopAnim();
    const clamped = clampScale(newScale, item);
    const w = screenToWorld(anchorSx, anchorSy);
    state.scale = clamped;
    state.panX = anchorSx - w.wx * clamped;
    state.panY = anchorSy - w.wy * clamped;
    updateZoomUI();
    drawStage();
    renderStagePins();
  }

  function zoomStep(factor) { setScaleAround(state.scale * factor, stageW * 0.5, stageH * 0.5); }
  function setOneToOne() {
    const item = currentItem();
    if (!item) return;
    const px = (stageW - item.w6) * 0.5;
    const py = (stageH - item.h6) * 0.5;
    animateCamera(1, px, py);
  }

  function animateCamera(targetScale, targetPanX, targetPanY) {
    stopAnim();
    const startScale = state.scale, startPanX = state.panX, startPanY = state.panY;
    const t0 = performance.now();
    const dur = 220;
    function tick(now) {
      const u = Math.min(1, (now - t0) / dur);
      const ease = 1 - Math.pow(1 - u, 3);
      state.scale = startScale + (targetScale - startScale) * ease;
      state.panX = startPanX + (targetPanX - startPanX) * ease;
      state.panY = startPanY + (targetPanY - startPanY) * ease;
      updateZoomUI();
      drawStage();
      renderStagePins();
      if (u < 1) animRaf = requestAnimationFrame(tick);
      else animRaf = 0;
    }
    animRaf = requestAnimationFrame(tick);
  }

  function focusNativePixel(lx, ly, showPulse) {
    const item = currentItem();
    if (!item) return;
    const clx = Math.max(0, Math.min(item.w1 - 1, lx));
    const cly = Math.max(0, Math.min(item.h1 - 1, ly));
    const fit = computeFitScale(item);
    const ideal = Math.max(fit * 2.4, 5.5);
    const targetScale = clampScale(Math.max(state.scale, Math.min(10, ideal)), item);
    const wx = (clx + 0.5) * 6;
    const wy = (cly + 0.5) * 6;
    animateCamera(targetScale, stageW * 0.5 - wx * targetScale, stageH * 0.5 - wy * targetScale);
    if (showPulse) {
      state.pulseTarget = { lx: clx, ly: cly, startTime: performance.now() };
      runPulseLoop();
    }
  }

  function runPulseLoop() {
    if (pulseRaf) cancelAnimationFrame(pulseRaf);
    function step(now) {
      if (!state.pulseTarget) { pulseRaf = 0; return; }
      if (now - state.pulseTarget.startTime > 1200) {
        state.pulseTarget = null;
        drawStage();
        pulseRaf = 0;
        return;
      }
      drawStage();
      pulseRaf = requestAnimationFrame(step);
    }
    pulseRaf = requestAnimationFrame(step);
  }

  // Canvas Resize & Render
  function resizeCanvas(preserveCenter) {
    const rect = stageEl.getBoundingClientRect();
    const newW = Math.max(1, rect.width);
    const newH = Math.max(1, rect.height);
    const newDpr = Math.min(window.devicePixelRatio || 1, 3);
    let centerWorld = null;
    if (preserveCenter && stageW > 1 && stageH > 1 && currentItem()) {
      centerWorld = screenToWorld(stageW * 0.5, stageH * 0.5);
    }
    stageW = newW;
    stageH = newH;
    dpr = newDpr;
    const bw = Math.round(stageW * dpr);
    const bh = Math.round(stageH * dpr);
    if (canvas.width !== bw || canvas.height !== bh) {
      canvas.width = bw;
      canvas.height = bh;
    }
    if (centerWorld) {
      state.panX = stageW * 0.5 - centerWorld.wx * state.scale;
      state.panY = stageH * 0.5 - centerWorld.wy * state.scale;
    }
    drawStage();
    renderStagePins();
  }

  function drawStage() {
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = "#06080c";
    ctx.fillRect(0, 0, stageW, stageH);

    const item = currentItem();
    if (!item) {
      loadingPillEl.hidden = true;
      return;
    }

    const layerKey = displayedLayer();
    const entry = requestLayer(item, layerKey);
    let targetReady = false;
    let img = null;
    if (layerKey === "diff") {
      targetReady = ensureDiffCanvas(entry, item);
      img = targetReady ? entry.diff : (isImgReady(entry.new) ? entry.new : entry.orig);
    } else {
      targetReady = isImgReady(entry && entry[layerKey]);
      img = targetReady ? entry[layerKey] : ((entry && isImgReady(entry.new) && entry.new) || (entry && entry.orig));
    }

    if (!targetReady) {
      loadingTextEl.textContent = "Carregando " + (LAYERS[layerKey] ? LAYERS[layerKey].short : layerKey) + "…";
      loadingPillEl.hidden = false;
    } else {
      loadingPillEl.hidden = true;
    }

    const dx = state.panX;
    const dy = state.panY;
    const dw = item.w6 * state.scale;
    const dh = item.h6 * state.scale;

    ctx.fillStyle = "#000000";
    ctx.fillRect(Math.floor(dx) - 1, Math.floor(dy) - 1, Math.ceil(dw) + 2, Math.ceil(dh) + 2);

    if (isImgReady(img)) {
      ctx.imageSmoothingEnabled = false;
      ctx.drawImage(img, dx, dy, dw, dh);
    }

    ctx.strokeStyle = "rgba(255, 255, 255, 0.14)";
    ctx.lineWidth = 1;
    ctx.strokeRect(Math.floor(dx) + 0.5, Math.floor(dy) + 0.5, Math.round(dw) - 1, Math.round(dh) - 1);

    const pxStep = 6 * state.scale;
    if (state.showGrid && pxStep >= 5) {
      const alpha = pxStep < 9 ? 0.14 : (pxStep < 18 ? 0.22 : 0.28);
      ctx.save();
      ctx.beginPath();
      ctx.rect(dx, dy, dw, dh);
      ctx.clip();
      const xStart = Math.max(0, Math.floor((0 - dx) / pxStep));
      const xEnd = Math.min(item.w1, Math.ceil((stageW - dx) / pxStep));
      const yStart = Math.max(0, Math.floor((0 - dy) / pxStep));
      const yEnd = Math.min(item.h1, Math.ceil((stageH - dy) / pxStep));
      ctx.beginPath();
      for (let gx = xStart; gx <= xEnd; gx++) {
        const sx = Math.round(dx + gx * pxStep) + 0.5;
        ctx.moveTo(sx, Math.max(0, dy));
        ctx.lineTo(sx, Math.min(stageH, dy + dh));
      }
      for (let gy = yStart; gy <= yEnd; gy++) {
        const sy = Math.round(dy + gy * pxStep) + 0.5;
        ctx.moveTo(Math.max(0, dx), sy);
        ctx.lineTo(Math.min(stageW, dx + dw), sy);
      }
      ctx.strokeStyle = "rgba(255, 255, 255, " + alpha + ")";
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.restore();
    }

    const scenePins = pinsForItem(item);
    for (let i = 0; i < scenePins.length; i++) {
      const sp = scenePins[i];
      const rx = dx + sp.lx * pxStep;
      const ry = dy + sp.ly * pxStep;
      const isSel = sp.pin.uid === state.selectedPinUid;
      if (pxStep >= 5) {
        ctx.save();
        ctx.strokeStyle = isSel ? "rgba(240, 180, 41, 0.95)" : "rgba(255, 59, 92, 0.9)";
        ctx.lineWidth = isSel ? 2 : 1.5;
        ctx.strokeRect(rx + 0.5, ry + 0.5, Math.max(2, pxStep - 1), Math.max(2, pxStep - 1));
        ctx.restore();
      }
    }

    if (state.hoverPixel && (state.pinMode || pxStep >= 14)) {
      const hp = state.hoverPixel;
      const rx = dx + hp.lx * pxStep;
      const ry = dy + hp.ly * pxStep;
      ctx.save();
      ctx.strokeStyle = state.pinMode ? "rgba(255, 59, 92, 0.95)" : "rgba(255, 255, 255, 0.42)";
      ctx.lineWidth = state.pinMode ? 2 : 1;
      ctx.strokeRect(
        Math.round(rx) + 0.5,
        Math.round(ry) + 0.5,
        Math.max(2, Math.round(pxStep) - 1),
        Math.max(2, Math.round(pxStep) - 1)
      );
      if (state.pinMode) {
        ctx.fillStyle = "rgba(255, 59, 92, 0.16)";
        ctx.fillRect(rx, ry, pxStep, pxStep);
      }
      ctx.restore();
    }

    if (state.pulseTarget) {
      const elapsed = performance.now() - state.pulseTarget.startTime;
      const t = Math.min(1, elapsed / 1200);
      const cx = dx + (state.pulseTarget.lx + 0.5) * pxStep;
      const cy = dy + (state.pulseTarget.ly + 0.5) * pxStep;
      const r = 10 + t * 34;
      const op = (1 - t) * 0.95;
      ctx.save();
      ctx.beginPath();
      ctx.arc(cx, cy, r, 0, Math.PI * 2);
      ctx.strokeStyle = "rgba(240, 180, 41, " + op.toFixed(3) + ")";
      ctx.lineWidth = 3;
      ctx.stroke();
      ctx.strokeStyle = "rgba(240, 180, 41, " + Math.min(1, (1 - t) * 1.4).toFixed(3) + ")";
      ctx.lineWidth = 2;
      ctx.strokeRect(
        dx + state.pulseTarget.lx * pxStep,
        dy + state.pulseTarget.ly * pxStep,
        Math.max(4, pxStep),
        Math.max(4, pxStep)
      );
      ctx.restore();
    }
  }

  function renderStagePins() {
    const item = currentItem();
    pinLayerEl.innerHTML = "";
    if (!item) return;
    const scenePins = pinsForItem(item);
    const pxStep = 6 * state.scale;
    const ringSize = Math.max(20, Math.min(44, Math.round(pxStep * 1.15)));
    for (let i = 0; i < scenePins.length; i++) {
      const sp = scenePins[i];
      const pos = worldToScreen((sp.lx + 0.5) * 6, (sp.ly + 0.5) * 6);
      if (pos.sx < -50 || pos.sy < -50 || pos.sx > stageW + 50 || pos.sy > stageH + 50) continue;
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "pin-marker" + (sp.pin.uid === state.selectedPinUid ? " selected" : "");
      btn.style.left = pos.sx.toFixed(1) + "px";
      btn.style.top = pos.sy.toFixed(1) + "px";
      btn.title = "#" + sp.num + " (" + sp.pin.x + ", " + sp.pin.y + ")" + (sp.pin.note ? " — " + sp.pin.note : "");
      const ring = document.createElement("span");
      ring.className = "pin-ring";
      ring.style.width = ringSize + "px";
      ring.style.height = ringSize + "px";
      const badge = document.createElement("span");
      badge.className = "pin-num";
      badge.textContent = String(sp.num);
      btn.appendChild(ring);
      btn.appendChild(badge);
      btn.addEventListener("pointerdown", function (e) { e.stopPropagation(); });
      btn.addEventListener("click", function (e) { e.stopPropagation(); selectPin(sp.pin.uid, true); });
      pinLayerEl.appendChild(btn);
    }
  }

  // UI Updates
  function updateZoomUI() {
    const pct = Math.round(state.scale * 100) + "%";
    zoomValEl.textContent = pct;
    coordZoomEl.textContent = pct;
  }

  function updateCoordHUD() {
    const item = currentItem();
    if (state.hoverPixel && item) {
      const rgb = getOrigPixelRGB(item, state.hoverPixel.lx, state.hoverPixel.ly);
      if (rgb) {
        const hex = "#" +
          ((1 << 24) | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2]).toString(16).slice(1).toUpperCase();
        coordSwatchEl.style.background = hex;
        coordSwatchEl.hidden = false;
        coordXyEl.textContent = "1× (" + state.hoverPixel.gx + "," + state.hoverPixel.gy + ") " + hex;
      } else {
        coordSwatchEl.hidden = true;
        coordXyEl.textContent = "1× (" + state.hoverPixel.gx + ", " + state.hoverPixel.gy + ")";
      }
    } else {
      coordSwatchEl.hidden = true;
      coordXyEl.textContent = item ? (item.w1 + "×" + item.h1 + " nativo") : "1× —";
    }
  }

  function itemDpx(it) {
    if (!it) return 0;
    if (it.dpxPairs) {
      const k1 = state.pairA + "_" + state.pairB;
      const k2 = state.pairB + "_" + state.pairA;
      if (Number.isFinite(it.dpxPairs[k1])) return it.dpxPairs[k1];
      if (Number.isFinite(it.dpxPairs[k2])) return it.dpxPairs[k2];
    }
    return it.dpx;
  }

  function updateDiffDockBadge() {
    const badge = $("dock-diff-badge");
    const item = currentItem();
    if (!badge) return;
    if (!item) { badge.hidden = true; return; }
    const n = itemDpx(item);
    badge.textContent = formatCompactCount(n);
    badge.hidden = false;
  }

  function updateStatusHUD(flash) {
    const k = displayedLayer();
    const meta = LAYERS[k] || LAYERS.new;
    statusDotEl.style.background = meta.color;
    const pairLbl = (LAYERS[state.pairA] && LAYERS[state.pairB])
      ? (LAYERS[state.pairA].short + " ↔ " + LAYERS[state.pairB].short)
      : "";

    if (state.holdingOrig) {
      statusNameEl.textContent = "👁 Original 1×";
      statusHintEl.textContent = "solte para voltar";
      statusPillEl.classList.remove("pin-active");
    } else if (state.pinMode) {
      statusNameEl.textContent = meta.short;
      statusHintEl.textContent = "📍 Clique no pixel para marcar";
      statusPillEl.classList.add("pin-active");
    } else if (k === "diff") {
      statusNameEl.textContent = "Diff · " + pairLbl;
      const item = currentItem();
      statusHintEl.textContent = (item ? itemDpx(item) + " px · " : "") + "Clique p/ sair";
      statusPillEl.classList.remove("pin-active");
    } else {
      statusNameEl.textContent = meta.label;
      const other = (k === state.pairA) ? state.pairB : state.pairA;
      statusHintEl.textContent = "Clique ↔ " + (LAYERS[other] ? LAYERS[other].short : "");
      statusPillEl.classList.remove("pin-active");
    }

    if (flash) {
      statusPillEl.classList.remove("flash");
      void statusPillEl.offsetWidth;
      statusPillEl.classList.add("flash");
      setTimeout(function () { statusPillEl.classList.remove("flash"); }, 150);
    }
  }

  function updateLayerButtons() {
    const cur = displayedLayer();
    $("layer-pills").querySelectorAll("button").forEach(function (b) {
      const active = b.dataset.layer === cur;
      b.classList.toggle("active", active);
      b.setAttribute("aria-pressed", String(active));
    });
    $("pair-presets").querySelectorAll("button").forEach(function (b) {
      const active = b.dataset.a === state.pairA && b.dataset.b === state.pairB;
      b.classList.toggle("active", active);
      b.setAttribute("aria-pressed", String(active));
    });
    updateDiffDockBadge();
  }

  function updateFilterTabs() {
    const gsCnt = ITEMS.filter(function (it) { return it.cat === "gs"; }).length;
    const otherCnt = ITEMS.length - gsCnt;
    $("cnt-gs").textContent = String(gsCnt);
    $("cnt-other").textContent = String(otherCnt);
    $("cnt-all").textContent = String(ITEMS.length);
    ["gs", "other", "all"].forEach(function (f) {
      const btn = $("tab-" + f);
      const active = state.filter === f;
      btn.classList.toggle("active", active);
      btn.setAttribute("aria-selected", String(active));
    });
  }

  function renderSceneStrip() {
    const list = visibleItems();
    sceneStripEl.innerHTML = "";
    const cur = currentItem();
    for (let i = 0; i < list.length; i++) {
      const it = list[i];
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "scene-chip" + (it.cat === "gs" ? " is-gs" : "") + (cur && cur.idx === it.idx ? " active" : "");

      const t = document.createElement("span");
      t.textContent = it.title;
      btn.appendChild(t);

      if (it.badge) {
        const b = document.createElement("span");
        b.className = "chip-badge";
        b.textContent = it.badge;
        btn.appendChild(b);
      }

      const dpxVal = itemDpx(it);
      const d = document.createElement("span");
      d.className = "chip-dpx" + (dpxVal === 0 ? " zero" : "");
      d.textContent = dpxVal > 0 ? (formatCompactCount(dpxVal) + " px") : "0 px";
      btn.appendChild(d);

      const pinCnt = pinsForItem(it).length;
      if (pinCnt > 0) {
        const pc = document.createElement("span");
        pc.className = "chip-pindot";
        pc.textContent = "📍" + pinCnt;
        btn.appendChild(pc);
      }

      btn.addEventListener("click", function () { selectScene(it.idx, true); });
      sceneStripEl.appendChild(btn);

      if (cur && cur.idx === it.idx) {
        requestAnimationFrame(function () {
          btn.scrollIntoView({ behavior: "smooth", block: "nearest", inline: "center" });
        });
      }
    }
  }

  function jumpToAutoSpot(spotIdx) {
    const item = currentItem();
    if (!item || !item.autoSpots || item.autoSpots.length === 0) return;
    const idx = ((spotIdx % item.autoSpots.length) + item.autoSpots.length) % item.autoSpots.length;
    state.activeSpotIdx = idx;
    const spot = item.autoSpots[idx];
    const sx = Number(spot.x) || 0;
    const sy = Number(spot.y) || 0;
    const isGlobal = sx >= item.ox && sx < item.ox + item.w1 && sy >= item.oy && sy < item.oy + item.h1;
    const lx = isGlobal ? (sx - item.ox) : Math.max(0, Math.min(item.w1 - 1, sx));
    const ly = isGlobal ? (sy - item.oy) : Math.max(0, Math.min(item.h1 - 1, sy));
    focusNativePixel(lx, ly, true);
    autoSpotsEl.querySelectorAll(".autospot-btn").forEach(function (b, bi) {
      b.classList.toggle("active", bi === idx);
    });
  }

  function renderSubbar() {
    const item = currentItem();
    if (!item) {
      sceneNoteEl.textContent = "";
      sceneMetaEl.textContent = "";
      autoSpotsEl.innerHTML = "";
      return;
    }
    sceneNoteEl.innerHTML = "";
    const strong = document.createElement("strong");
    strong.textContent = item.sceneId;
    sceneNoteEl.appendChild(strong);
    if (item.note) sceneNoteEl.appendChild(document.createTextNode(" — " + item.note));

    const originTxt = (item.ox || item.oy) ? (" · origem (" + item.ox + "," + item.oy + ")") : "";
    const pairLbl = (LAYERS[state.pairA] && LAYERS[state.pairB]) ? (" (" + LAYERS[state.pairA].short + "↔" + LAYERS[state.pairB].short + ")") : "";
    sceneMetaEl.textContent = item.w1 + "×" + item.h1 + " (6×: " + item.w6 + "×" + item.h6 + ")" + originTxt + " · diff" + pairLbl + " " + itemDpx(item) + " px";

    autoSpotsEl.innerHTML = "";
    if (item.autoSpots && item.autoSpots.length > 0) {
      item.autoSpots.forEach(function (spot, sIdx) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "autospot-btn" + (state.activeSpotIdx === sIdx ? " active" : "");
        const sx = Number(spot.x) || 0;
        const sy = Number(spot.y) || 0;
        btn.textContent = "🎯 " + (spot.label || ("(" + sx + ", " + sy + ")"));
        btn.title = "Ir para pixel nativo (" + sx + ", " + sy + ") — tecla N para ciclar";
        btn.addEventListener("click", function () { jumpToAutoSpot(sIdx); });
        autoSpotsEl.appendChild(btn);
      });
    }
  }

  // Flip & Layer Actions
  function setLayer(layerKey, flash) {
    if (!LAYERS[layerKey]) return;
    state.activeLayer = layerKey;
    updateLayerButtons();
    updateStatusHUD(!!flash);
    drawStage();
  }

  function flipPair() {
    if (state.holdingOrig) return;
    const next = (state.activeLayer === state.pairB) ? state.pairA : state.pairB;
    setLayer(next, true);
  }

  function setPairPreset(a, b) {
    const samePair = state.pairA === a && state.pairB === b;
    state.pairA = a;
    state.pairB = b;
    const item = currentItem();
    if (item) {
      requestLayer(item, a);
      requestLayer(item, b);
    }
    renderSceneStrip();
    renderSubbar();
    updateDiffDockBadge();
    if (samePair) {
      flipPair();
    } else if (state.activeLayer === "diff") {
      setLayer("diff", true);
    } else {
      const target = (state.activeLayer === b) ? a : b;
      setLayer(target, true);
    }
  }

  function setHoldOrig(on) {
    if (state.holdingOrig === on) return;
    state.holdingOrig = on;
    btnHoldOrigEl.classList.toggle("holding", on);
    btnHoldOrigEl.setAttribute("aria-pressed", String(on));
    updateLayerButtons();
    updateStatusHUD(false);
    drawStage();
  }

  function setPinMode(on) {
    state.pinMode = !!on;
    btnPinModeEl.classList.toggle("active", state.pinMode);
    btnPinModeEl.setAttribute("aria-pressed", String(state.pinMode));
    stageEl.classList.toggle("is-pinmode", state.pinMode);
    updateStatusHUD(false);
    drawStage();
  }

  function setGrid(on) {
    state.showGrid = !!on;
    btnGridEl.classList.toggle("active", state.showGrid);
    btnGridEl.setAttribute("aria-pressed", String(state.showGrid));
    drawStage();
  }

  function setDrawerOpen(open) {
    state.drawerOpen = !!open;
    pinsPanelEl.classList.toggle("collapsed", !state.drawerOpen);
    btnDrawerEl.classList.toggle("active", state.drawerOpen);
    btnDrawerEl.setAttribute("aria-expanded", String(state.drawerOpen));
    sheetScrimEl.classList.toggle("open", state.drawerOpen && isMobile());
    if (!isMobile()) {
      setTimeout(function () { resizeCanvas(true); }, 210);
    }
  }

  // Scene Selection
  function selectScene(idx, doFit) {
    if (idx < 0 || idx >= ITEMS.length) return;
    state.itemIdx = idx;
    state.hoverPixel = null;
    state.pulseTarget = null;
    state.activeSpotIdx = -1;
    const item = currentItem();
    requestLayer(item, displayedLayer());
    requestLayer(item, state.pairA);
    requestLayer(item, state.pairB);
    scheduleIdlePreload(item);
    renderSceneStrip();
    renderSubbar();
    renderPinsPanel();
    updateDiffDockBadge();
    updateCoordHUD();
    updateStatusHUD(false);
    if (doFit) {
      fitView(false);
    } else {
      drawStage();
      renderStagePins();
    }
  }

  function setFilter(f) {
    state.filter = f;
    updateFilterTabs();
    const list = visibleItems();
    const cur = currentItem();
    if (list.length > 0 && (!cur || !list.some(function (it) { return it.idx === cur.idx; }))) {
      selectScene(list[0].idx, true);
    } else {
      renderSceneStrip();
    }
  }

  function stepScene(delta) {
    const list = visibleItems();
    if (list.length === 0) return;
    const cur = currentItem();
    let pos = list.findIndex(function (it) { return cur && it.idx === cur.idx; });
    if (pos < 0) pos = 0;
    selectScene(list[(pos + delta + list.length) % list.length].idx, true);
  }

  // Pin Management
  function addPinAt(lx, ly) {
    const item = currentItem();
    if (!item) return;
    const gx = item.ox + lx;
    const gy = item.oy + ly;
    for (let i = 0; i < state.pins.length; i++) {
      const p = state.pins[i];
      if (p.sceneId === item.sceneId && p.x === gx && p.y === gy) {
        state.selectedPinUid = p.uid;
        renderPinsPanel();
        renderStagePins();
        drawStage();
        showToast("Spot #" + (i + 1) + " já marcado em (" + gx + ", " + gy + ")");
        return;
      }
    }
    const pin = {
      uid: "p_" + Date.now().toString(36) + "_" + Math.random().toString(36).slice(2, 6),
      itemId: item.id,
      sceneId: item.sceneId,
      sceneTitle: item.title,
      x: gx,
      y: gy,
      lx: lx,
      ly: ly,
      note: ""
    };
    state.pins.push(pin);
    state.selectedPinUid = pin.uid;
    savePins();
    renderPinsPanel();
    renderSceneStrip();
    renderStagePins();
    drawStage();
    showToast("📍 Spot #" + state.pins.length + " marcado em (" + gx + ", " + gy + ")");
    if (!isMobile() && !state.drawerOpen) setDrawerOpen(true);
  }

  function deletePin(uid) {
    const idx = state.pins.findIndex(function (p) { return p.uid === uid; });
    if (idx < 0) return;
    state.pins.splice(idx, 1);
    if (state.selectedPinUid === uid) state.selectedPinUid = null;
    savePins();
    renderPinsPanel();
    renderSceneStrip();
    renderStagePins();
    drawStage();
  }

  function clearAllPins() {
    if (state.pins.length === 0) return;
    if (!btnClearPinsEl.classList.contains("confirming")) {
      btnClearPinsEl.classList.add("confirming");
      btnClearPinsEl.textContent = "Confirmar?";
      clearTimeout(state.clearConfirmTimer);
      state.clearConfirmTimer = setTimeout(function () {
        btnClearPinsEl.classList.remove("confirming");
        btnClearPinsEl.textContent = "Limpar";
      }, 2800);
      return;
    }
    clearTimeout(state.clearConfirmTimer);
    btnClearPinsEl.classList.remove("confirming");
    btnClearPinsEl.textContent = "Limpar";
    state.pins = [];
    state.selectedPinUid = null;
    savePins();
    renderPinsPanel();
    renderSceneStrip();
    renderStagePins();
    drawStage();
    showToast("Todos os spots foram limpos");
  }

  function findItemForPin(pin) {
    let found = ITEMS.find(function (it) { return it.id === pin.itemId; });
    if (found) return found;
    found = ITEMS.find(function (it) {
      return it.sceneId === pin.sceneId &&
        pin.x >= it.ox && pin.x < it.ox + it.w1 &&
        pin.y >= it.oy && pin.y < it.oy + it.h1;
    });
    if (found) return found;
    return ITEMS.find(function (it) { return it.sceneId === pin.sceneId; }) || null;
  }

  function selectPin(uid, openDrawerIfDesktop) {
    const pin = state.pins.find(function (p) { return p.uid === uid; });
    if (!pin) return;
    state.selectedPinUid = uid;
    const cur = currentItem();
    let loc = pinLocalCoordsOnItem(pin, cur);
    if (!loc) {
      const targetItem = findItemForPin(pin);
      if (targetItem) {
        if (state.filter !== "all" && targetItem.cat !== state.filter) {
          state.filter = "all";
          updateFilterTabs();
        }
        selectScene(targetItem.idx, true);
        loc = pinLocalCoordsOnItem(pin, targetItem) || { lx: pin.lx, ly: pin.ly };
      }
    }
    if (loc) focusNativePixel(loc.lx, loc.ly, true);
    if (openDrawerIfDesktop && !isMobile() && !state.drawerOpen) setDrawerOpen(true);
    renderPinsPanel();
    renderStagePins();
    drawStage();
    const card = pinsListEl.querySelector('[data-uid="' + uid + '"]');
    if (card) card.scrollIntoView({ behavior: "smooth", block: "nearest" });
  }

  function renderPinsPanel() {
    const total = state.pins.length;
    pinCountEl.textContent = String(total);
    panelPinCountEl.textContent = String(total);
    pinCountEl.classList.toggle("zero", total === 0);
    panelPinCountEl.classList.toggle("zero", total === 0);
    pinsListEl.innerHTML = "";
    if (total === 0) {
      const empty = document.createElement("div");
      empty.className = "pins-empty";
      empty.innerHTML =
        "<strong>Nenhum spot marcado ainda</strong>" +
        "Ative <b>📍 Marcar Spots</b> (tecla <code>P</code>) ou use <b>Alt+Clique</b> / <b>Botão Direito</b> sobre qualquer pixel defeituoso para numerá-lo e enviar no chat.";
      pinsListEl.appendChild(empty);
      return;
    }
    const cur = currentItem();
    for (let i = 0; i < state.pins.length; i++) {
      const pin = state.pins[i];
      const num = i + 1;
      const onCurrent = !!(cur && pinLocalCoordsOnItem(pin, cur));
      const card = document.createElement("div");
      card.className = "pin-card" + (pin.uid === state.selectedPinUid ? " selected" : "") + (onCurrent ? "" : " other-scene");
      card.dataset.uid = pin.uid;

      const top = document.createElement("div");
      top.className = "pin-card-top";
      top.title = "Clique para centralizar e dar zoom neste pixel";

      const badge = document.createElement("span");
      badge.className = "pin-badge";
      badge.textContent = "#" + num;

      const info = document.createElement("div");
      info.className = "pin-info";

      const sceneEl = document.createElement("div");
      sceneEl.className = "pin-scene";
      sceneEl.textContent = pin.sceneTitle || pin.sceneId;

      const coordEl = document.createElement("div");
      coordEl.className = "pin-coords";
      coordEl.textContent = "[" + pin.sceneId + "] (" + pin.x + ", " + pin.y + ")";
      if (onCurrent) {
        const tag = document.createElement("span");
        tag.className = "cur-tag";
        tag.textContent = "● cena atual";
        coordEl.appendChild(tag);
      }
      info.appendChild(sceneEl);
      info.appendChild(coordEl);

      const delBtn = document.createElement("button");
      delBtn.type = "button";
      delBtn.className = "pin-del";
      delBtn.title = "Remover spot #" + num;
      delBtn.textContent = "×";
      delBtn.addEventListener("click", function (e) { e.stopPropagation(); deletePin(pin.uid); });

      top.appendChild(badge);
      top.appendChild(info);
      top.appendChild(delBtn);
      top.addEventListener("click", function () {
        selectPin(pin.uid, false);
        if (isMobile()) setDrawerOpen(false);
      });

      const input = document.createElement("input");
      input.type = "text";
      input.className = "pin-note-input";
      input.placeholder = "Nota opcional (ex: lasca azul no olho)...";
      input.value = pin.note || "";
      input.addEventListener("input", function () { pin.note = input.value; savePins(); });
      input.addEventListener("focus", function () { state.selectedPinUid = pin.uid; });

      card.appendChild(top);
      card.appendChild(input);
      pinsListEl.appendChild(card);
    }
  }

  // Copy Spots to Clipboard (exact chat-ready format + resilient 3-tier fallback)
  function formatSpotsText() {
    if (state.pins.length === 0) return "";
    const lines = ["Spots marcados (" + state.pins.length + "):"];
    for (let i = 0; i < state.pins.length; i++) {
      const p = state.pins[i];
      const note = (p.note || "").trim();
      lines.push("- #" + (i + 1) + " [" + p.sceneId + "] (" + p.x + ", " + p.y + ")" + (note ? " — " + note : ""));
    }
    return lines.join("\n");
  }

  function openCopyFallbackModal(text) {
    copyTextareaEl.value = text;
    copyModalEl.classList.add("open");
    setTimeout(function () { copyTextareaEl.focus(); copyTextareaEl.select(); }, 30);
  }

  function copySpotsToClipboard() {
    if (state.pins.length === 0) {
      showToast("Nenhum spot marcado — ative 📍 Marcar Spots ou Alt+Clique");
      return;
    }
    const text = formatSpotsText();
    function tryLegacyCopy() {
      try {
        const ta = document.createElement("textarea");
        ta.value = text;
        ta.setAttribute("readonly", "");
        ta.style.position = "fixed";
        ta.style.top = "-9999px";
        document.body.appendChild(ta);
        ta.select();
        const ok = document.execCommand("copy");
        document.body.removeChild(ta);
        if (ok) showToast("📋 " + state.pins.length + " spot(s) copiados para colar no chat!");
        else openCopyFallbackModal(text);
      } catch (_err) {
        openCopyFallbackModal(text);
      }
    }
    if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
      navigator.clipboard.writeText(text).then(function () {
        showToast("📋 " + state.pins.length + " spot(s) copiados para colar no chat!");
      }).catch(function () { tryLegacyCopy(); });
    } else {
      tryLegacyCopy();
    }
  }

  // Export Annotated PNG (current scene at full 6x + numbered red circles + footer)
  function exportAnnotatedPng() {
    const item = currentItem();
    if (!item) { showToast("Nenhuma cena carregada"); return; }
    const layerKey = displayedLayer();
    const entry = requestLayer(item, layerKey);
    if (layerKey === "diff") ensureDiffCanvas(entry, item);
    const img = (entry && entry[layerKey]) || (entry && entry.new) || (entry && entry.orig);
    if (!isImgReady(img)) { showToast("Aguarde a imagem carregar..."); return; }

    const W = item.w6, H = item.h6;
    const scenePins = pinsForItem(item);
    const expScale = W < 360 ? Math.ceil(360 / W) : 1;
    const drawW = W * expScale, drawH = H * expScale;
    const footerH = Math.max(36, Math.round(drawW * 0.036));

    const off = document.createElement("canvas");
    off.width = drawW;
    off.height = drawH + footerH;
    const octx = off.getContext("2d");
    octx.fillStyle = "#0b0e14";
    octx.fillRect(0, 0, off.width, off.height);
    octx.imageSmoothingEnabled = false;
    octx.drawImage(img, 0, 0, drawW, drawH);

    octx.imageSmoothingEnabled = true;
    const pxUnit = 6 * expScale;
    const minDim = Math.min(drawW, drawH);
    const radius = Math.max(12, Math.min(28, Math.round(minDim * 0.034)));
    const strokeW = Math.max(2.5, Math.min(4.5, radius * 0.16));
    const badgeR = Math.max(10, Math.round(radius * 0.62));
    const fontSize = Math.max(11, Math.round(badgeR * 1.18));

    for (let i = 0; i < scenePins.length; i++) {
      const sp = scenePins[i];
      const cx = (sp.lx + 0.5) * pxUnit;
      const cy = (sp.ly + 0.5) * pxUnit;

      octx.strokeStyle = "rgba(255, 46, 76, 0.85)";
      octx.lineWidth = Math.max(1.2, expScale);
      octx.strokeRect(sp.lx * pxUnit + 0.5, sp.ly * pxUnit + 0.5, pxUnit - 1, pxUnit - 1);

      octx.beginPath();
      octx.arc(cx, cy, radius, 0, Math.PI * 2);
      octx.strokeStyle = "rgba(0, 0, 0, 0.85)";
      octx.lineWidth = strokeW + 3;
      octx.stroke();

      octx.beginPath();
      octx.arc(cx, cy, radius, 0, Math.PI * 2);
      octx.strokeStyle = "#ff2e4c";
      octx.lineWidth = strokeW;
      octx.stroke();

      let bx = cx + radius * 0.78;
      let by = cy - radius * 0.78;
      if (bx + badgeR + 2 > drawW) bx = cx - radius * 0.78;
      if (by - badgeR - 2 < 0) by = cy + radius * 0.78;
      bx = Math.max(badgeR + 2, Math.min(drawW - badgeR - 2, bx));
      by = Math.max(badgeR + 2, Math.min(drawH - badgeR - 2, by));

      octx.beginPath();
      octx.arc(bx, by, badgeR + 1.5, 0, Math.PI * 2);
      octx.fillStyle = "#0b0e14";
      octx.fill();

      octx.beginPath();
      octx.arc(bx, by, badgeR, 0, Math.PI * 2);
      octx.fillStyle = "#ff2e4c";
      octx.fill();

      octx.fillStyle = "#ffffff";
      octx.font = "800 " + fontSize + "px ui-monospace, Menlo, Consolas, monospace";
      octx.textAlign = "center";
      octx.textBaseline = "middle";
      octx.fillText(String(sp.num), bx, by + 0.5);
    }

    octx.fillStyle = "#111622";
    octx.fillRect(0, drawH, drawW, footerH);
    octx.fillStyle = "#283246";
    octx.fillRect(0, drawH, drawW, 1);

    const fFont = Math.max(11, Math.min(15, Math.round(footerH * 0.38)));
    octx.font = "600 " + fFont + "px ui-monospace, Menlo, Consolas, monospace";
    octx.textAlign = "left";
    octx.textBaseline = "middle";
    octx.fillStyle = "#e8eef7";

    const layerName = LAYERS[layerKey] ? LAYERS[layerKey].label : layerKey;
    const spotsSummary = scenePins.length > 0
      ? scenePins.map(function (sp) { return "#" + sp.num + "(" + sp.pin.x + "," + sp.pin.y + ")"; }).join(" ")
      : "sem spots nesta cena";
    octx.fillText(item.sceneId + " · " + layerName + " · " + spotsSummary, 10, drawH + footerH * 0.5, drawW - 20);

    const safeScene = item.sceneId.replace(/[^a-zA-Z0-9_-]+/g, "_");
    const fname = "xbrz_crisp_" + safeScene + "_" + layerKey + (scenePins.length ? "_" + scenePins.length + "spots" : "") + ".png";

    function triggerDownload(url, revoke) {
      const a = document.createElement("a");
      a.href = url;
      a.download = fname;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      if (revoke) setTimeout(function () { URL.revokeObjectURL(url); }, 1500);
      showToast("📸 PNG salvo: " + fname);
    }
    if (off.toBlob) {
      off.toBlob(function (blob) {
        if (blob) triggerDownload(URL.createObjectURL(blob), true);
        else triggerDownload(off.toDataURL("image/png"), false);
      }, "image/png");
    } else {
      triggerDownload(off.toDataURL("image/png"), false);
    }
  }

  // Stage Pointer / Touch / Wheel Gestures
  const pointers = new Map();
  let singleDown = null;
  let pinchPrev = null;
  let wasPinch = false;

  function stageRelativePos(e) {
    const r = stageEl.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  }
  function getPinchMetrics() {
    const pts = Array.from(pointers.values());
    const dx = pts[1].x - pts[0].x;
    const dy = pts[1].y - pts[0].y;
    return { dist: Math.max(1, Math.hypot(dx, dy)), mx: (pts[0].x + pts[1].x) * 0.5, my: (pts[0].y + pts[1].y) * 0.5 };
  }

  stageEl.addEventListener("pointerdown", function (e) {
    if (e.pointerType === "mouse" && e.button !== 0) return;
    if (e.target.closest(".hud-top")) return;
    try { window.focus(); } catch (_e) {}
    stopAnim();
    const pos = stageRelativePos(e);
    pointers.set(e.pointerId, pos);
    try { stageEl.setPointerCapture(e.pointerId); } catch (_e) {}
    if (pointers.size === 1) {
      wasPinch = false;
      pinchPrev = null;
      singleDown = { id: e.pointerId, x: pos.x, y: pos.y, panX: state.panX, panY: state.panY, moved: false, altKey: e.altKey };
    } else if (pointers.size === 2) {
      wasPinch = true;
      singleDown = null;
      stageEl.classList.remove("is-dragging");
      pinchPrev = getPinchMetrics();
    }
  });

  stageEl.addEventListener("pointermove", function (e) {
    const pos = stageRelativePos(e);
    const np = screenToNativePixel(pos.x, pos.y);
    const prevHp = state.hoverPixel;
    state.hoverPixel = np;
    const changedPx = (!prevHp && np) || (prevHp && !np) || (prevHp && np && (prevHp.lx !== np.lx || prevHp.ly !== np.ly));
    if (changedPx) {
      updateCoordHUD();
      if (state.pinMode || state.scale * 6 >= 14) drawStage();
    }
    if (!pointers.has(e.pointerId)) return;
    pointers.set(e.pointerId, pos);

    if (pointers.size === 2 && pinchPrev) {
      const cur = getPinchMetrics();
      const item = currentItem();
      if (item) {
        const nextScale = clampScale(state.scale * (cur.dist / pinchPrev.dist), item);
        const w = screenToWorld(pinchPrev.mx, pinchPrev.my);
        state.scale = nextScale;
        state.panX = cur.mx - w.wx * nextScale;
        state.panY = cur.my - w.wy * nextScale;
        updateZoomUI();
        drawStage();
        renderStagePins();
      }
      pinchPrev = cur;
      return;
    }

    if (pointers.size === 1 && singleDown && singleDown.id === e.pointerId) {
      const dx = pos.x - singleDown.x;
      const dy = pos.y - singleDown.y;
      if (!singleDown.moved && Math.hypot(dx, dy) >= DRAG_THRESHOLD) {
        singleDown.moved = true;
        stageEl.classList.add("is-dragging");
      }
      if (singleDown.moved) {
        state.panX = singleDown.panX + dx;
        state.panY = singleDown.panY + dy;
        drawStage();
        renderStagePins();
      }
    }
  });

  function finishPointer(e, canceled) {
    if (!pointers.has(e.pointerId)) return;
    const pos = stageRelativePos(e);
    pointers.delete(e.pointerId);
    if (pointers.size === 1 && wasPinch) {
      const remEntry = pointers.entries().next().value;
      singleDown = { id: remEntry[0], x: remEntry[1].x, y: remEntry[1].y, panX: state.panX, panY: state.panY, moved: true, altKey: false };
      pinchPrev = null;
      return;
    }
    if (pointers.size === 0) {
      stageEl.classList.remove("is-dragging");
      if (!canceled && !wasPinch && singleDown && singleDown.id === e.pointerId && !singleDown.moved) {
        if (state.pinMode || singleDown.altKey || e.altKey) {
          const np = screenToNativePixel(pos.x, pos.y);
          if (np) addPinAt(np.lx, np.ly);
          else showToast("Clique dentro da imagem para marcar um spot");
        } else {
          flipPair();
        }
      }
      singleDown = null;
      pinchPrev = null;
      wasPinch = false;
    }
  }

  stageEl.addEventListener("pointerup", function (e) { finishPointer(e, false); });
  stageEl.addEventListener("pointercancel", function (e) { finishPointer(e, true); });
  stageEl.addEventListener("pointerleave", function () {
    if (pointers.size === 0) {
      state.hoverPixel = null;
      updateCoordHUD();
      drawStage();
    }
  });

  stageEl.addEventListener("contextmenu", function (e) {
    e.preventDefault();
    if (e.target.closest(".hud-top")) return;
    const pos = stageRelativePos(e);
    const np = screenToNativePixel(pos.x, pos.y);
    if (np) addPinAt(np.lx, np.ly);
  });

  stageEl.addEventListener("wheel", function (e) {
    e.preventDefault();
    const pos = stageRelativePos(e);
    const delta = Math.max(-180, Math.min(180, e.deltaY));
    setScaleAround(state.scale * Math.exp(-delta * 0.0022), pos.x, pos.y);
  }, { passive: false });

  // Mobile Bottom Sheet Swipe-Down Gesture
  (function initSheetSwipe() {
    const handle = $("sheet-handle");
    let startY = null, curDy = 0;
    handle.addEventListener("pointerdown", function (e) {
      if (!isMobile()) return;
      startY = e.clientY;
      curDy = 0;
      pinsPanelEl.style.transition = "none";
      try { handle.setPointerCapture(e.pointerId); } catch (_e) {}
    });
    handle.addEventListener("pointermove", function (e) {
      if (startY === null) return;
      curDy = Math.max(0, e.clientY - startY);
      pinsPanelEl.style.transform = "translateY(" + curDy + "px)";
    });
    function endSwipe() {
      if (startY === null) return;
      pinsPanelEl.style.transition = "";
      pinsPanelEl.style.transform = "";
      if (curDy > 70) setDrawerOpen(false);
      startY = null;
      curDy = 0;
    }
    handle.addEventListener("pointerup", endSwipe);
    handle.addEventListener("pointercancel", endSwipe);
  })();

  // Wire Controls
  ["tab-gs", "tab-other", "tab-all"].forEach(function (id) {
    $(id).addEventListener("click", function () { setFilter($(id).dataset.filter); });
  });
  $("btn-prev").addEventListener("click", function () { stepScene(-1); });
  $("btn-next").addEventListener("click", function () { stepScene(1); });
  btnPinModeEl.addEventListener("click", function () { setPinMode(!state.pinMode); });
  btnDrawerEl.addEventListener("click", function () { setDrawerOpen(!state.drawerOpen); });
  $("btn-close-panel").addEventListener("click", function () { setDrawerOpen(false); });
  sheetScrimEl.addEventListener("click", function () { setDrawerOpen(false); });

  statusPillEl.addEventListener("click", function (e) {
    e.stopPropagation();
    if (state.pinMode) setPinMode(false);
    else flipPair();
  });

  $("layer-pills").addEventListener("click", function (e) {
    const btn = e.target.closest("button[data-layer]");
    if (btn) setLayer(btn.dataset.layer, true);
  });
  $("pair-presets").addEventListener("click", function (e) {
    const btn = e.target.closest("button[data-a]");
    if (btn) setPairPreset(btn.dataset.a, btn.dataset.b);
  });

  btnHoldOrigEl.addEventListener("pointerdown", function (e) {
    e.preventDefault();
    try { btnHoldOrigEl.setPointerCapture(e.pointerId); } catch (_e) {}
    setHoldOrig(true);
  });
  ["pointerup", "pointercancel", "lostpointercapture"].forEach(function (ev) {
    btnHoldOrigEl.addEventListener(ev, function () { setHoldOrig(false); });
  });
  btnHoldOrigEl.addEventListener("contextmenu", function (e) { e.preventDefault(); });

  btnGridEl.addEventListener("click", function () { setGrid(!state.showGrid); });
  $("btn-zoom-in").addEventListener("click", function () { zoomStep(1.4); });
  $("btn-zoom-out").addEventListener("click", function () { zoomStep(1 / 1.4); });
  $("btn-fit").addEventListener("click", function () { fitView(true); });
  $("btn-1to1").addEventListener("click", function () { setOneToOne(); });
  $("btn-copy-spots").addEventListener("click", copySpotsToClipboard);
  $("btn-export-png").addEventListener("click", exportAnnotatedPng);
  btnClearPinsEl.addEventListener("click", clearAllPins);

  $("btn-close-copy").addEventListener("click", function () { copyModalEl.classList.remove("open"); });
  $("btn-close-copy-2").addEventListener("click", function () { copyModalEl.classList.remove("open"); });
  $("btn-select-copy").addEventListener("click", function () {
    copyTextareaEl.focus();
    copyTextareaEl.select();
    try { document.execCommand("copy"); showToast("Texto selecionado/copiado"); } catch (_e) {}
  });
  copyModalEl.addEventListener("click", function (e) {
    if (e.target === copyModalEl) copyModalEl.classList.remove("open");
  });

  $("btn-help").addEventListener("click", function () { helpModalEl.classList.add("open"); });
  $("btn-close-help").addEventListener("click", function () { helpModalEl.classList.remove("open"); });
  helpModalEl.addEventListener("click", function (e) {
    if (e.target === helpModalEl) helpModalEl.classList.remove("open");
  });

  // Keyboard Shortcuts
  function isTypingTarget(el) {
    if (!el) return false;
    const tag = el.tagName;
    return tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || el.isContentEditable;
  }

  document.addEventListener("keydown", function (e) {
    if (e.key === "Alt") { stageEl.classList.add("is-pinmode"); return; }
    if (e.key === "Escape") {
      if (copyModalEl.classList.contains("open")) { copyModalEl.classList.remove("open"); return; }
      if (helpModalEl.classList.contains("open")) { helpModalEl.classList.remove("open"); return; }
      if (state.pinMode) { setPinMode(false); return; }
      if (isMobile() && state.drawerOpen) { setDrawerOpen(false); return; }
      return;
    }
    if (isTypingTarget(e.target) || e.ctrlKey || e.metaKey) return;

    if (e.key === " " || e.key === "o" || e.key === "O") {
      e.preventDefault();
      if (!e.repeat) setHoldOrig(true);
      return;
    }
    if (e.key === "Tab") { e.preventDefault(); flipPair(); return; }
    if (e.key === "1") { setLayer("orig", true); return; }
    if (e.key === "2") { setLayer("xbrz", true); return; }
    if (e.key === "3") { setLayer("old", true); return; }
    if (e.key === "4") { setLayer("new", true); return; }
    if (e.key === "5") { setLayer(HAS_NEXT ? "next" : "diff", true); return; }
    if (e.key === "6" && HAS_NEXT) { setLayer("diff", true); return; }
    if (e.key === "n" || e.key === "N") { jumpToAutoSpot(state.activeSpotIdx + 1); return; }
    if (e.key === "p" || e.key === "P") { setPinMode(!state.pinMode); return; }
    if (e.key === "g" || e.key === "G") { setGrid(!state.showGrid); return; }
    if (e.key === "+" || e.key === "=") { zoomStep(1.35); return; }
    if (e.key === "-") { zoomStep(1 / 1.35); return; }
    if (e.key === "0") { fitView(true); return; }
    if (e.key === "ArrowLeft" || e.key === "[") { e.preventDefault(); stepScene(-1); return; }
    if (e.key === "ArrowRight" || e.key === "]") { e.preventDefault(); stepScene(1); return; }
    if (e.key === "?") { helpModalEl.classList.toggle("open"); return; }
  });

  document.addEventListener("keyup", function (e) {
    if (e.key === "Alt" && !state.pinMode) stageEl.classList.remove("is-pinmode");
    if (e.key === " " || e.key === "o" || e.key === "O") setHoldOrig(false);
  });

  window.addEventListener("blur", function () {
    setHoldOrig(false);
    if (!state.pinMode) stageEl.classList.remove("is-pinmode");
    pointers.clear();
    singleDown = null;
    pinchPrev = null;
    stageEl.classList.remove("is-dragging");
  });

  if (typeof ResizeObserver !== "undefined") {
    const ro = new ResizeObserver(function () {
      resizeCanvas(true);
      sheetScrimEl.classList.toggle("open", state.drawerOpen && isMobile());
    });
    ro.observe(stageEl);
  }
  window.addEventListener("resize", function () {
    resizeCanvas(true);
    sheetScrimEl.classList.toggle("open", state.drawerOpen && isMobile());
  });

  // Expose minimal read-only debug/test hook (zero side effects)
  window.__STUDIO = {
    version: 5,
    itemCount: function () { return ITEMS.length; },
    getState: function () {
      const it = currentItem();
      return {
        itemId: it ? it.id : null,
        sceneId: it ? it.sceneId : null,
        layer: displayedLayer(),
        pairA: state.pairA,
        pairB: state.pairB,
        scale: state.scale,
        pins: state.pins.length,
        cachedScenes: imgCache.size
      };
    },
    formatSpots: formatSpotsText
  };

  // Init
  loadPins();
  setDrawerOpen(!isMobile());
  updateFilterTabs();
  updateLayerButtons();
  renderPinsPanel();

  const hasGs = ITEMS.some(function (it) { return it.cat === "gs"; });
  if (!hasGs && ITEMS.length > 0) {
    state.filter = "all";
    updateFilterTabs();
  }

  resizeCanvas(false);
  bootstrapped = true;

  if (ITEMS.length === 0) {
    emptyStateEl.hidden = false;
    updateStatusHUD(false);
    updateCoordHUD();
  } else {
    emptyStateEl.hidden = true;
    const firstList = visibleItems();
    selectScene(firstList.length > 0 ? firstList[0].idx : 0, true);
  }
})();
