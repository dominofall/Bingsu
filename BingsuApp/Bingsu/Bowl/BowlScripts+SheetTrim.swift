import Foundation

// 기술 효과 그림판 자르기 (레조넌스, 디버그 시험) — docs/memory/ADAPTERS.md B
//
// 배틀에 들어갈 때마다 기술 효과 그림판(`Graphics/Animations/*.png`, 192 칸)을 통째로 풀어 쥐는데
// 칠해진 픽셀은 판마다 1~9% 다. 페이지에서 WebKit 이 한 번 푼 판을 칸마다 칠해진 범위만 떼어 작은
// ImageBitmap 들로 나누고, 큰 판은 바로 close() 한다. 다시 인코딩하지 않으니 점 단위로 같다.
// 게임에는 원래 크기의 빈 OffscreenCanvas(그리기 전에는 메모리를 잡지 않는다)를 건네고,
// 그 캔버스를 원본으로 그리는 drawImage 만 잘라 둔 조각으로 바꿔 그린다.
extension BowlScripts {
    /// 효과음 캐시 비우기 (레조넌스, 디버그 시험) — docs/memory/ADAPTERS.md "효과음이 쌓이는 진짜 이유".
    /// 소리 장치의 dispose 끝에 `R.clear()` 를 덧붙인다. 게임도 메모리 정리 때 같은 일을 한다 (`C=Ao(()=>{R.clear()})`)
    static let sfxReleasePatch = PokemonSchemeHandler.Patch(
        file: "sessionFit-", find: "s.clear(),w=null,m=null}}}var Lr=",
        put: "s.clear(),w=null,m=null,R.clear()}}}var Lr=", label: "sfx release")
    static func sfxReleaseKey(_ dishID: String) -> String { "bingsu.debug.sfxRelease." + dishID }
    static func sfxReleaseOn(_ dishID: String) -> Bool {
        #if DEBUG
        if let v = DevEnv["BINGSU_SFXRELEASE"] { return v == "1" }
        return UserDefaults.standard.bool(forKey: sfxReleaseKey(dishID))
        #else
        return false
        #endif
    }

    static func sheetTrimKey(_ dishID: String) -> String { "bingsu.debug.sheetTrim." + dishID }
    static func sheetTrimOn(_ dishID: String) -> Bool {
        #if DEBUG
        if let v = DevEnv["BINGSU_SHEETTRIM"] { return v == "1" }
        return UserDefaults.standard.bool(forKey: sheetTrimKey(dishID))
        #else
        return false
        #endif
    }

