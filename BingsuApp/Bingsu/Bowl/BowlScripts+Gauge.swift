import Foundation

extension BowlScripts {
    /// 메모리 계기 (빌드 64, docs/memory/PLAN.md 2장): 게임이 쥔 큰 덩어리를 종류별 합계로만 세어 10초마다 앱에 보낸다.
    /// 디버그 측정(`diag`)의 가벼운 판이라 Release 에서도 켠다 — 주소별 분류·로그는 없다.
    ///
    /// 세는 것(바이트, 어림): WebGL 텍스처(올린 크기), 캔버스 백킹(가로×세로×4, 화면에 안 붙은 것 포함), ImageBitmap,
    /// 디코딩된 그림(`<img>`·`Image`), 해독한 소리(AudioBuffer), 아직 안 버린 blob 주소.
    /// 못 세는 것: JS 힙, DOM, 폰트, WebKit 내부 캐시 — 그래서 실제 프로세스 메모리보다 작게 나온다.
    /// 살아 있는 것만 세려고 WeakRef·FinalizationRegistry 를 쓴다(없으면 -1).
    static let gauge = """
    (() => {
      if (window.__bingsuGauge) return;
      const WR = window.WeakRef, FR = window.FinalizationRegistry;
      if (!WR || !FR) return;
      const post = (m) => { try { window.webkit.messageHandlers.gauge.postMessage(m); } catch (e) {} };

      // 캔버스: 만들 때 등록, HTML 에 적힌 것은 셀 때 줍는다
      let canvases = []; const seen = new WeakSet();
      const reg = (c) => { try { if (c && !seen.has(c)) { seen.add(c); canvases.push(new WR(c)); } } catch (e) {} };
      const ce = document.createElement;
      document.createElement = function (tag) {
        const el = ce.apply(this, arguments);
        try { const t = String(tag).toLowerCase(); if (t === "canvas") reg(el); else if (t === "img") watchImg(el); } catch (e) {}
        return el;
      };
      try {
        const OC = window.OffscreenCanvas;
        if (OC) { const W = function (w, h) { const o = new OC(w, h); reg(o); return o; }; W.prototype = OC.prototype; window.OffscreenCanvas = W; }
      } catch (e) {}

      // 디코딩된 그림: 다 읽힌 뒤 크기, 버려지면 뺀다
      let imgBytes = 0;
      const imgGone = new FR((b) => { imgBytes -= b; });
      const noteImg = (el) => {
        try {
          if (!el || el.__bgImg) return;
          const b = (el.naturalWidth || 0) * (el.naturalHeight || 0) * 4; if (!b) return;
          el.__bgImg = 1; imgBytes += b; imgGone.register(el, b);
        } catch (e) {}
      };
      function watchImg(el) { try { if (el.complete) noteImg(el); else el.addEventListener("load", () => noteImg(el), { once: true }); } catch (e) {} }
      try {
        const I = window.Image;
        if (I) { const W = function (w, h) { const el = new I(w, h); watchImg(el); return el; }; W.prototype = I.prototype; window.Image = W; }
      } catch (e) {}

      // ImageBitmap: close() 하면 크기가 0 이 된다
      let bitmaps = [];
      try {
        const cib = window.createImageBitmap;
        if (cib) window.createImageBitmap = function () {
          return cib.apply(window, arguments).then((b) => { try { bitmaps.push(new WR(b)); } catch (e) {} return b; });
        };
      } catch (e) {}

      // 해독한 소리: AudioBuffer (길이 × 채널 × 4)
      let buffers = [];
      for (const name of ["AudioContext", "webkitAudioContext", "OfflineAudioContext"]) {
        const C = window[name]; if (!C || !C.prototype || !C.prototype.decodeAudioData) continue;
        const orig = C.prototype.decodeAudioData;
        C.prototype.decodeAudioData = function (buf, ok, err) {
          const keep = (ab) => { try { if (ab && name !== "OfflineAudioContext") buffers.push(new WR(ab)); } catch (e) {} return ab; };
          const r = orig.call(this, buf, ok ? (ab) => { keep(ab); ok(ab); } : undefined, err);
          if (r && typeof r.then === "function") return r.then(keep);
          return r;
        };
      }

      // blob 주소: 만든 것 − 버린 것
      const blobs = new Map(); let blobBytes = 0;
      try {
        const cou = URL.createObjectURL, rou = URL.revokeObjectURL;
        URL.createObjectURL = function (o) {
          const u = cou.call(URL, o);
          try { const n = o && o.size; if (typeof n === "number" && !blobs.has(u)) { blobs.set(u, n); blobBytes += n; } } catch (e) {}
          return u;
        };
        URL.revokeObjectURL = function (u) {
          try { if (blobs.has(u)) { blobBytes -= blobs.get(u); blobs.delete(u); } } catch (e) {}
          return rou.call(URL, u);
        };
      } catch (e) {}

      // WebGL 텍스처: 유닛마다 묶인 것을 기억해 올린 크기를 텍스처에 붙인다
      const tex = new Map(); let texBytes = 0; const bound = new WeakMap(), unit = new WeakMap();
      const setSize = (gl, b) => {
        const m = bound.get(gl), t = m && m.get(unit.get(gl) || gl.TEXTURE0);
        if (!t || !tex.has(t)) return;
        texBytes += b - tex.get(t); tex.set(t, b);
      };
      const srcSize = (s) => [(s && (s.naturalWidth || s.videoWidth || s.width)) || 0, (s && (s.naturalHeight || s.videoHeight || s.height)) || 0];
      for (const C of [window.WebGLRenderingContext, window.WebGL2RenderingContext]) {
        if (!C) continue; const p = C.prototype;
        const aT = p.activeTexture, cT = p.createTexture, dT = p.deleteTexture, bT = p.bindTexture, tI = p.texImage2D, tS = p.texStorage2D;
        p.activeTexture = function (u) { unit.set(this, u); return aT.call(this, u); };
        p.createTexture = function () { const t = cT.call(this); if (t) tex.set(t, 0); return t; };
        p.deleteTexture = function (t) { if (t && tex.has(t)) { texBytes -= tex.get(t); tex.delete(t); } return dT.call(this, t); };
        p.bindTexture = function (target, t) {
          if (target === this.TEXTURE_2D) { let m = bound.get(this); if (!m) { m = new Map(); bound.set(this, m); } m.set(unit.get(this) || this.TEXTURE0, t); }
          return bT.call(this, target, t);
        };
        p.texImage2D = function (...a) {
          try {
            if (a[0] === this.TEXTURE_2D && a[1] === 0) {
              const [w, h] = a.length >= 8 ? [a[3], a[4]] : srcSize(a[5]);
              setSize(this, (w || 0) * (h || 0) * 4);
            }
          } catch (e) {}
          return tI.apply(this, a);
        };
        if (tS) p.texStorage2D = function (target, levels, fmt, w, h) {
          try { if (target === this.TEXTURE_2D) setSize(this, Math.round(w * h * 4 * (levels > 1 ? 1.33 : 1))); } catch (e) {}
          return tS.apply(this, arguments);
        };
      }

      const sum = (list, size) => {
        let b = 0; const alive = [];
        for (const r of list) { const x = r.deref(); if (!x) continue; alive.push(r); b += size(x); }
        return [alive, b];
      };
      const MB = (b) => Math.max(0, Math.round(b / 104857.6) / 10);
      const read = () => {
        try { const l = document.getElementsByTagName("canvas"); for (let i = 0; i < l.length; i++) reg(l[i]); } catch (e) {}
        let c, cb, bb, ab;
        [canvases, cb] = sum(canvases, (x) => (x.width || 0) * (x.height || 0) * 4);
        [bitmaps, bb] = sum(bitmaps, (x) => (x.width || 0) * (x.height || 0) * 4);
        [buffers, ab] = sum(buffers, (x) => (x.length || 0) * (x.numberOfChannels || 0) * 4);
        const r = { tex: MB(texBytes), canvas: MB(cb), bitmap: MB(bb), image: MB(imgBytes), audio: MB(ab), blob: MB(blobBytes) };
        // 3D 그리기 가속의 맞음·어긋남 누계 (BowlScripts.drawFix)
        try { const f = window.__bingsuDrawFixStats && window.__bingsuDrawFixStats(); if (f) { r.fixHit = f.hit; r.fixMiss = f.miss; } } catch (e) {}
        return r;
      };
      window.__bingsuGauge = read;
      setInterval(() => { if (!document.hidden) post(read()); }, 10000);
      document.addEventListener("visibilitychange", () => { if (document.hidden) post(read()); });
    })();
    """

