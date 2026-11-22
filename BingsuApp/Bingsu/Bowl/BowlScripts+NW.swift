import Foundation

extension BowlScripts {
    /// RPG Maker MV·MZ 용 NW.js 흉내 (문서 시작, `.rpgMakerMV` 만). 명세 docs/engines/IMPLEMENTATION-mvmz.md §3.
    ///
    /// 엔진은 `typeof require === "function" && typeof process === "object"` 면 NW.js(PC)로 보고 `save/` 에 파일로 저장한다.
    /// 그 파일 읽기·쓰기를 같은 출처(`bingsu-mv://game`)로 보내는 **동기 XHR** 로 바꾸고, 스킴 핸들러(GreenTeaSchemeHandler)가
    /// `save/` 아래 정해진 이름만 저장 데이터 폴더에 쓴다. 그 밖의 쓰기는 403 → 여기서 EACCES 오류로 바뀐다.
    /// `require` 는 fs·path·os·nw.gui 만 준다. 창·메뉴·개발자 도구는 아무것도 안 하는 객체, 종료·외부 링크는 네이티브(`mv` 메시지)로.
    /// 경로는 게임 루트를 `/` 로 둔다 (MZ main.js 는 `/private/var` 로 시작하는 경로를 막는다).
    static func nwShim(engine: MVMZInfo.Engine) -> String {
        """
        (() => {
        \(nodeKit)
        \(nwKit)
          const ENGINE = "\(engine.rawValue)";
          const ORIGIN = "\(GreenTeaSchemeHandler.origin)";
          const post = (body) => { try { window.webkit.messageHandlers.bowl.postMessage(body); } catch (e) {} };
          const native = (body) => { try { window.webkit.messageHandlers.mv.postMessage(body); } catch (e) {} };
          const log = (msg) => post({ event: "mv", msg: String(msg) });
          const noop = () => {};
          const quit = () => { log("quit"); native({ op: "quit" }); };

          // ---- path·Buffer·fs·os: Node 흉내 공용 부품 (BowlScripts.nodeKit, 게임 루트 = "/") ----
          const kit = makeNodeKit({ origin: ORIGIN, cwd: "/", log, compat: (what, file) => { log("compat " + what + (file ? " @" + file : "")); post({ event: "compat", msg: String(what).slice(0, 200) }); } });
          const { path, Buf, fs, os } = kit;
          if (typeof window.Buffer === "undefined") try { Object.defineProperty(window, "Buffer", { configurable: true, writable: true, value: Buf }); } catch (e) {}

          // ---- process ----
          const proc = {
            platform: "linux", arch: "arm64", env: {}, argv: [], execArgv: [], execPath: "/", version: "", versions: {}, title: "", pid: 1,
            cwd: () => "/", chdir: noop, exit: quit, on: noop, once: noop, off: noop, removeListener: noop, removeAllListeners: noop, emit: noop,
            nextTick: (fn, ...a) => Promise.resolve().then(() => fn(...a)),
            hrtime: (prev) => { const t = performance.now(), s = Math.floor(t / 1000), n = Math.floor((t % 1000) * 1e6); return prev ? [s - prev[0], n - prev[1]] : [s, n]; },
            memoryUsage: () => ({ rss: 0, heapTotal: 0, heapUsed: 0, external: 0 }),
            mainModule: { filename: "/index.html" },
          };

          // ---- nw.gui: NW.js 흉내 공용 부품 (BowlScripts.nwKit). MV·MZ 는 창 닫기 = 바로 끝내기, 데이터 폴더 = 게임 루트 ----
          const gui = makeNwGui({
            quit, dataPath: "/", size: () => [innerWidth, innerHeight],
            openExternal: (url) => { log("openExternal"); native({ op: "open", url: String(url) }); },
            compat: (what) => post({ event: "compat", msg: String(what).slice(0, 200) }),
          });

          // ---- require ----
          const modules = { fs, path, os, "nw.gui": gui };
          const asked = new Set();
          const require = function require(name) {
            const n = String(name).replace(/^node:/, "");
            const ok = Object.prototype.hasOwnProperty.call(modules, n);
            if (!asked.has(n)) { asked.add(n); log("require " + n + (ok ? "" : " missing")); if (!ok) post({ event: "compat", msg: "require('" + n.slice(0, 80) + "')" }); }
            if (ok) return modules[n];
            const e = new Error("Cannot find module '" + n + "'"); e.code = "MODULE_NOT_FOUND"; throw e;
          };
          const def = (k, v) => { try { Object.defineProperty(window, k, { configurable: true, writable: true, value: v }); } catch (e) {} };
          def("require", require); def("process", proc);
          if (typeof window.nw === "undefined") def("nw", gui);
          window.close = quit;

          // ---- 엔진이 뜬 뒤: 소리 형식, 다시 불러오기, 진단 로그 ----
          let hooked = false;
          const afterEngine = () => {
            if (hooked || !window.SceneManager) return;
            hooked = true;
            // MZ 의 오류 화면 "다시 시도" 는 chrome.runtime.reload() 를 부른다 (NW.js 전용) → 그냥 새로고침
            try { SceneManager.reloadGame = () => location.reload(); } catch (e) {}
            let via = "-";
            try {
              if (ENGINE === "mv" && window.WebAudio) {
                // MV 는 canPlayType('audio/ogg') 가 빈 문자열이면 .m4a 를 찾는데 PC 판엔 .m4a 가 없는 일이 많다. 빙수 Ogg 폴리필이 푼다
                WebAudio.canPlayOgg = () => true; via = "polyfill";
              } else if (ENGINE === "mz" && window.Utils && Utils.canPlayOgg) {
                via = Utils.canPlayOgg() ? "native" : "vorbisdecoder";
              }
            } catch (e) {}
            let ext = ".ogg";
            try { if (window.AudioManager && AudioManager.audioFileExt) ext = AudioManager.audioFileExt(); } catch (e) {}
            log("audio ext=" + ext + " via=" + via);
            try { log("ua mobile=" + (window.Utils && Utils.isMobileDevice ? Utils.isMobileDevice() : "?") + " nwjs=" + (window.Utils && Utils.isNwjs ? Utils.isNwjs() : "?") + " " + navigator.userAgent); } catch (e) {}
          };
          document.addEventListener("DOMContentLoaded", afterEngine);
          window.addEventListener("load", afterEngine);

          // ---- 일시정지에서 돌아올 때: 멈춘 동안의 시간을 따라잡으려고 한 프레임에 여러 번 갱신하지 않게 ----
          window.__bingsuResumeHook = () => {
            const S = window.SceneManager; if (!S) return;
            const now = performance.now();
            if (typeof S._currentTime === "number") { const gap = now - S._currentTime; S._currentTime = now; log("resume _currentTime gap=" + gap.toFixed(0) + "ms"); }
            if (typeof S._smoothDeltaTime === "number") { S._smoothDeltaTime = 1; S._elapsedTime = 0; log("resume smoothDelta reset"); }
          };
          log("shim " + ENGINE);
        })();
        """
    }