    /// 메모리 계기(gauge) 뒤에 넣는다 — 잘라 낸 조각을 계기가 그대로 센다
    static let sheetTrim = """
    (() => {
      if (window.__bingsuTrim) return;
      const cib = window.createImageBitmap, OC = window.OffscreenCanvas;
      if (!cib || !OC) return;
      const RX = /\\/Graphics\\/Animations\\/[^?#]+\\.png([?#]|$)/i;
      const CELL = 192, PAD = 2, MIN_BYTES = 1 << 20, MAX_FILL = 0.6;
      const stat = { sheets: 0, kept: 0, fullMB: 0, trimMB: 0, draws: 0, pieces: 0, whole: 0, materialized: 0, failed: 0, ms: 0 };
      // 받은 파일 → 주소
      const urlOf = new WeakMap();
      try {
        const rb = Response.prototype.blob;
        Response.prototype.blob = function () { const u = String(this.url); return rb.call(this).then((b) => { try { urlOf.set(b, u); } catch (e) {} return b; }); };
      } catch (e) {}
      const boxesOf = new Map();   // 주소 → 칸마다 칠해진 범위 (한 번만 잰다)
      const meta = new WeakMap();  // 빈 캔버스 → { w, h, cols, rows, cells }
      // 칸마다 투명도 0 이 아닌 범위 (+PAD, 칸 안으로)
      const scan = (full, w, h) => {
        const c = new OC(w, h), g = c.getContext("2d", { willReadFrequently: true });
        g.drawImage(full, 0, 0);
        const d = g.getImageData(0, 0, w, h).data;
        c.width = 0; c.height = 0;
        const cols = Math.ceil(w / CELL), rows = Math.ceil(h / CELL), out = [];
        for (let r = 0; r < rows; r++) for (let q = 0; q < cols; q++) {
          const x0 = q * CELL, y0 = r * CELL, x1 = Math.min(w, x0 + CELL), y1 = Math.min(h, y0 + CELL);
          let a = x1, b = y1, e = -1, f = -1;
          for (let y = y0; y < y1; y++) {
            let i = (y * w + x0) * 4 + 3;
            for (let x = x0; x < x1; x++, i += 4) if (d[i]) { if (x < a) a = x; if (x > e) e = x; if (y < b) b = y; if (y > f) f = y; }
          }
          out.push(e < 0 ? null : [Math.max(x0, a - PAD), Math.max(y0, b - PAD), Math.min(x1, e + 1 + PAD), Math.min(y1, f + 1 + PAD)]);
        }
        return out;
      };
      const trim = async (blob, url) => {
        const t0 = performance.now();
        const full = await cib.call(window, blob);
        const w = full.width, h = full.height;
        if (w * h * 4 < MIN_BYTES) return full;
        let boxes = boxesOf.get(url);
        if (!boxes) { boxes = scan(full, w, h); boxesOf.set(url, boxes); }
        let area = 0; for (const b of boxes) if (b) area += (b[2] - b[0]) * (b[3] - b[1]);
        stat.sheets++;
        if (area > w * h * MAX_FILL) { stat.kept++; return full; }
        const cells = await Promise.all(boxes.map((b) => b ? cib.call(window, full, b[0], b[1], b[2] - b[0], b[3] - b[1]).then((bmp) => ({ x: b[0], y: b[1], w: b[2] - b[0], h: b[3] - b[1], bmp })) : null));
        full.close();
        const ph = new OC(w, h);
        const m = { w, h, cols: Math.ceil(w / CELL), rows: Math.ceil(h / CELL), cells };
        meta.set(ph, m);
        // 게임이 ImageBitmap 처럼 닫으면 조각도 닫는다
        ph.close = () => { for (const c of m.cells) if (c) try { c.bmp.close(); } catch (e) {} };
        stat.fullMB += w * h * 4 / 1048576; stat.trimMB += area * 4 / 1048576; stat.ms += performance.now() - t0;
        return ph;
      };
      window.createImageBitmap = function (src) {
        const url = arguments.length === 1 && src instanceof Blob ? urlOf.get(src) : null;
        if (!url || !RX.test(url)) return cib.apply(window, arguments);
        return trim(src, url).catch(() => { stat.failed++; return cib.call(window, src); });
      };
      // 잘라 둔 판을 다른 길(무늬 · 3D · 비트맵 만들기)로 쓰면 원래 판을 되살린다 — 그 판은 줄지 않는다
      const materialize = (ph) => {
        const m = meta.get(ph); if (!m) return;
        meta.delete(ph); stat.materialized++;
        const g = ph.getContext("2d");
        for (const c of m.cells) if (c) draw.call(g, c.bmp, c.x, c.y);
      };
      let draw = null;
      const wrap = (P) => {
        if (!P || !P.drawImage) return;
        const d = P.drawImage; if (!draw) draw = d;
        P.drawImage = function (img) {
          const m = img && meta.get(img);
          if (!m) return d.apply(this, arguments);
          const n = arguments.length;
          let sx = 0, sy = 0, sw = m.w, sh = m.h, dx, dy, dw = m.w, dh = m.h;
          if (n === 3) { dx = arguments[1]; dy = arguments[2]; }
          else if (n === 5) { dx = arguments[1]; dy = arguments[2]; dw = arguments[3]; dh = arguments[4]; }
          else if (n === 9) { [sx, sy, sw, sh, dx, dy, dw, dh] = Array.prototype.slice.call(arguments, 1).map(Number); }
          else return d.apply(this, arguments);
          // 음수 폭은 사각형을 뒤집지 않고 바로잡는다 (명세)
          if (sw < 0) { sx += sw; sw = -sw; } if (sh < 0) { sy += sh; sh = -sh; }
          if (dw < 0) { dx += dw; dw = -dw; } if (dh < 0) { dy += dh; dh = -dh; }
          if (!(sw > 0 && sh > 0) || !(dw !== 0 && dh !== 0)) return;
          stat.draws++; if (n !== 9) stat.whole++;
          const kx = dw / sw, ky = dh / sh;
          const q0 = Math.max(0, Math.floor(sx / CELL)), q1 = Math.min(m.cols - 1, Math.floor((sx + sw - 1e-9) / CELL));
          const r0 = Math.max(0, Math.floor(sy / CELL)), r1 = Math.min(m.rows - 1, Math.floor((sy + sh - 1e-9) / CELL));
          for (let r = r0; r <= r1; r++) for (let q = q0; q <= q1; q++) {
            const c = m.cells[r * m.cols + q]; if (!c) continue;
            const x0 = Math.max(sx, c.x), y0 = Math.max(sy, c.y), x1 = Math.min(sx + sw, c.x + c.w), y1 = Math.min(sy + sh, c.y + c.h);
            if (x1 <= x0 || y1 <= y0) continue;
            stat.pieces++;
            d.call(this, c.bmp, x0 - c.x, y0 - c.y, x1 - x0, y1 - y0, dx + (x0 - sx) * kx, dy + (y0 - sy) * ky, (x1 - x0) * kx, (y1 - y0) * ky);
          }
        };
        const cp = P.createPattern;
        if (cp) P.createPattern = function (img) { if (img && meta.has(img)) materialize(img); return cp.apply(this, arguments); };
      };
      wrap(window.CanvasRenderingContext2D && CanvasRenderingContext2D.prototype);
      wrap(window.OffscreenCanvasRenderingContext2D && OffscreenCanvasRenderingContext2D.prototype);
      // 잘라 둔 판으로 비트맵을 또 만들면 되살린 다음에
      { const c2 = window.createImageBitmap;
        window.createImageBitmap = function (src) { if (src && meta.has(src)) materialize(src); return c2.apply(window, arguments); }; }
      for (const G of [window.WebGLRenderingContext, window.WebGL2RenderingContext]) {
        if (!G) continue;
        for (const k of ["texImage2D", "texSubImage2D"]) {
          const f = G.prototype[k]; if (!f) continue;
          G.prototype[k] = function () { for (const a of arguments) if (a && typeof a === "object" && meta.has(a)) materialize(a); return f.apply(this, arguments); };
        }
      }
      window.__bingsuTrim = { stat: () => ({ ...stat, fullMB: +stat.fullMB.toFixed(1), trimMB: +stat.trimMB.toFixed(1), ms: Math.round(stat.ms) }), isTrimmed: (x) => meta.has(x), cells: (x) => meta.get(x) };
    })();
    """
}