    /// 레조넌스 어댑터 (빌드 64, docs/memory/SIM-1206.md "배틀 누수의 정체"): 배틀 한 번에 40~57MB 가
    /// WebKit 의 문서 스타일 리졸버(계산된 스타일 캐시)에 남고 돌아오지 않는다. 스타일시트를 붙였다 떼면 WebKit 이
    /// 리졸버를 새로 만들며 이 몫을 버린다(시뮬레이터: 895 → 450MB, 한 번에 20ms 남짓).
    /// 배틀 HUD(`.hud-battle`)가 사라지면 — 배틀이 끝나 돌아온 때 — 1.5초 뒤와 8초 뒤에 한다. 게임 파일은 고치지 않는다.
    /// 시뮬레이터 배틀 8번(같은 팀 순서): 안 하면 588MB, 하면 253MB.
    static let resonanceStyleFlush = """
    (() => {
      if (window.__bingsuStyleFlush) return;
      window.__bingsuStyleFlush = true;
      const note = (m) => { try { window.webkit.messageHandlers.diag.postMessage("styleflush " + m); } catch (e) {} };
      const flush = () => {
        try {
          const t = performance.now(), s = document.createElement("style");
          s.textContent = ".__bingsu_style_flush{}";
          (document.head || document.documentElement).appendChild(s);
          getComputedStyle(document.documentElement).color;
          s.remove();
          getComputedStyle(document.documentElement).color;
          note((performance.now() - t).toFixed(1) + "ms");
        } catch (e) {}
      };
      let inBattle = false;
      setInterval(() => {
        const now = !!document.querySelector(".hud-battle");
        // 배틀 정리가 늦게 끝나는 때가 있어 한 번 더 한다 (한 번만 했을 때 8번 중 끝이 418MB 까지 간 적이 있다)
        if (inBattle && !now) { setTimeout(flush, 1500); setTimeout(flush, 8000); }
        inBattle = now;
      }, 2000);
    })();
    """