    /// NW.js 흉내 공용 부품 (`nw.gui`·`window.nw`). MV·MZ(`nwShim`)와 일반 NW.js(`electronShim` 의 NW 모드)가 같이 쓴다.
    /// 명세 docs/engines/IMPLEMENTATION-web3.md §2.
    ///
    /// `makeNwGui(o)` — o: `{ quit(), openExternal(url), compat(what), dataPath, size() → [w, h], resize(w, h)?, fullscreen(on)?,
    /// isFullscreen()?, zoom(level)?, closeEmits?, clipboard?, manifest? }`
    /// - `Window.get()` 은 창 하나(Proxy). 크기·전체 화면·`zoomLevel` 은 o 의 함수로 빙수 화면 맞춤에 잇고, 창 꾸미기(위치·최소화·개발자 도구 …)는
    ///   아무것도 안 한다. 목록에 없는 이름은 호환 보고(`nw:Window.이름`)를 남기고 "창을 돌려주는 함수"를 준다(게임이 멈추지 않게).
    /// - `closeEmits` 면 `close()` 가 `close` 를 들은 게임에 먼저 알리고(NW.js 와 같이 게임이 `close(true)` 를 불러야 닫힘), 아니면 바로 끝낸다(MV·MZ 그대로).
    static let nwKit = #"""
    const makeNwGui = (o) => {
      const noop = () => {};
      const compat = o.compat || noop;
      const known = (obj, name) => new Proxy(obj, {
        get: (t, k, r) => {
          if (typeof k === "symbol" || k in t) return Reflect.get(t, k, r);
          if (k === "then" || k === "toJSON" || k === "default" || k === "__esModule") return undefined;
          // 예전처럼 undefined (있는지 보고 갈라지는 게임의 흐름을 바꾸지 않게). 기록만 남긴다
          compat("nw:" + name + "." + String(k).slice(0, 60));
          return undefined;
        },
      });
      // ---- 창 ----
      const handlers = new Map();
      const off = (ev, fn) => { const l = handlers.get(ev); if (l) { const i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); } return win; };
      const on = (ev, fn) => { if (typeof fn === "function") { const l = handlers.get(ev) || []; l.push(fn); handlers.set(ev, l); } return win; };
      const emit = (ev, ...a) => {
        const l = handlers.get(ev); if (!l || !l.length) return false;
        for (const f of l.slice()) { try { f.apply(win, a); } catch (e) { setTimeout(() => { throw e; }); } }
        return true;
      };
      let closing = false, closed = false, zoom = 0;
      const close = (force) => {
        if (closed) return;
        if (!force && o.closeEmits && !closing && (handlers.get("close") || []).length) {
          closing = true; try { emit("close"); } finally { closing = false; }
          return;
        }
        closed = true; emit("closed"); o.quit();
      };
      const fs = (on) => { if (o.fullscreen) o.fullscreen(on); return win; };
      const isFs = () => (o.isFullscreen ? !!o.isFullscreen() : true);
      const self = () => win;
      const winBase = {
        get width() { return o.size()[0]; }, set width(v) { if (o.resize) o.resize(v, o.size()[1]); },
        get height() { return o.size()[1]; }, set height(v) { if (o.resize) o.resize(o.size()[0], v); },
        x: 0, y: 0, get isFullscreen() { return isFs(); }, isKioskMode: false, isTransparent: false, isAlwaysOnTop: false,
        menu: null, title: "", window, cookies: { get: noop, getAll: noop, set: noop, remove: noop, onChanged: { addListener: noop } },
        get zoomLevel() { return zoom; }, set zoomLevel(v) { const n = Number(v); if (!Number.isFinite(n)) return; zoom = n; if (o.zoom) o.zoom(n); },
        on, once: (ev, fn) => { const w = function (...a) { off(ev, w); return fn.apply(this, a); }; return on(ev, w); },
        addListener: on, off, removeListener: off, removeAllListeners: (ev) => { if (ev) handlers.delete(ev); else handlers.clear(); return win; },
        listeners: (ev) => (handlers.get(ev) || []).slice(), emit,
        close, hide: self, show: self, focus: self, blur: self, minimize: self, maximize: self, unmaximize: self, restore: self,
        moveTo: self, moveBy: self, setPosition: self, setMinimumSize: self, setMaximumSize: self, setResizable: self, setAlwaysOnTop: self,
        setVisibleOnAllWorkspaces: self, canSetVisibleOnAllWorkspaces: () => false, setShowInTaskbar: self, requestAttention: self,
        setProgressBar: self, setBadgeLabel: self, setTransparent: self, setShadow: self, setInputMethodState: self,
        showDevTools: self, closeDevTools: self, isDevToolsOpen: () => false, getPrinters: noop,
        resizeTo: (w, h) => { if (o.resize) o.resize(w, h); return win; },
        resizeBy: (dw, dh) => { const [w, h] = o.size(); if (o.resize) o.resize(w + (Number(dw) || 0), h + (Number(dh) || 0)); return win; },
        enterFullscreen: () => fs(true), leaveFullscreen: () => fs(false), toggleFullscreen: () => fs(!isFs()),
        enterKioskMode: () => fs(true), leaveKioskMode: () => fs(false), toggleKioskMode: () => fs(!isFs()),
        reload: () => location.reload(), reloadIgnoringCache: () => location.reload(), reloadDev: () => location.reload(),
        eval: (frame, code) => (0, eval)(String(code)), evalNW: (frame, code) => (0, eval)(String(code)),
      };
      const win = new Proxy(winBase, {
        get: (t, k) => {
          if (k in t) return t[k];
          if (typeof k === "symbol" || k === "then" || k === "toJSON") return undefined;
          compat("nw:Window." + String(k).slice(0, 60));
          return () => win;
        },
        set: (t, k, v) => { t[k] = v; return true; },
      });
      // ---- 그 밖 ----
      class Menu { constructor(opt) { this.items = []; this.type = (opt && opt.type) || "contextmenu"; } append(i) { this.items.push(i); } insert(i, n) { this.items.splice(n, 0, i); }
                   remove(i) { const n = this.items.indexOf(i); if (n >= 0) this.items.splice(n, 1); } removeAt(n) { this.items.splice(n, 1); } popup() {} createMacBuiltin() {} }
      class MenuItem { constructor(opt) { Object.assign(this, opt || {}); } on() {} }
      class Tray { constructor(opt) { Object.assign(this, opt || {}); } remove() {} on() {} }
      class Shortcut { constructor(opt) { Object.assign(this, opt || {}); } on() {} }
      let clip = "";
      const clipboard = {
        get: (type) => (!type || type === "text" ? clip : ""),
        set: (data, type) => {
          if (type && type !== "text") { compat("nw:Clipboard.set(" + String(type).slice(0, 20) + ")"); return; }
          clip = String(data);
          if (o.clipboard) try { navigator.clipboard.writeText(clip).catch(noop); } catch (e) {}
        },
        clear: () => { clip = ""; }, readAvailableTypes: () => ["text"],
      };
      const screenInfo = () => { const [w, h] = o.size(); return { id: 1, bounds: { x: 0, y: 0, width: w, height: h }, work_area: { x: 0, y: 0, width: w, height: h }, scaleFactor: 1, isBuiltIn: true, rotation: 0, touchSupport: 0 }; };
      return {
        App: known({
          quit: o.quit, closeAllWindows: () => close(), argv: [], fullArgv: [], filteredArgv: [], manifest: o.manifest || {},
          dataPath: o.dataPath, startPath: o.startPath || "/", clearCache: noop, clearAppCache: noop, on: noop, once: noop, removeListener: noop,
          setCrashDumpDir: noop, crashBrowser: noop, crashRenderer: noop, getProxyForURL: () => "DIRECT", setProxyConfig: noop,
          registerGlobalHotKey: noop, unregisterGlobalHotKey: noop, addOriginAccessWhitelistEntry: noop, removeOriginAccessWhitelistEntry: noop,
          enableComponent: noop, getComponentInfo: noop, updateComponent: noop,
        }, "App"),
        Window: { get: () => win, open: (url, opt, cb) => { compat("nw:Window.open"); if (typeof cb === "function") setTimeout(() => cb(win), 0); return win; },
                  getAll: (cb) => { if (typeof cb === "function") setTimeout(() => cb([win]), 0); } },
        Menu, MenuItem, Tray, Shortcut,
        Shell: known({ openExternal: (url) => o.openExternal(String(url)), openItem: () => compat("nw:Shell.openItem"),
                       showItemInFolder: () => compat("nw:Shell.showItemInFolder") }, "Shell"),
        Screen: known({ Init: noop, get screens() { return [screenInfo()]; }, on: noop, removeListener: noop, chooseDesktopMedia: () => { compat("nw:Screen.chooseDesktopMedia"); } }, "Screen"),
        Clipboard: { get: () => clipboard },
      };
    };
    """#

    /// 픽셀 아트를 흐리지 않게 (이 게임 설정 › 화면 › "픽셀 선명하게")
    static let pixelatedCSS = """
    (() => {
      const s = document.createElement("style");
      s.textContent = "canvas,video{image-rendering:pixelated}";
      (document.head || document.documentElement).appendChild(s);
    })();
    """
}