    /// 글자 나눠 그리기를 이 게임에 넣을지. 디버그 빌드에서만: `BINGSU_TEXTSPLIT=1/0` 이 먼저, 없으면
    /// 이 게임 설정 › 디버그의 스위치(`textSplitKey`). Release 는 늘 끔
    static func textSplitKey(_ dishID: String) -> String { "bingsu.debug.textSplit." + dishID }
    static func textSplitOn(_ dishID: String) -> Bool {
        #if DEBUG
        if let v = DevEnv["BINGSU_TEXTSPLIT"] { return v == "1" }
        return UserDefaults.standard.bool(forKey: textSplitKey(dishID))
        #else
        return false
        #endif
    }

    /// 글자 나눠 그리기 (빌드 64 시험, docs/memory/SIM-1206.md "캔버스 글자"): WebKit 은 캔버스 `fillText`·`strokeText` 에
    /// 처음 보는 문자열을 그릴 때마다 약 62KB 를 남기고 돌려주지 않는다. 글자(자소 묶음)마다 따로 그리면 문자열 종류가
    /// 글자 수로 묶여 쌓이지 않는다. 자리는 문자열 앞부분의 `measureText` 너비로 잡아 한 번에 그린 것과 같은 곳에 놓는다
    /// (`measureText` 는 남기지 않는다). 최대 너비를 준 호출·오른쪽에서 왼쪽 글·이모지가 든 글은 원래대로 그린다.
    /// 시뮬레이터 비교(글꼴 3·정렬 5·문자열 6): 이모지 글 말고는 픽셀이 같다.
    /// 지금은 디버그에서만 켠다 — 포켓로그 실기기 비교용.
    static let textSplit = """
    (() => {
      if (window.__bingsuTextSplit) return;
      window.__bingsuTextSplit = true;
      const seg = (typeof Intl !== "undefined" && Intl.Segmenter) ? new Intl.Segmenter(undefined, { granularity: "grapheme" }) : null;
      const split = (s) => seg ? Array.from(seg.segment(s), (x) => x.segment) : Array.from(s);
      const space = /^\\s+$/;
      // 이모지가 든 글은 WebKit 이 가운데·오른쪽 정렬을 무시하고 왼쪽에 그린다 — 나누면 모습이 달라져 원래대로 둔다
      const emoji = /\\p{Extended_Pictographic}/u;
      // 글꼴·문자열별 글자 자리 (자주 다시 그리는 같은 글을 위해). 넘치면 비운다
      let cache = new Map();
      const layout = (ctx, mt, s) => {
        const key = ctx.font + "|" + (ctx.letterSpacing || "") + "|" + s;
        let v = cache.get(key);
        if (v) return v;
        // 글자 i 의 자리 = (i 까지 붙인 너비) − (글자 i 혼자 너비): 앞 글자와의 커닝까지 들어간다
        const parts = split(s), xs = [];
        let pre = "";
        for (const p of parts) { pre += p; xs.push(xs.length ? mt.call(ctx, pre).width - mt.call(ctx, p).width : 0); }
        v = { parts, xs, w: mt.call(ctx, s).width };
        if (cache.size > 2000) cache = new Map();
        cache.set(key, v);
        return v;
      };
      const wrap = (P) => {
        if (!P || !P.measureText) return;
        const mt = P.measureText;
        for (const name of ["fillText", "strokeText"]) {
          const orig = P[name];
          if (!orig) continue;
          P[name] = function (text, x, y) {
            const s = String(text);
            if (s.length < 2 || arguments.length > 3 || this.direction === "rtl" || emoji.test(s) || !isFinite(x) || !isFinite(y)) return orig.apply(this, arguments);
            let L;
            try { L = layout(this, mt, s); } catch (e) { return orig.apply(this, arguments); }
            if (L.parts.length < 2) return orig.apply(this, arguments);
            const a = this.textAlign;
            const x0 = a === "center" ? x - L.w / 2 : (a === "right" || a === "end") ? x - L.w : x;
            this.textAlign = "left";
            try {
              for (let i = 0; i < L.parts.length; i++) {
                if (!space.test(L.parts[i])) orig.call(this, L.parts[i], x0 + L.xs[i], y);
              }
            } finally { this.textAlign = a; }
          };
        }
      };
      wrap(window.CanvasRenderingContext2D && CanvasRenderingContext2D.prototype);
      wrap(window.OffscreenCanvasRenderingContext2D && OffscreenCanvasRenderingContext2D.prototype);
    })();
    """

    // MARK: - 긴 곡 빙수가 틀기 (빌드 65, docs/memory/SOUND-LAYER.md)

    /// 빌드 65 부터 기본 켬(레조넌스). 디버그 빌드는 이 게임 설정 › 디버그의 스위치(`musicHandKey`, 없으면 켬),
    /// `BINGSU_MUSICHAND=1/0` 이 우선. Release 는 늘 켬
    static func musicHandKey(_ dishID: String) -> String { "bingsu.debug.musicHand." + dishID }
    static func musicHandOn(_ dishID: String) -> Bool {
        #if DEBUG
        if let v = DevEnv["BINGSU_MUSICHAND"] { return v == "1" }
        return UserDefaults.standard.object(forKey: musicHandKey(dishID)) as? Bool ?? true
        #else
        return true
        #endif
    }

    /// 큰 ogg(512KB 이상, 이 게임 폴더 주소)를 `decodeAudioData` 로 풀려 하면 풀지 않고 빙수(BowlMusic)에 넘긴다.
    /// 게임에는 길이(duration)만 진짜로 맞춘 128 표본짜리 소리를 주고, 그 소리로 만든 재생 노드의 start·stop·반복을 빙수로 옮긴다.
    /// 진짜 노드는 무음으로 계속 돌아(반복 강제) 게임이 보는 onended·연결은 그대로다.
    /// 음량: 노드에서 진짜 destination 까지 이어진 Gain 들(게임 페이드·버스·빙수 마스터)을 찾아
    /// 그 AudioParam 들에 걸린 예약(setValueAtTime·램프·setTarget·취소)을 빙수로 넘긴다 — 빙수가 같은 시각에 같은 곡선으로 계산한다.
    /// 50ms 마다 지금 값·경로·소리 시계(currentTime)도 보낸다 (예약 없는 값, 시계 맞추기, 페이지가 살아 있다는 표시).
    /// 저역 필터(lowpass)는 가장 낮은 차단 주파수, StereoPanner 는 더한 값. 다른 노드(압축기 등)는 무시.
    /// 다른 소리 스크립트(Ogg 폴리필·중복 제거)보다 뒤에 넣어 가장 바깥에서 돈다 — 넘긴 곡은 그쪽에서 풀리지 않는다
    static let musicHand = """
    (() => {
      if (window.__bingsuMusic) return;
      const H = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.music;
      if (!H || !window.AudioContext || !window.AudioBufferSourceNode || !window.AudioParam) return;
      const send = (m) => { try { const r = H.postMessage(m); if (r && r.catch) r.catch(() => {}); } catch (e) {} };
      const MIN_BYTES = 512 * 1024, HOST = location.origin + "/";
      let lastCtx = null;
      const now = () => (lastCtx ? lastCtx.currentTime : 0);
      // 받은 파일 → 주소
      const urlOf = new WeakMap();
      try {
        const ra = Response.prototype.arrayBuffer;
        Response.prototype.arrayBuffer = function () { const u = String(this.url); return ra.call(this).then((b) => { try { urlOf.set(b, u); } catch (e) {} return b; }); };
      } catch (e) {}
      try {
        const xo = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (m, url) {
          try { this.__mhUrl = new URL(String(url), location.href).href; } catch (e) { this.__mhUrl = ""; }
          if (!this.__mhRS) { this.__mhRS = 1; this.addEventListener("readystatechange", () => {
            try { if (this.readyState === 4 && this.responseType === "arraybuffer" && this.response) urlOf.set(this.response, this.__mhUrl); } catch (e) {}
          }); }
          return xo.apply(this, arguments);
        };
      } catch (e) {}
      const isOgg = (b) => { try { const u = new Uint8Array(b, 0, 4); return u[0] === 0x4f && u[1] === 0x67 && u[2] === 0x67 && u[3] === 0x53; } catch (e) { return false; } };
      const fake = new WeakMap();
      const P = AudioContext.prototype, dec = P.decodeAudioData;
      P.decodeAudioData = function (buf, ok, err) {
        lastCtx = this;
        const url = buf && urlOf.get(buf);
        if (!url || url.indexOf(HOST) !== 0 || !(buf.byteLength >= MIN_BYTES) || !isOgg(buf)) return dec.apply(this, arguments);
        const ctx = this;
        const p = H.postMessage({ op: "prepare", url }).then((info) => {
          if (!info || !(info.frames > 0)) throw new Error("no info");
          const b = ctx.createBuffer(info.ch, 128, info.sr), dur = info.frames / info.sr;
          Object.defineProperty(b, "duration", { configurable: true, get: () => dur });
          fake.set(b, { url, dur });
          return b;
        }).catch(() => dec.call(ctx, buf));
        if (ok || err) p.then((b) => { if (ok) ok(b); }, (e) => { if (err) err(e); });
        return p;
      };
      // 게임이 소리 시계를 멈추고 켜는 순간 알린다
      for (const [name, run] of [["suspend", 0], ["resume", 1]]) {
        const f = P[name]; if (!f) continue;
        P[name] = function () {
          const r = f.apply(this, arguments);
          if (voices.size) { if (!run) send({ op: "state", run: 0 }); else if (r && r.then) r.then(() => send({ op: "state", run: 1 }), () => {}); }
          return r;
        };
      }
      // 음량 예약 기록: AudioParam 마다 최근 사건. 곡 경로에 든 파라미터면 바로 빙수로 넘긴다
      // WebKit 은 AudioParam 겉껍데기(JS 객체)를 버렸다 새로 만든다 — 만들 때 노드에 붙여 같은 객체로 붙잡는다
      { const B = window.BaseAudioContext ? BaseAudioContext.prototype : P, cg = B.createGain;
        if (cg) B.createGain = function () { const g = cg.apply(this, arguments); try { g.__mhG = g.gain; } catch (e) {} return g; }; }
      const gainOf = (n) => n.__mhG || (n.__mhG = n.gain);
      const pid = new WeakMap(), hist = new WeakMap(), live = new Set(); let nextP = 1, autos = 0;
      const idOf = (p) => { let i = pid.get(p); if (!i) { i = nextP++; pid.set(p, i); } return i; };
      const rec = (p, e) => {
        let h = hist.get(p); if (!h) hist.set(p, (h = []));
        h.push(e); if (h.length > 32) h.splice(0, h.length - 32);
        const i = pid.get(p); if (i && live.has(i)) { autos++; send({ op: "auto", p: i, e: [e] }); }
      };
      const AP = AudioParam.prototype;
      for (const [name, kind] of [["setValueAtTime", "set"], ["linearRampToValueAtTime", "lin"], ["exponentialRampToValueAtTime", "exp"]]) {
        const f = AP[name]; if (!f) continue;
        AP[name] = function (v, t) { const r = f.apply(this, arguments); rec(this, [kind, Number(t) || 0, Number(v), 0]); return r; };
      }
      { const f = AP.setTargetAtTime; if (f) AP.setTargetAtTime = function (v, t, tc) { const r = f.apply(this, arguments); rec(this, ["tgt", Number(t) || 0, Number(v), Number(tc) || 0]); return r; }; }
      { const f = AP.cancelScheduledValues; if (f) AP.cancelScheduledValues = function (t) { const r = f.apply(this, arguments); rec(this, ["cancel", Number(t) || 0, 0, 0]); return r; }; }
      { const f = AP.cancelAndHoldAtTime; if (f) AP.cancelAndHoldAtTime = function (t) { const r = f.apply(this, arguments); rec(this, ["hold", Number(t) || 0, 0, 0]); return r; }; }
      { const d = Object.getOwnPropertyDescriptor(AP, "value");
        if (d && d.set) Object.defineProperty(AP, "value", { configurable: true, enumerable: d.enumerable, get: d.get,
          set(v) { d.set.call(this, v); rec(this, ["cancel", 0, 0, 0]); rec(this, ["set", now(), Number(v), 0]); } }); }
      // 연결 추적: 노드 → 이어진 노드들 (AudioParam 연결은 음량 계산에서 뺀다)
      const edges = new WeakMap();
      const AN = AudioNode.prototype, con = AN.connect, dis = AN.disconnect;
      AN.connect = function (dest) {
        if (dest instanceof AudioNode) { let s = edges.get(this); if (!s) edges.set(this, (s = new Set())); s.add(dest); }
        return con.apply(this, arguments);
      };
      AN.disconnect = function (dest) {
        const s = edges.get(this);
        if (s) { if (dest instanceof AudioNode) s.delete(dest); else if (dest === undefined || typeof dest === "number") s.clear(); }
        return dis.apply(this, arguments);
      };
      const SPN = window.StereoPannerNode;
      // [음량, 차단 Hz, 좌우, [[파라미터 id, 지금 값]...]] — 음량이 가장 큰 경로
      const walk = (node, depth, g, cut, pan, ps) => {
        if (node instanceof AudioDestinationNode) return [g, cut, pan, ps];
        if (depth > 32) return null;
        if (node instanceof GainNode) { const gp = gainOf(node), v = gp.value; g *= v; ps = ps.concat([[idOf(gp), v, gp]]); }
        else if (node instanceof BiquadFilterNode && node.type === "lowpass") cut = Math.min(cut, node.frequency.value);
        else if (SPN && node instanceof SPN) pan += node.pan.value;
        const s = edges.get(node); if (!s) return null;
        let best = null;
        for (const d of s) { const r = walk(d, depth + 1, g, cut, pan, ps); if (r && (!best || r[0] > best[0])) best = r; }
        return best;
      };
      // 경로에 처음 든 파라미터는 그동안의 예약을 통째로 넘긴다
      const measure = (n) => {
        const r = walk(n, 0, 1, 24000, 0, []) || [0, 24000, 0, []];
        for (const x of r[3]) { if (!live.has(x[0])) { live.add(x[0]); send({ op: "auto", p: x[0], reset: true, e: hist.get(x[2]) || [] }); } }
        r[3] = r[3].map((x) => [x[0], Math.round(x[1] * 100000) / 100000]);
        return r;
      };
      const SP = AudioBufferSourceNode.prototype, D = (k) => Object.getOwnPropertyDescriptor(SP, k);
      const dBuf = D("buffer"), dLoop = D("loop"), dLS = D("loopStart"), dLE = D("loopEnd");
      const voices = new Map(); let nextId = 1, ticker = 0, last = [];
      const tick = () => {
        if (!voices.size) { clearInterval(ticker); ticker = 0; return; }
        const v = []; let ct = 0;
        for (const [id, x] of voices) {
          const m = measure(x.n); ct = x.ctx.currentTime;
          v.push([id, Math.round(m[0] * 10000) / 10000, Math.round(m[1]), Math.round(Math.max(-1, Math.min(1, m[2])) * 1000) / 1000,
                  x.n.playbackRate.value, x.ctx.state === "running" ? 1 : 0, m[3]]);
        }
        last = v; send({ op: "tick", ct, v });
      };
      const cbs = P.createBufferSource;
      P.createBufferSource = function () {
        const n = cbs.apply(this, arguments), ctx = this;
        lastCtx = ctx;
        let hand = null, loop = false, ls = 0, le = 0, id = 0;
        const realStart = n.start, realStop = n.stop;
        Object.defineProperties(n, {
          buffer: { configurable: true, get() { return hand ? hand.b : dBuf.get.call(n); },
                    set(b) { const f = b && fake.get(b); hand = f ? { ...f, b } : null; dBuf.set.call(n, b); if (hand) dLoop.set.call(n, true); } },
          loop: { configurable: true, get() { return hand ? loop : dLoop.get.call(n); }, set(v) { loop = !!v; if (!hand) dLoop.set.call(n, v); } },
          loopStart: { configurable: true, get() { return hand ? ls : dLS.get.call(n); }, set(v) { ls = Number(v) || 0; if (!hand) dLS.set.call(n, v); } },
          loopEnd: { configurable: true, get() { return hand ? le : dLE.get.call(n); }, set(v) { le = Number(v) || 0; if (!hand) dLE.set.call(n, v); } },
        });
        const finish = () => { if (id) { voices.delete(id); send({ op: "stop", v: id, delay: 0 }); id = 0; } };
        n.start = function (when, offset, duration) {
          if (!hand) return realStart.apply(n, arguments);
          realStart.call(n, when || 0);
          id = nextId++;
          voices.set(id, { n, ctx, stop: () => { try { realStop.call(n); } catch (e) {} } });
          n.addEventListener("ended", finish);
          const m = measure(n), ct = ctx.currentTime;
          send({ op: "play", v: id, url: hand.url, ct, when: Number(when) || 0, delay: Math.max(0, (Number(when) || 0) - ct), offset: Number(offset) || 0,
                 loop, ls, le, rate: n.playbackRate.value, g: m[0], cut: m[1], pan: m[2], path: m[3] });
          if (duration !== undefined) n.stop((Number(when) || ct) + Number(duration));
          if (!ticker) ticker = setInterval(tick, 50);
        };
        n.stop = function (when) {
          if (!hand || !id) return realStop.apply(n, arguments);
          const ct = ctx.currentTime;
          send({ op: "stop", v: id, when: Number(when) || 0, delay: Math.max(0, (Number(when) || 0) - ct) });
          return realStop.apply(n, arguments);
        };
        return n;
      };
      window.__bingsuMusic = {
        ended(id) { const x = voices.get(id); if (x) x.stop(); },
        count: () => voices.size,
        last: () => last,
        autos: () => autos,  // 곡 경로 음량 예약을 빙수로 넘긴 수 (시험용)   // 마지막으로 보낸 [id, 음량, 차단 Hz, 좌우, 속도, 돌고 있나, 경로] (시험용)
      };
    })();
    """
}
