import Foundation

/// 유리그릇에 주입하는 JS. 세 가지 일만 한다:
/// 1. 냉동실: localStorage 스냅샷 복원 / 주기 전송   2. 온도계: rAF 프레임 측정   3. 숟가락: KeyboardEvent 합성
enum BowlScripts {
    /// 문서 시작 전: 냉동실 복원 + 공용 브리지
    /// `freezer == false`(원격 웹 게임)면 localStorage 를 읽지도, 파일로 보내지도 않는다 — 로그인 토큰이 파일로 새는 것을 막기 위해.
    static func atDocumentStart(restore: Freezer.Snapshot?, keyPrefix: String, freezer: Bool, desktopSpoof: Bool,
                                renderScale: Double? = nil, pixel: Bool = false, fpsCap: Int? = nil, volume: Double = 1, keysToDocument: Bool = false) -> String {
        let restoreJSON: String
        if let restore, let data = try? JSONSerialization.data(withJSONObject: ["at": restore.savedAt, "data": restore.entries] as [String: Any]),
           let s = String(data: data, encoding: .utf8) {
            restoreJSON = s
        } else { restoreJSON = "null" }
        return """
        (() => {
          const PREFIX = \(jsString(keyPrefix));
          // 냉동실 스냅샷은 원래 getItem 으로 읽는다. 디버그 순간이동(resonanceWarp)이 게임에게만 위치를 바꿔 보여 줄 때
          // 바뀐 세이브가 save.json 으로 새지 않게 하려는 것이다 (이 스크립트가 그보다 먼저 돈다)
          const rawGet = Storage.prototype.getItem;
          const FREEZER = \(freezer ? "true" : "false");
          const DESKTOP = \(desktopSpoof ? "true" : "false");
          // RPG Maker MV·MZ 는 document 에서 키를 듣는다 (window 에 보낸 이벤트는 document 로 내려가지 않음)
          const KEYS_TO_DOCUMENT = \(keysToDocument ? "true" : "false");
          const restore = FREEZER ? \(restoreJSON) : null;
          // 냉동실 → localStorage (앱 파일이 진실의 원천: 5초마다 갱신되므로 최대 5초 손실)
          // MARK 는 네이티브가 save.json 을 쓴 시각. 파일이 더 새로우면(되돌리기·가져오기·iCloud) 파일로 덮는다.
          // 같지 않다가 아니라 "더 새로울 때만" 덮는 게 중요하다 (2026-12-01 제보):
          // restore 는 게임을 열 때 한 번 박히는데 MARK 는 5초마다 갱신되므로, 열고 5초면 둘이 어긋난다.
          // 같지 않다로 보면 그 뒤 다시 불러올 때마다(메모리 부족으로 죽거나 게임이 스스로 새로고침)
          // 지금 세이브를 지우고 "게임을 연 순간"으로 되돌려 버린다.
          const MARK = \(jsString(Freezer.markerKey));
          let restored = "none";
          try {
            if (restore) {
              const mine = Object.keys(localStorage).filter(k => k.startsWith(PREFIX));
              const mark = localStorage.getItem(MARK);
              if (!mine.length || !(Number(mark) >= restore.at)) {
                for (const k of mine) localStorage.removeItem(k);
                for (const [k, v] of Object.entries(restore.data)) localStorage.setItem(k, v);
                localStorage.setItem(MARK, String(restore.at));
                restored = mine.length ? "file-changed" : "empty";
              } else { restored = "up-to-date"; }
            }
          } catch (e) { restored = "error"; }

          const post = (name, body) => { try { window.webkit.messageHandlers[name].postMessage(body); } catch (e) {} };

          // 화질 보통·낮음(빌드 53: 2배·1.5배 상한): 게임(Phaser·Three.js)이 캔버스 해상도를 정하기 전에 devicePixelRatio 를 덮어쓴다.
          // 발열로 실행 중에 바꿀 수 있게(setRenderScale) 늘 게터를 둔다. 값이 없으면 기기 값 그대로.
          // 도트 게임(캔버스가 image-rendering: pixelated 등)은 정수 배율로 내려 도트가 고르게 커지게 한다
          let RENDER_SCALE = \(renderScale.map { String($0) } ?? "null"), PIXEL = \(pixel ? "true" : "false");
          const dprDesc = (() => { let o = window; while (o) { const d = Object.getOwnPropertyDescriptor(o, "devicePixelRatio"); if (d) return d; o = Object.getPrototypeOf(o); } return null; })();
          const realDpr = () => { try { return dprDesc && dprDesc.get ? dprDesc.get.call(window) : (dprDesc ? dprDesc.value : 1); } catch (e) { return 1; } };
          const dprNow = () => { if (!RENDER_SCALE) return realDpr(); return PIXEL ? Math.max(1, Math.floor(RENDER_SCALE)) : RENDER_SCALE; };
          try { Object.defineProperty(window, "devicePixelRatio", { configurable: true, get: dprNow }); } catch (e) {}
          post("bowl", { event: "dpr", msg: String(window.devicePixelRatio) + " real=" + realDpr() + (PIXEL ? " pixel" : "") });
          const setRenderScale = (v) => {
            const n = Number(v); const next = Number.isFinite(n) && n >= 0.5 && n < realDpr() - 0.001 ? n : null;
            if (next === RENDER_SCALE) return;
            RENDER_SCALE = next;
            post("bowl", { event: "dpr", msg: "set " + window.devicePixelRatio + (PIXEL ? " pixel" : "") });
            // devicePixelRatio 를 resize 때 다시 읽는 게임만 따라온다 (처음에만 읽는 게임은 다음 실행부터)
            try { window.dispatchEvent(new Event("resize")); } catch (e) {}
          };
          // 캔버스 살피기: 도트 게임이면 정수 배율로, 게임이 정한 해상도가 화면보다 훨씬 작은 캔버스는 기록만 (배율을 읽지 않으니 효과 없음)
          const scanCanvas = (why) => {
            try {
              const out = []; let main = null, area = 0;
              for (const c of Array.from(document.getElementsByTagName("canvas")).slice(0, 4)) {
                if (!c.clientWidth || !c.width) continue;
                const r = getComputedStyle(c).imageRendering || "";
                const px = /pixelated|crisp-edges|optimize-contrast|optimizespeed/i.test(r);
                const fixed = c.width * 1.5 <= c.clientWidth * realDpr();
                out.push(c.width + "x" + c.height + "/css " + c.clientWidth + "x" + c.clientHeight + (px ? " pixelated" : "") + (fixed ? " fixed" : ""));
                if (c.clientWidth * c.clientHeight > area) { area = c.clientWidth * c.clientHeight; main = px; }
              }
              // 가장 큰 캔버스(게임 화면)가 도트면 도트 게임
              if (main && !PIXEL) {
                PIXEL = true;
                if (RENDER_SCALE && Math.floor(RENDER_SCALE) !== RENDER_SCALE) { try { window.dispatchEvent(new Event("resize")); } catch (e) {} }
              }
              if (out.length) post("bowl", { event: "dpr", msg: why + " dpr=" + window.devicePixelRatio + " canvas " + out.join(", ") });
            } catch (e) {}
          };
          window.addEventListener("load", () => { setTimeout(() => scanCanvas("load"), 1500); setTimeout(() => scanCanvas("later"), 8000); });

          // 일시정지: rAF 콜백을 묶어 두고, 오디오 컨텍스트를 suspend 한다 (홈으로 나갔을 때)
          let PAUSED = false, resumedGap = false; const pendingRAF = []; const contexts = new Set();
          // 게임별 소리 크기: 컨텍스트마다 destination 앞에 GainNode 를 하나 끼우고 게임에는 그것을 destination 으로 보여 준다
          let VOLUME = \(min(1, max(0, volume))); const masters = new WeakMap();
          // **재우는 것만으로는 소리가 안 꺼진다.** 웹 게임은 자동재생 정책 때문에 멈춘 컨텍스트를
          // 계속 `resume()` 으로 되살린다 — 기기 로그에서 `suspended` 바로 뒤에 `running` 이 같은
          // 밀리초에 찍혔다(2026-12-02 레조넌스). 그래서 일시정지에도 게임 종료에도 브금이 남았다.
          //
          // 게임과 싸우지 않고 **우리 볼륨 노드를 0 으로 내린다.** 게임은 이 노드를 모르므로 되살릴 수 없다
          // fade: 멈춤 · 재개는 30ms 에 걸쳐 줄이고 키운다 — 한 번에 0 으로 떨어뜨리면 "틱" 깨진다 (2026-12-07 실기기)
          const FADE = 0.03;
          // 소리만 끔(이어폰이 빠졌을 때, 네이티브가 setMuted 를 부름): 게임과 소리는 계속 돌고 음량만 0
          let MUTED = false;
          const applyGain = (fade) => {
            const v = PAUSED || MUTED ? 0 : VOLUME;
            for (const c of contexts) {
              const g = masters.get(c); if (!g) continue;
              try {
                const t = c.currentTime, p = g.gain;
                if (fade) {
                  // 돌고 있으면 지금 값에서, 재워져 있었으면(재개) 0 에서 시작해 키운다 — 시계는 깨어난 뒤에 간다
                  if (c.state === "running") { if (p.cancelAndHoldAtTime) p.cancelAndHoldAtTime(t); else { p.cancelScheduledValues(t); p.setValueAtTime(p.value, t); } }
                  else { p.cancelScheduledValues(t); p.setValueAtTime(0, t); }
                  p.linearRampToValueAtTime(v, t + FADE);
                } else { p.cancelScheduledValues(t); p.setValueAtTime(v, t); }
              } catch (e) { g.gain.value = v; }
            }
          };
          let suspendTimer = 0;
          const setVolume = (v) => {
            const n = Number(v); VOLUME = Number.isFinite(n) ? Math.min(1, Math.max(0, n)) : 1;
            applyGain();
          };
          const rafOrig = window.requestAnimationFrame.bind(window);
          const cafOrig = window.cancelAnimationFrame.bind(window);
          // 프레임 제한: 콜백을 모아 두고 화면 갱신 몇 번에 한 번만 넘긴다 (60Hz 에서 30 이면 한 번 건너뜀).
          // 게임은 넘겨받은 시각 차이로 움직이므로 애니메이션 속도는 그대로다. id 는 진짜 rAF id 와 겹치지 않게 큰 수부터
          let CAP = \(fpsCap.map { String(max(0, min(120, $0))) } ?? "0");
          const capQueue = new Map(); let capNextId = 1e9, capPending = false, capLast = 0;
          const capTick = (t) => {
            capPending = false;
            if (CAP && t - capLast < 1000 / CAP - 4) { capPending = true; rafOrig(capTick); return; }
            capLast = t;
            const due = Array.from(capQueue.values()); capQueue.clear();
            for (const cb of due) { try { cb(t); } catch (e) { setTimeout(() => { throw e; }); } }
          };
          window.requestAnimationFrame = (cb) => {
            if (PAUSED) { pendingRAF.push(cb); return 0; }
            if (!CAP && !capQueue.size) return rafOrig(cb);
            const id = capNextId++; capQueue.set(id, cb);
            if (!capPending) { capPending = true; rafOrig(capTick); }
            return id;
          };
          window.cancelAnimationFrame = (id) => { if (!capQueue.delete(id)) cafOrig(id); };
          const setFpsCap = (n) => {
            const v = Number(n); CAP = Number.isFinite(v) && v >= 10 && v <= 120 ? Math.round(v) : 0;
            post("bowl", { event: "fps", msg: "cap " + (CAP || "none") });
          };
          if (CAP) post("bowl", { event: "fps", msg: "cap " + CAP });
          for (const name of ["AudioContext", "webkitAudioContext"]) {
            const C = window[name]; if (!C) continue;
            const Wrapped = new Proxy(C, { construct(t, args) {
              // (latencyHint "playback" 을 넣어 봤지만 iOS WebKit 은 무시: baseLatency 2.7ms 그대로, 2026-10-30 iPhone 16)
              const c = Reflect.construct(t, args); contexts.add(c);
              try {
                const real = c.destination, g = c.createGain();
                g.gain.value = PAUSED || MUTED ? 0 : VOLUME; g.connect(real); masters.set(c, g);
                // 채널 수 등 destination 고유 값을 읽는 게임을 위해 진짜 것을 비춰 준다
                for (const k of ["maxChannelCount"]) { try { Object.defineProperty(g, k, { get: () => real[k] }); } catch (e) {} }
                Object.defineProperty(c, "destination", { configurable: true, get: () => g });
              } catch (e) { post("bowl", { event: "audio", msg: "volume node failed " + e }); }
              post("bowl", { event: "audio", msg: "context sr=" + c.sampleRate + " base=" + (Number(c.baseLatency) * 1000).toFixed(1) + "ms" });
              // iOS 가 오디오를 끊으면(블루투스 경로 변경 등) 컨텍스트가 interrupted/suspended 로 바뀐다.
              // 게임은 화면 터치 때만 다시 켜므로 컨트롤러만 쓰면 소리가 영영 멈춘다 → 우리가 멈춘 게 아니면 다시 켠다
              try { c.addEventListener("statechange", () => { post("bowl", { event: "audio", msg: String(c.state) }); kickSoon(); }); } catch (e) {}
              return c;
            } });
            window[name] = Wrapped;
          }
          // 소리 진단: 마지막 decodeAudioData 에 걸린 시간 (Ogg 폴리필보다 바깥에서 재므로 그것도 포함)
          let lastDecodeMs = -1, lastDecodeAt = 0;
          for (const name of ["AudioContext", "webkitAudioContext"]) {
            const C = window[name]; if (!C || !C.prototype || !C.prototype.decodeAudioData) continue;
            const orig = C.prototype.decodeAudioData;
            C.prototype.decodeAudioData = function (buf, ok, err) {
              const t0 = performance.now();
              const done = () => { lastDecodeMs = performance.now() - t0; lastDecodeAt = performance.now(); };
              const r = orig.call(this, buf, ok ? (ab) => { done(); ok(ab); } : undefined, err);
              if (r && typeof r.then === "function") r.then(done, () => {});
              return r;
            };
          }
          // 다른 앱 음악이 나오는 동안 게임 배경음만 줄인다(네이티브가 iOS 의 '보조 소리 끄기' 힌트를 보고 setDuck 을 부름).
          // 배경음은 길게 되풀이되는 소리(loop, 8초 이상)로 본다: 그 소리만 작은 음량 노드를 거쳐 게임이 이은 곳에 닿게 한다.
          // <audio> 는 loop 인 것만 muted 로
          let DUCK = false;
          const duckGains = new Set(), playEls = new Set();
          // <audio>·<video> 의 muted 는 게임이 정한 값(__bMuted)을 따로 기억하고, 소리만 끔·배경음 끔을 더해 실제 값을 정한다.
          // 게임에는 자기가 정한 값만 보인다
          const mutedDesc = window.HTMLMediaElement && Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, "muted");
          const applyMuted = (el) => {
            if (!mutedDesc || !mutedDesc.set || el.__bKeep) return;
            if (el.__bMuted === undefined) el.__bMuted = mutedDesc.get.call(el);
            const v = el.__bMuted || MUTED || (DUCK && el.loop);
            if (mutedDesc.get.call(el) !== v) mutedDesc.set.call(el, v);
          };
          const trackEl = (el) => { if (el.__bKeep) return; playEls.add(el); applyMuted(el); };
          if (mutedDesc && mutedDesc.set) try {
            Object.defineProperty(HTMLMediaElement.prototype, "muted", {
              configurable: true, enumerable: mutedDesc.enumerable,
              get() { return this.__bMuted === undefined ? mutedDesc.get.call(this) : this.__bMuted; },
              set(v) { this.__bMuted = !!v; if (this.__bKeep) mutedDesc.set.call(this, !!v); else applyMuted(this); },
            });
            // autoplay 처럼 play() 를 안 거치는 것 (미디어 이벤트는 올라오지 않지만 잡기 단계로는 온다)
            document.addEventListener("play", (e) => { if (e.target instanceof HTMLMediaElement) trackEl(e.target); }, true);
          } catch (e) {}
          try {
            const SP = window.AudioBufferSourceNode && AudioBufferSourceNode.prototype;
            if (SP && SP.connect && SP.start) {
              const oConnect = SP.connect, oDisconnect = SP.disconnect, oStart = SP.start;
              SP.connect = function (dest, ...rest) {
                (this.__bTargets || (this.__bTargets = [])).push([dest, rest]);
                if (this.__bDuck) { this.__bDuck.connect(dest, ...rest); return dest; }
                return oConnect.call(this, dest, ...rest);
              };
              SP.disconnect = function (...args) {
                if (this.__bDuck && args.length) { try { return this.__bDuck.disconnect(...args); } catch (e) { return; } }
                return oDisconnect.apply(this, args);
              };
              SP.start = function (...args) {
                try {
                  if (!this.__bDuck && this.loop && this.buffer && this.buffer.duration >= 8 && this.__bTargets && this.__bTargets.length) {
                    const g = this.context.createGain();
                    g.gain.value = DUCK ? 0 : 1;
                    oDisconnect.call(this);
                    oConnect.call(this, g);
                    for (const [d, r] of this.__bTargets) g.connect(d, ...r);
                    this.__bDuck = g; duckGains.add(g);
                    this.addEventListener("ended", () => duckGains.delete(g));
                  }
                } catch (e) { post("bowl", { event: "audio", msg: "duck route failed " + e }); }
                return oStart.apply(this, args);
              };
            }
            const MP = window.HTMLMediaElement && HTMLMediaElement.prototype;
            if (MP && MP.play) {
              const oPlay = MP.play;
              MP.play = function (...args) {
                if (!this.__bTracked) {
                  this.__bTracked = true;
                  for (const n of ["pause", "ended", "error"]) this.addEventListener(n, () => playEls.delete(this));
                }
                trackEl(this);
                return oPlay.apply(this, args);
              };
            }
          } catch (e) {}
          const setDuck = (on) => {
            const v = !!on; if (v === DUCK) return; DUCK = v;
            for (const g of duckGains) {
              try { const t = g.context.currentTime; g.gain.cancelScheduledValues(t); g.gain.setValueAtTime(g.gain.value, t); g.gain.linearRampToValueAtTime(v ? 0 : 1, t + 0.4); }
              catch (e) { g.gain.value = v ? 0 : 1; }
            }
            for (const el of playEls) { try { applyMuted(el); } catch (e) {} }
            post("bowl", { event: "audio", msg: "duck " + (v ? "on" : "off") + " music=" + duckGains.size + "+" + playEls.size });
          };
          const setMuted = (on) => {
            const v = !!on; if (v === MUTED) return; MUTED = v;
            applyGain(true);
            for (const el of document.querySelectorAll("audio,video")) if (!el.paused) trackEl(el);
            for (const el of playEls) { try { applyMuted(el); } catch (e) {} }
            post("bowl", { event: "audio", msg: "sound " + (v ? "off" : "on") + " contexts=" + contexts.size + " media=" + playEls.size });
          };
          const audioStat = () => {
            for (const c of contexts) {
              return { sr: c.sampleRate, state: String(c.state), lat: Number(c.baseLatency) || 0, t: c.currentTime,
                       decMs: lastDecodeMs, decAgo: lastDecodeAt ? performance.now() - lastDecodeAt : -1 };
            }
            return null;
          };
          // 일시정지 중이 아니고 화면이 보이면, 멈춘 컨텍스트를 다시 켠다 (네이티브가 오디오 끊김이 끝났을 때도 부름)
          let kickTimer = 0;
          const kickAudio = () => {
            if (PAUSED || document.hidden) return;
            post("bowl", { event: "audio", msg: "kick (hidden=" + document.hidden + ")" });
            for (const c of contexts) {
              if (c.state === "interrupted" || c.state === "suspended") {
                try { c.resume().then(() => post("bowl", { event: "audio", msg: "resumed " + c.state }), (e) => post("bowl", { event: "audio", msg: "resume failed " + e })); } catch (e) {}
              }
            }
          };
          const kickSoon = () => { clearTimeout(kickTimer); kickTimer = setTimeout(kickAudio, 300); };
          // 소리 시계 감시: "running" 인데 currentTime 이 2초째 그대로면 WebKit 출력이 멈춘 것 → 껐다 켠다
          // (2026-10-30 iPhone 16 포켓로그: 상태는 running 인데 이어폰·스피커 모두 무음)
          const clockSeen = new WeakMap();
          const restartAudio = (why) => {
            for (const c of contexts) {
              if (c.state === "closed") continue;
              post("bowl", { event: "audio", msg: "restart (" + why + ") t=" + c.currentTime.toFixed(2) });
              try { c.suspend().then(() => c.resume()).catch(() => {}); } catch (e) {}
            }
          };
          let clockTicks = 0;
          setInterval(() => {
            clockTicks++;
            for (const c of contexts) {
              const t = c.currentTime, prev = clockSeen.get(c);
              if (window.__bingsuKeyDebug && clockTicks % 10 === 0) post("bowl", { event: "audio", msg: "clock " + c.state + " t=" + t.toFixed(2) });
              if (c.state !== "running" || PAUSED || document.hidden) { clockSeen.set(c, { t, n: 0 }); continue; }
              const n = prev && prev.t === t ? prev.n + 1 : 0;
              clockSeen.set(c, { t, n });
              if (n === 2) restartAudio("clock stuck");
            }
          }, 1000);
          document.addEventListener("visibilitychange", kickSoon);
          const pause = () => {
            if (PAUSED) return; PAUSED = true;
            post("bowl", { event: "audio", msg: "pause " + contexts.size + "개" });
            applyGain(true);   // 이것이 실제로 소리를 끈다 (30ms 에 걸쳐)
            // 다 줄어든 다음에 재운다
            clearTimeout(suspendTimer);
            suspendTimer = setTimeout(() => { if (!PAUSED) return; for (const c of contexts) { try { if (c.state === "running") c.suspend(); } catch (e) {} } }, FADE * 1000 + 20);
          };
          const resume = () => {
            if (!PAUSED) return; PAUSED = false; resumedGap = true;
            post("bowl", { event: "audio", msg: "resume " + contexts.size + "개" });
            clearTimeout(suspendTimer);
            applyGain(true);
            // 게임별 재개 처리 (MV·MZ: 멈춘 시간 따라잡기 막기, BowlScripts.nwShim)
            try { if (window.__bingsuResumeHook) window.__bingsuResumeHook(); } catch (e) {}
            for (const c of contexts) { try { if (c.state === "suspended") c.resume(); } catch (e) {} }
            const cbs = pendingRAF.splice(0); for (const cb of cbs) window.requestAnimationFrame(cb);
          };
          // 콘솔 에러 → 네이티브 로그 (디버깅용)
          window.addEventListener("error", (e) => post("bowl", { event: "error", msg: String(e.message), src: String(e.filename) + ":" + e.lineno }));
          window.addEventListener("unhandledrejection", (e) => post("bowl", { event: "error", msg: "unhandledrejection: " + String(e.reason && (e.reason.stack || e.reason)) }));
          // 객체는 이름만 적는다: 게임이 큰 객체(포켓몬 데이터 등)를 경고로 찍을 때 JSON.stringify 하면 그동안 화면이 굳는다
          const brief = (x) => {
            if (typeof x === "string") return x;
            if (x instanceof Error) return String(x.stack || x);
            if (x === null || typeof x !== "object") return String(x);
            return "[" + ((x.constructor && x.constructor.name) || "Object") + "]";
          };
          for (const level of ["error", "warn"]) { const orig = console[level].bind(console); console[level] = (...a) => { post("bowl", { event: level, msg: a.map(brief).join(" ").slice(0, 2000) }); orig(...a); }; }
          const snapshot = () => {
            const out = {};
            if (!FREEZER) return out;
            try { for (const k of Object.keys(localStorage)) if (k.startsWith(PREFIX)) out[k] = rawGet.call(localStorage, k); } catch (e) {}
            return out;
          };
          let lastJSON = "";
          const flush = () => {
            const s = snapshot(); const j = JSON.stringify(s);
            if (j !== lastJSON && Object.keys(s).length) { lastJSON = j; post("freezer", { at: Date.now(), data: s }); }
          };
          setInterval(flush, 5000);
          document.addEventListener("visibilitychange", () => { if (document.hidden) flush(); });
          window.addEventListener("pagehide", flush);

          // 온도계: 프레임 간격 측정
          const frames = []; let last = performance.now(); let stutters = 0;
          // 0.25초 넘게 멈춘 프레임은 로그로 남긴다 (멈춤 원인 찾기용). 일시정지에서 막 돌아온 첫 프레임은 뺀다
          const tick = (t) => {
            const d = t - last; last = t; frames.push(d); if (d > 33.4 * 2) stutters++;
            if (d > 250 && !document.hidden && !resumedGap) post("bowl", { event: "stall", msg: d.toFixed(0) + "ms" });
            resumedGap = false;
            requestAnimationFrame(tick);
          };
          requestAnimationFrame(tick);
          setInterval(() => {
            if (!frames.length) return;
            const sorted = frames.slice().sort((a, b) => a - b);
            const sum = frames.reduce((a, b) => a + b, 0);
            const p95 = sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95))];
            post("thermometer", { fps: frames.length * 1000 / sum, p95: p95, stutters: stutters, audio: audioStat() });
            frames.length = 0; stutters = 0;
          }, 1000);

          // 숟가락: 네이티브 버튼 → KeyboardEvent (게임은 e.code 를 본다)
          const KEYS = { ArrowUp: ["ArrowUp", 38], ArrowDown: ["ArrowDown", 40], ArrowLeft: ["ArrowLeft", 37], ArrowRight: ["ArrowRight", 39],
                         KeyZ: ["z", 90], KeyX: ["x", 88], KeyM: ["m", 77], KeyB: ["b", 66], KeyR: ["r", 82], KeyF: ["f", 70], KeyV: ["v", 86],
                         KeyQ: ["q", 81], KeyW: ["w", 87], KeyE: ["e", 69], Space: [" ", 32], Enter: ["Enter", 13], Escape: ["Escape", 27],
                         ShiftLeft: ["Shift", 16], Digit1: ["1", 49], Digit2: ["2", 50], Digit3: ["3", 51], Digit4: ["4", 52], Digit5: ["5", 53], Digit6: ["6", 54] };
          const MORE_KEYS = { Tab: ["Tab", 9], Backspace: ["Backspace", 8], Delete: ["Delete", 46], Home: ["Home", 36], End: ["End", 35],
                              PageUp: ["PageUp", 33], PageDown: ["PageDown", 34], ShiftRight: ["Shift", 16], ControlLeft: ["Control", 17], ControlRight: ["Control", 17],
                              // 키 설정(KeyCatalog)에서 고를 수 있는 나머지 키
                              AltLeft: ["Alt", 18], Insert: ["Insert", 45], Minus: ["-", 189], Equal: ["=", 187], BracketLeft: ["[", 219], BracketRight: ["]", 221],
                              Backslash: ["\\\\", 220], Semicolon: [";", 186], Quote: ["'", 222], Backquote: ["`", 192], Comma: [",", 188], Period: [".", 190], Slash: ["/", 191],
                              Digit7: ["7", 55], Digit8: ["8", 56], Digit9: ["9", 57], Digit0: ["0", 48],
                              Numpad0: ["0", 96], Numpad1: ["1", 97], Numpad2: ["2", 98], Numpad3: ["3", 99], Numpad4: ["4", 100],
                              Numpad5: ["5", 101], Numpad6: ["6", 102], Numpad7: ["7", 103], Numpad8: ["8", 104], Numpad9: ["9", 105] };
          // WKWebView 는 웹뷰가 직접 터치를 받기 전까지 document.hasFocus() 가 false 다.
          // 가상 패드가 터치를 가로채면 영원히 false 가 되어 게임의 패드 폴링이 멈추므로 항상 true 로 둔다.
          try { Object.defineProperty(Document.prototype, "hasFocus", { configurable: true, writable: true, value: function () { return true; } }); } catch (e) {}
          // 게임이 "터치 기기"로 판단하면 자체 터치 UI 를 켜고 패드 입력을 가로채므로, 데스크톱+게임패드처럼 보이게 한다 (7.4).
          // 자체 터치 UI 가 잘 된 웹 게임(포켓로그 등)은 반대로 터치 기기 그대로 둔다 (DESKTOP=false).
          if (DESKTOP) try { Object.defineProperty(navigator, "maxTouchPoints", { configurable: true, get: () => 0 }); } catch (e) {}
          if (DESKTOP) try {
            const origMM = window.matchMedia.bind(window);
            window.matchMedia = function (q) {
              const r = origMM(q);
              const s = String(q).split(" ").join("");
              if (/pointer:coarse|hover:none|any-pointer:coarse|any-hover:none/.test(s)) {
                return { media: r.media, matches: false, onchange: null, addListener() {}, removeListener() {}, addEventListener() {}, removeEventListener() {}, dispatchEvent() { return false; } };
              }
              if (/pointer:fine|hover:hover/.test(s)) {
                return { media: r.media, matches: true, onchange: null, addListener() {}, removeListener() {}, addEventListener() {}, removeEventListener() {}, dispatchEvent() { return false; } };
              }
              return r;
            };
          } catch (e) {}
          // 탭이 합성 마우스 이벤트가 되어 게임 조작으로 들어가는 것을 막는다 (7.4).
          // iOS 는 단순 탭에 mousedown·mouseup·click 을 함께 내보내고, 마우스를 조작에 매어 둔 게임은
          // 그것을 입력으로 읽는다 — 레조넌스는 왼클릭이 기술1 이라 전투 중 빈 곳을 탭하면 기술이 나갔다.
          // 가상 패드가 보이는 동안, 게임 화면 위에서 난 것만 삼킨다. click 과 입력 칸·버튼은 그대로 둬
          // 게임의 메뉴·가방 탭과 로그인은 계속 되고, 패드를 숨기면 다 통과시켜 터치로도 놀 수 있다.
          let padOn = true, touchAt = -1e9;
          window.__bingsuPadTouch = (on) => { padOn = !!on; };
          if (DESKTOP) {
            const TAP_UI = "button, a, input, select, textarea, label, summary, [data-input-ui], [contenteditable]";
            window.addEventListener("pointerdown", (e) => {
              if (e.pointerType === "touch" || e.pointerType === "pen") touchAt = e.timeStamp;
            }, true);
            const swallowMouse = (e) => {
              // 진짜 마우스·트랙패드(pointerType 이 mouse)와 패드를 숨긴 상태는 그대로 통과
              if (!padOn || e.timeStamp - touchAt > 800) return;
              try { if (e.target && e.target.closest && e.target.closest(TAP_UI)) return; } catch (err) {}
              e.stopImmediatePropagation();
            };
            for (const n of ["mousedown", "mouseup", "mousemove", "dblclick", "contextmenu"]) {
              window.addEventListener(n, swallowMouse, true);
            }
          }
          // 가상 게임패드: navigator.getGamepads() 에 표준 배치 패드 하나를 끼워 넣는다.
          // 게임은 실제 Xbox 패드가 꽂힌 것처럼 읽고, 필드/배틀 매핑도 게임이 스스로 한다.
          // id 는 Chrome 이 Xbox 360 패드에 붙이는 문자열 그대로: 게임들이 이 문자열로 Xbox 배치·아이콘을 고른다
          const PAD = { id: "Xbox 360 Controller (XInput STANDARD GAMEPAD Vendor: 045e Product: 028e)", index: 0, connected: false, mapping: "standard",
                        timestamp: performance.now(), axes: [0, 0, 0, 0],
                        buttons: Array.from({ length: 17 }, () => ({ pressed: false, touched: false, value: 0 })),
                        vibrationActuator: null, hapticActuators: [] };
          // 게임이 요청한 진동 → 실제 컨트롤러로 (Chrome 의 dual-rumble 형식). 값은 네이티브 쪽에서 다시 검증한다
          PAD.vibrationActuator = {
            type: "dual-rumble",
            playEffect(type, p) {
              const o = p || {};
              post("rumble", { duration: Number(o.duration) || 0, strong: Number(o.strongMagnitude) || 0, weak: Number(o.weakMagnitude) || 0 });
              return Promise.resolve("complete");
            },
            reset() { post("rumble", { duration: 0, strong: 0, weak: 0 }); return Promise.resolve("complete"); },
          };
          // 웹 표준 폰 진동(navigator.vibrate): iOS WebKit 에는 없어 조용히 무시되던 것을 같은 진동 길로 잇는다.
          // 숫자 하나는 그 길이만큼, 배열은 [울림, 쉼, 울림, …]. 0·빈 배열은 멈춤. 한 번에 10초까지만
          try {
            let vibTimers = [];
            const vibrate = (p) => {
              vibTimers.forEach(clearTimeout); vibTimers = [];
              const a = Array.isArray(p) ? p : [p];
              let t = 0, any = false;
              for (let i = 0; i < a.length && t < 10000; i++) {
                const ms = Math.max(0, Math.min(5000, Number(a[i]) || 0));
                if (i % 2 === 0 && ms > 0) { any = true; const at = t; vibTimers.push(setTimeout(() => post("rumble", { duration: ms, strong: 0.6, weak: 0.6, src: "vibrate" }), at)); }
                t += ms;
              }
              if (!any) post("rumble", { duration: 0, strong: 0, weak: 0, src: "vibrate" });
              return true;
            };
            Object.defineProperty(navigator, "vibrate", { configurable: true, writable: true, value: vibrate });
          } catch (e) {}
          const origGet = typeof navigator.getGamepads === "function" ? navigator.getGamepads.bind(navigator) : () => [];
          Object.defineProperty(navigator, "getGamepads", { configurable: true, writable: true, value: function () {
            let list = [];
            try { const r = origGet(); if (r) for (let i = 0; i < r.length; i++) list.push(r[i] ?? null); } catch (e) {}
            // 가상 패드가 켜지면(가상 패드·실제 컨트롤러 모두 이 객체로 들어온다) 실제 패드는 숨겨 중복을 막는다
            if (PAD.connected) { PAD.index = 0; return [PAD]; }
            return list;
          } });
          const padEvent = (type) => {
            let ev; try { ev = new GamepadEvent(type, { gamepad: PAD }); } catch (e) { ev = new Event(type); try { Object.defineProperty(ev, "gamepad", { value: PAD }); } catch (_) {} }
            window.dispatchEvent(ev);
          };
          const setPad = (mask, lx, ly, rx, ry, lt, rt) => {
            if (!PAD.connected) { PAD.connected = true; padEvent("gamepadconnected"); post("bowl", { event: "pad", msg: "virtual gamepad connected" }); }
            for (let i = 0; i < 17; i++) { const on = (mask >>> i & 1) === 1; const b = PAD.buttons[i]; b.pressed = on; b.touched = on; b.value = on ? 1 : 0; }
            PAD.buttons[6].value = lt; PAD.buttons[7].value = rt;
            PAD.axes[0] = lx; PAD.axes[1] = ly; PAD.axes[2] = rx; PAD.axes[3] = ry;
            PAD.timestamp = performance.now();
          };

          window.__bingsu = {
            pad: setPad,
            padDisconnect() { if (PAD.connected) { PAD.connected = false; padEvent("gamepaddisconnected"); } },
            key(code, down, repeat) {
              // 표에 없는 글자/숫자 키는 코드에서 만든다 (KeyC → "c", 67 / Digit7 → "7", 55). Phaser 등은 keyCode 를 본다.
              // F1~F12·Tab·Backspace 등은 터치 조작의 키 줄이 쓴다 (repeat: 누르고 있을 때 되풀이하는 keydown)
              const [key, keyCode] = KEYS[code] || MORE_KEYS[code] || (/^Key[A-Z]$/.test(code) ? [code[3].toLowerCase(), code.charCodeAt(3)]
                                     : /^Digit[0-9]$/.test(code) ? [code[5], code.charCodeAt(5)]
                                     : /^F([1-9]|1[0-2])$/.test(code) ? [code, 111 + Number(code.slice(1))] : [code, 0]);
              const ev = new KeyboardEvent(down ? "keydown" : "keyup", { code, key, keyCode, which: keyCode, repeat: !!(down && repeat), bubbles: true, cancelable: true });
              // keyCode/which 는 생성자 옵션으로는 안 박히는 브라우저가 있어 직접 덮어쓴다 (Phaser 는 keyCode 를 본다)
              try { Object.defineProperty(ev, "keyCode", { get: () => keyCode }); Object.defineProperty(ev, "which", { get: () => keyCode }); } catch (e) {}
              const target = document.activeElement && document.activeElement !== document.body ? document.activeElement : (KEYS_TO_DOCUMENT ? document : window);
              target.dispatchEvent(ev);
              if (down && window.__bingsuKeyDebug) post("bowl", { event: "key", msg: code + " keyCode=" + ev.keyCode + " prevented=" + ev.defaultPrevented + " target=" + (target === window ? "window" : target === document ? "document" : target.tagName) });
            },
            flush, pause, resume, kickAudio, restartAudio, setFpsCap, setVolume, setRenderScale, setDuck, setMuted,
          };
          post("bowl", { event: "ready", msg: "restore=" + restored });
        })();
        """
    }

    /// 하드웨어 키보드 키 설정 (Spoon/HardKeys.swift): 바뀐 키(`codes`)의 진짜 키 입력만 게임보다 먼저 막고 `hardkey` 메시지로 넘긴다.
    /// 빙수가 만든 키(`__bingsu.key`, isTrusted 가 false)는 건드리지 않는다. 글자 칸(input·textarea·contenteditable)에
    /// 커서가 있으면 막지 않아 글자 입력을 방해하지 않는다. 목록은 `__bingsuHardKeys.set([...])` 로 바꾼다.
    static func hardKeyGuard(codes: [String]) -> String {
        let list = (try? JSONSerialization.data(withJSONObject: codes)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return """
        (() => {
          if (window.__bingsuHardKeys) return;
          let MAP = new Set(\(list));
          const held = new Set();
          const post = (b) => { try { window.webkit.messageHandlers.hardkey.postMessage(b); } catch (e) {} };
          const NOT_TEXT = ["button", "checkbox", "radio", "range", "submit", "reset", "image", "file", "color"];
          const typing = () => {
            const a = document.activeElement;
            if (!a || a === document.body) return false;
            if (a.isContentEditable || a.tagName === "TEXTAREA" || a.tagName === "SELECT") return true;
            return a.tagName === "INPUT" && !NOT_TEXT.includes(String(a.type || "text").toLowerCase());
          };
          const on = (e) => {
            if (!e.isTrusted || !e.code) return;
            const down = e.type === "keydown";
            if (window.__bingsuKeyDebug) { try { window.webkit.messageHandlers.bowl.postMessage({ event: "key", msg: "hw " + e.type + " " + e.code + " mapped=" + MAP.has(e.code) + " typing=" + typing() }); } catch (_) {} }
            if (down) {
              if (!held.has(e.code) && (!MAP.has(e.code) || typing())) return;
            } else if (!held.has(e.code)) return;
            e.preventDefault(); e.stopImmediatePropagation();
            if (down) { if (held.has(e.code)) return; held.add(e.code); } else held.delete(e.code);
            post({ code: e.code, down });
          };
          window.addEventListener("keydown", on, true);
          window.addEventListener("keyup", on, true);
          // 앱을 떠나거나 초점을 잃으면 눌린 채로 남지 않게
          window.addEventListener("blur", () => { for (const c of held) post({ code: c, down: false }); held.clear(); });
          Object.defineProperty(window, "__bingsuHardKeys", { value: Object.freeze({ set(l) { MAP = new Set(Array.isArray(l) ? l.slice(0, 200) : []); } }) });
        })();
        """
    }

    /// Ogg Vorbis 폴리필: iOS WebKit 은 decodeAudioData 로 .ogg 를 못 풀기 때문에
    /// "OggS" 매직이면 WASM 디코더(@wasm-audio-decoders/ogg-vorbis, MIT)로 대신 푼다.
    /// 순서: WebKit 기본 디코딩(되면 그대로) → 워커에서 WASM → 메인 스레드에서 WASM.
    /// BGM 한 곡을 메인 스레드에서 풀면 그동안 rAF 가 멈춰 게임이 굳는다(타이틀·진화·바이옴 전환).
    /// 라이브러리의 WebWorker 판은 Ogg 파싱을 메인에 남기므로, 라이브러리 전체를 우리 워커에 넣는다.
    static func oggVorbisPolyfill(lib: String) -> String {
        """
        (() => {
          const lib = globalThis["ogg-vorbis-decoder"];
          if (!lib || !lib.OggVorbisDecoder) { return; }
          const post = (body) => { try { window.webkit.messageHandlers.bowl.postMessage(body); } catch (e) {} };
          const isOgg = (buf) => { const u = new Uint8Array(buf, 0, 4); return u[0] === 0x4f && u[1] === 0x67 && u[2] === 0x67 && u[3] === 0x53; };

          // 워커: 디코더 하나를 두고 요청을 차례로 푼다. 결과 채널은 복사해 transfer 로 돌려준다
          const WORKER_SRC = \(jsString(lib)) + `;
          (() => {
            const lib = self["ogg-vorbis-decoder"];
            let dec = null, chain = Promise.resolve();
            self.onmessage = ({ data: { id, bytes } }) => {
              chain = chain.then(async () => {
                try {
                  if (!dec) dec = new lib.OggVorbisDecoder();
                  await dec.ready;
                  const { channelData, samplesDecoded, sampleRate } = await dec.decodeFile(new Uint8Array(bytes));
                  const ch = channelData.map((c) => c.slice());
                  self.postMessage({ id, ch, samplesDecoded, sampleRate }, ch.map((c) => c.buffer));
                } catch (e) {
                  try { if (dec) dec.free(); } catch (_) {}
                  dec = null;
                  self.postMessage({ id, error: String((e && e.message) || e) });
                }
              });
            };
          })();`;
          let worker = null, workerBroken = false, nextId = 0;
          const waiting = new Map();
          const getWorker = () => {
            if (worker || workerBroken) return worker;
            try {
              worker = new Worker(URL.createObjectURL(new Blob([WORKER_SRC], { type: "text/javascript" })));
              worker.onmessage = ({ data }) => { const w = waiting.get(data.id); if (w) { waiting.delete(data.id); w(data); } };
              worker.onerror = (e) => {
                workerBroken = true; worker = null;
                for (const w of waiting.values()) w({ error: "worker error" });
                waiting.clear();
                post({ event: "ogg", msg: "worker failed: " + ((e && e.message) || "?") });
              };
            } catch (e) {
              workerBroken = true; worker = null;
              post({ event: "ogg", msg: "worker unavailable: " + ((e && e.message) || e) });
            }
            return worker;
          };
          const decodeInWorker = (bytes) => new Promise((resolve, reject) => {
            const w = getWorker();
            if (!w) return reject(new Error("no worker"));
            const id = nextId++;
            waiting.set(id, (d) => d.error ? reject(new Error(d.error)) : resolve(d));
            w.postMessage({ id, bytes: bytes.buffer }, [bytes.buffer]);
          });

          // 메인 스레드 (워커를 못 쓸 때만)
          let queue = Promise.resolve();
          const decodeOnMain = (bytes) => {
            const job = queue.then(async () => {
              const dec = new lib.OggVorbisDecoder();
              try {
                await dec.ready;
                const { channelData, samplesDecoded, sampleRate } = await dec.decodeFile(bytes);
                return { ch: channelData, samplesDecoded, sampleRate };
              } finally { try { dec.free(); } catch (e) {} }
            });
            queue = job.catch(() => {});
            return job;
          };

          // 기본 디코딩이 Ogg 를 푸는지: null 모름 · true 됨 · false 안 됨 (한 번 실패하면 다시 묻지 않는다)
          let native = null;
          const decodeOgg = async (ctx, orig, buf) => {
            const copy = buf.slice(0);   // 기본 디코딩이 buf 를 분리(detach)하므로 미리 복사
            if (native !== false) {
              try { const ab = await orig.call(ctx, buf); native = true; return ab; }
              catch (e) { if (native === null) { native = false; post({ event: "ogg", msg: "native decode unsupported" }); } }
            }
            const t0 = performance.now();
            let r, via = "worker";
            try { r = await decodeInWorker(new Uint8Array(copy.slice(0))); }
            catch (e) { via = "main"; r = await decodeOnMain(new Uint8Array(copy)); }
            if (!r.samplesDecoded) throw new Error("no samples");
            const ab = ctx.createBuffer(r.ch.length, r.samplesDecoded, r.sampleRate);
            r.ch.forEach((c, i) => ab.copyToChannel(c, i));
            post({ event: "ogg", msg: `decoded ${r.samplesDecoded} samples @${r.sampleRate} in ${(performance.now() - t0).toFixed(0)}ms (${via})` });
            return ab;
          };
          for (const C of [globalThis.AudioContext, globalThis.webkitAudioContext, globalThis.OfflineAudioContext]) {
            if (!C || !C.prototype || !C.prototype.decodeAudioData) continue;
            const orig = C.prototype.decodeAudioData;
            C.prototype.decodeAudioData = function (buf, ok, err) {
              if (!(buf instanceof ArrayBuffer) || buf.byteLength < 4 || !isOgg(buf)) return orig.call(this, buf, ok, err);
              const p = decodeOgg(this, orig, buf);
              if (ok || err) p.then(ok || (() => {}), err || (() => {}));
              return p;
            };
          }
        })();
        """
    }

    /// 포켓로그 음악 메모리 줄이기 (빌드 23). 큰 소리 파일(배경음악)만 24kHz 로 풀어 메모리를 절반 아래로 줄인다.
    /// 2026-11-01 아이패드 측정: 다 들은 배경음악이 메모리에서 거의 안 풀려 곡마다 40~80MB 씩 쌓였다(약 4시간에 1.25GB).
    /// 효과음은 작아서 그대로 둔다. 풀린 소리는 재생할 때 WebKit 이 기기 표본율로 바꿔 준다.
    /// 같은 곡을 다시 틀면 게임은 파일을 다시 받아 또 푸는데, 예전 것도 메모리에 남아 같은 곡이 여러 벌 쌓였다(2026-11-01 측정:
    /// town·metropolis 각 3벌). 그래서 아직 메모리에 있는 같은 주소의 곡은 새로 풀지 않고 그것을 다시 준다.
    /// AudioBuffer 는 재생 노드 여러 개가 함께 써도 되는 읽기 전용 데이터라 안전하다.
    /// 다른 소리 스크립트보다 먼저 넣어 가장 안쪽에서 돈다(Ogg 폴리필·효과음 이름 붙이기는 이 결과를 받는다)
    static func musicDiet(rate: Int) -> String {
        """
    (() => {
      let RATE = \(rate); const MIN_BYTES = 512 * 1024;
      const OAC = window.OfflineAudioContext || window.webkitOfflineAudioContext;
      if (!OAC || !OAC.prototype.decodeAudioData) return;
      const offDecode = OAC.prototype.decodeAudioData;
      const isWav = (buf) => { const u = new Uint8Array(buf, 0, 4); return u[0] === 0x52 && u[1] === 0x49 && u[2] === 0x46 && u[3] === 0x46; };
      // 받은 파일 → 주소. 게임의 onload(곧바로 디코딩)보다 먼저 돌도록 open 때 readystatechange 에 건다
      const urlOf = new WeakMap(), decoded = new Map();   // 주소 → WeakRef(AudioBuffer)
      const xo = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (m, url) {
        this.__dietUrl = String(url);
        if (!this.__dietRS) { this.__dietRS = true; this.addEventListener("readystatechange", () => {
          try { if (this.readyState === 4 && this.responseType === "arraybuffer" && this.response) urlOf.set(this.response, this.__dietUrl.split("?")[0]); } catch (e) {}
        }); }
        return xo.apply(this, arguments);
      };
      try { const ra = Response.prototype.arrayBuffer; Response.prototype.arrayBuffer = function () { const u = String(this.url).split("?")[0]; return ra.call(this).then((b) => { try { urlOf.set(b, u); } catch (e) {} return b; }); }; } catch (e) {}
      const canReuse = typeof WeakRef === "function";
      let off = null;
      const lowRate = (buf) => new Promise((ok, err) => {
        if (!off) off = new OAC(2, 1, RATE);
        const r = offDecode.call(off, buf, ok, err);
        if (r && typeof r.then === "function") r.then(ok, err);
      });
      for (const name of ["AudioContext", "webkitAudioContext"]) {
        const C = window[name]; if (!C || !C.prototype.decodeAudioData) continue;
        const orig = C.prototype.decodeAudioData;
        C.prototype.decodeAudioData = function (buf, ok, err) {
          if (!(buf instanceof ArrayBuffer)) return orig.call(this, buf, ok, err);
          const url = urlOf.get(buf);
          // 같은 주소를 다시 풀지 않는다 — 크기·형식과 상관없이 적용한다.
          // 레조넌스 실기기 측정(2026-12-01 iPhone 16, 29분): 같은 효과음을 여섯 번까지 다시 풀고
          // 그 사본을 전부 들고 있었다 (Pkmn get.ogg 6개, earthpower.wav 4개).
          // 전투 소리 411개 140MB 의 대부분이 중복이었다. 전에는 아래 512KB 문턱이 재사용까지 같이 건너뛰었다
          const prev = canReuse && url && decoded.get(url) && decoded.get(url).deref();
          if (prev) {
            const hit = Promise.resolve(prev);
            if (ok || err) hit.then(ok || (() => {}), err || (() => {}));
            return hit;
          }
          // 표본율 낮추기는 큰 파일만, 효과음(WAV, "RIFF")은 그대로 둔다 (포켓로그 배경음악은 mp3).
          // 기기 표본율 이하면 낮출 것이 없다
          const diet = buf.byteLength >= MIN_BYTES && !isWav(buf) && this.sampleRate > RATE;
          let p;
          if (diet) {
            const copy = buf.slice(0);   // 낮은 표본율로 못 풀면 원래대로 다시 푼다 (디코딩이 buf 를 분리하므로 미리 복사)
            p = lowRate(buf).catch(() => orig.call(this, copy));
          } else {
            p = orig.call(this, buf);
          }
          if (canReuse && url) p.then((ab) => {
            if (!ab) return;
            decoded.set(url, new WeakRef(ab));
            // 죽은 참조가 무한히 쌓이지 않게 가끔 쓸어 낸다
            if (decoded.size > 600) for (const [k, r] of decoded) if (!r.deref()) decoded.delete(k);
          }, () => {});
          if (ok || err) p.then(ok || (() => {}), err || (() => {}));
          return p;
        };
      }
      // 일시정지 화면에서 음질을 바꾸면: 새로 푸는 곡부터 적용. 예전 표본율로 풀어 둔 곡은 다시 쓰지 않는다
      window.__bingsuMusicRate = (n) => { const v = Number(n); if (v >= 8000 && v <= 96000) { RATE = v; off = null; decoded.clear(); } };
    })();
    """
    }

    /// 포켓로그 게임 파일 저장 (2026-11-01, 11-04 에 wav·png·json 추가). WebKit 은 XHR 로 받은 오디오 형식(audio/mpeg·audio/x-m4a) 응답을
    /// 스트리밍으로 보고 HTTP 캐시에 넣지 않는다. 그래서 들었던 배경음악도 매번 서버에서 다시 받아 로딩이 길어졌다
    /// (iPad 측정: battle_trainer.mp3 2.6MB 에 34초, 캐시에 mp3·m4a 0개, wav 418개). 서버는 10년 캐시를 허락한다.
    /// 같은 출처 /audio/ 아래 mp3·m4a·ogg 를 처음 받을 때 Cache API 에 복사해 두고, 다음부터는 XHR 을 보내지 않고
    /// 저장한 것으로 완료 이벤트를 흉내 낸다. 주소의 ?t= 가 게임 판이라 판이 바뀌면 새로 받고 예전 판은 지운다.
    /// 다른 소리 스크립트(musicDiet·sfxWatch)는 readyState 4 의 readystatechange 에서 응답을 읽으므로 그 순서를 지킨다.
    /// 끄면 저장한 것을 지운다(네이티브도 WKWebsiteDataTypeFetchCache 를 지움). `__bingsuAudioCache(true|false)`
    static func audioCache(on: Bool) -> String {
        """
    (() => {
      let ON = \(on ? "true" : "false");
      const NAME = "bingsu-audio-v1", EXT = /\\.(mp3|m4a|ogg|aac|flac)$/i;
      // 시작할 때마다 다시 받던 작은 파일도 저장한다 (2026-11-04 iPad 측정). 게임 판을 뜻하는 ?t= 가 있는 것만: 없으면 옛 파일을 계속 쓸 수 있다
      const MORE = /\\.(wav|png|json)$/i, DIRS = /^\\/(audio|images|battle-anims)\\//;
      const dbg = (m) => { try { window.webkit.messageHandlers.diag.postMessage("acache " + m); } catch (e) {} };
      if (typeof caches === "undefined" || !window.XMLHttpRequest) { dbg("unavailable"); return; }
      let store = null;
      const open = () => store || (store = caches.open(NAME).catch((e) => { dbg("open failed " + e); store = null; return null; }));
      const audioURL = (m, u) => {
        if (String(m).toUpperCase() !== "GET") return null;
        try {
          const x = new URL(u, location.href);
          if (x.origin !== location.origin) return null;
          if (x.pathname.startsWith("/audio/") && EXT.test(x.pathname)) return x.href;
          return DIRS.test(x.pathname) && MORE.test(x.pathname) && x.searchParams.has("t") ? x.href : null;
        } catch (e) { return null; }
      };
      // 응답 형식별 저장·읽기. 게임은 소리를 arraybuffer, 그림을 blob, JSON 을 text 로 받는다
      const kinds = { arraybuffer: "arrayBuffer", blob: "blob", text: "text", "": "text" };
      const sizeOf = (b) => typeof b === "string" ? b.length : (b.byteLength !== undefined ? b.byteLength : b.size);
      // 파일이 많아 한 줄씩 남기지 않고 2초마다 합계를 남긴다
      const sum = { hit: 0, hitKB: 0, hitMs: 0, hitMax: 0, put: 0, putKB: 0 }; let sumTimer = 0;
      const note = () => {
        if (sumTimer) return;
        sumTimer = setTimeout(() => {
          sumTimer = 0;
          dbg("sum hit=" + sum.hit + " " + (sum.hitKB >> 10) + "KB avg=" + (sum.hit ? (sum.hitMs / sum.hit).toFixed(0) : 0) + "ms max=" + sum.hitMax.toFixed(0) + "ms stored=" + sum.put + " " + (sum.putKB >> 10) + "KB");
        }, 2000);
      };
      const X = XMLHttpRequest.prototype, xo = X.open, xs = X.send, xa = X.abort;
      X.open = function (m, u) {
        this.__acUrl = ON ? audioURL(m, u) : null; this.__acAborted = false; this.__acServed = false;
        if (this.__acUrl && !this.__acHooked) {
          this.__acHooked = true;
          // 처음 받은 것을 저장. 게임의 onload(곧바로 디코딩해 버퍼를 분리)보다 먼저 도는 readystatechange 에서 복사한다
          this.addEventListener("readystatechange", () => {
            if (this.readyState !== 4 || !this.__acUrl || this.__acServed || this.status !== 200 || !(this.responseType in kinds)) return;
            const res = this.response; if (res === null || res === undefined) return;
            const size = sizeOf(res); if (!size) return;
            const url = this.__acUrl, copy = res instanceof ArrayBuffer ? res.slice(0) : res, type = this.getResponseHeader("content-type") || "application/octet-stream";
            open().then((c) => {
              if (!c || !ON) return;
              const bare = url.split("?")[0];
              return c.delete(bare, { ignoreSearch: true })   // 예전 판(다른 ?t=)은 지운다
                .then(() => c.put(url, new Response(copy, { headers: { "content-type": type } })))
                .then(() => { sum.put++; sum.putKB += size; note(); });
            }).catch((e) => dbg("store failed " + e));
          });
        }
        return xo.apply(this, arguments);
      };
      const finish = (xhr, buf, type, url) => {
        const def = (k, v) => Object.defineProperty(xhr, k, { value: v, configurable: true });
        const size = sizeOf(buf);
        def("readyState", 4); def("status", 200); def("statusText", "OK"); def("response", buf); def("responseURL", url);
        if (typeof buf === "string") def("responseText", buf);
        def("getResponseHeader", (h) => { const k = String(h).toLowerCase(); return k === "content-type" ? type : k === "content-length" ? String(size) : null; });
        def("getAllResponseHeaders", () => "content-type: " + type + "\\r\\ncontent-length: " + size + "\\r\\n");
        const pe = (t) => new ProgressEvent(t, { lengthComputable: true, loaded: size, total: size });
        xhr.dispatchEvent(new Event("readystatechange"));
        xhr.dispatchEvent(pe("progress")); xhr.dispatchEvent(pe("load")); xhr.dispatchEvent(pe("loadend"));
      };
      X.send = function () {
        const url = this.__acUrl, args = arguments;
        if (!url || !ON || !(this.responseType in kinds)) return xs.apply(this, args);
        const t0 = performance.now(), read = kinds[this.responseType];
        open().then((c) => c ? c.match(url) : null).then((r) => {
          if (this.__acAborted) return;
          if (!r) { xs.apply(this, args); return; }
          const type = r.headers.get("content-type") || "application/octet-stream";
          return r[read]().then((buf) => {
            if (this.__acAborted) return;
            this.__acServed = true;
            const ms = performance.now() - t0;
            sum.hit++; sum.hitKB += sizeOf(buf); sum.hitMs += ms; sum.hitMax = Math.max(sum.hitMax, ms); note();
            finish(this, buf, type, url);
          });
        }).catch((e) => { dbg("read failed " + e); if (!this.__acAborted && !this.__acServed) { try { xs.apply(this, args); } catch (x) {} } });
      };
      X.abort = function () { this.__acAborted = true; return xa.apply(this, arguments); };
      // 기술 애니메이션 JSON 은 XHR 이 아니라 fetch 로 받는다. 같은 규칙으로 저장한다
      const fo = window.fetch;
      if (fo) window.fetch = function (input, init) {
        const args = arguments, str = typeof input === "string" || input instanceof URL;
        const url = ON ? audioURL((init && init.method) || (str ? "GET" : input.method), str ? String(input) : input.url) : null;
        if (!url) return fo.apply(this, args);
        const t0 = performance.now();
        return open().then((c) => c ? c.match(url) : null).catch(() => null).then((r) => {
          if (r) {
            const ms = performance.now() - t0;
            sum.hit++; sum.hitKB += Number(r.headers.get("content-length")) || 0; sum.hitMs += ms; sum.hitMax = Math.max(sum.hitMax, ms); note();
            return r;
          }
          return fo.apply(this, args).then((res) => {
            if (res.status === 200 && ON) {
              const type = res.headers.get("content-type") || "application/octet-stream";
              res.clone().blob().then((b) => open().then((c) => {
                if (!c || !ON || !b.size) return;
                return c.delete(url.split("?")[0], { ignoreSearch: true })
                  .then(() => c.put(url, new Response(b, { headers: { "content-type": type, "content-length": String(b.size) } })))
                  .then(() => { sum.put++; sum.putKB += b.size; note(); });
              })).catch((e) => dbg("store failed " + e));
            }
            return res;
          });
        });
      };
      window.__bingsuAudioCache = (v) => { ON = !!v; if (!ON) { store = null; caches.delete(NAME).catch(() => {}); } };
      if (!ON) { caches.delete(NAME).catch(() => {}); return; }
      // 디버그: 시작할 때 저장된 수와 용량
      open().then((c) => c && c.keys()).then((k) => {
        const est = navigator.storage && navigator.storage.estimate ? navigator.storage.estimate() : Promise.resolve({});
        return est.then((e) => dbg("on entries=" + (k ? k.length : 0) + " usage=" + ((e.usage || 0) / 1048576).toFixed(0) + "MB quota=" + ((e.quota || 0) / 1048576).toFixed(0) + "MB"));
      }).catch(() => {});
    })();
    """
    }

    /// 무음 모드에서도 소리 재생. WebKit 은 Web Audio 만 쓰는 페이지를 "ambient"(무음 스위치를 따름)로 다룬다.
    /// 1) Audio Session API 로 분류를 playback 으로, 2) 그것만으로 안 되는 기기(iPad 포켓로그, 2026-10-31)를 위해
    /// 아무 소리 없는 <audio> 를 반복 재생해 WebKit 이 페이지를 미디어 재생으로 보게 한다. 끄면 둘 다 되돌린다.
    /// 네이티브가 설정을 바꾸면 `__bingsuSilentMode(true|false)` 를 부른다
    static func silentMode(playInSilent: Bool) -> String {
        """
        (() => {
          const post = (m) => { try { window.webkit.messageHandlers.bowl.postMessage({ event: "audio", msg: m }); } catch (e) {} };
          let on = \(playInSilent ? "true" : "false"), held = false, el = null, url = null;
          // 0.5초짜리 8kHz 8비트 무음 WAV (0x80 = 무음)
          const silentURL = () => {
            if (url) return url;
            const n = 4000, b = new Uint8Array(44 + n), v = new DataView(b.buffer);
            const tag = (o, t) => { for (let i = 0; i < 4; i++) b[o + i] = t.charCodeAt(i); };
            tag(0, "RIFF"); v.setUint32(4, 36 + n, true); tag(8, "WAVE"); tag(12, "fmt ");
            v.setUint32(16, 16, true); v.setUint16(20, 1, true); v.setUint16(22, 1, true);
            v.setUint32(24, 8000, true); v.setUint32(28, 8000, true); v.setUint16(32, 1, true); v.setUint16(34, 8, true);
            tag(36, "data"); v.setUint32(40, n, true); b.fill(0x80, 44);
            try { url = URL.createObjectURL(new Blob([b], { type: "audio/wav" })); }
            catch (e) { let s = ""; for (const x of b) s += String.fromCharCode(x); url = "data:audio/wav;base64," + btoa(s); }
            return url;
          };
          const keep = () => {
            if (!on || held || document.hidden) { if (el) el.pause(); return; }
            if (!el) {
              el = document.createElement("audio"); el.__bKeep = true;   // 원래 무음이라 소리 끄기에서 뺀다
              el.loop = true; el.preload = "auto"; el.setAttribute("playsinline", ""); el.setAttribute("x-webkit-airplay", "deny");
              el.src = silentURL();
            }
            const p = el.play(); if (p && p.catch) p.catch((e) => post("silent keep failed " + e));
          };
          const apply = (v) => {
            on = !!v;
            try { if (navigator.audioSession) navigator.audioSession.type = on ? "playback" : "ambient"; } catch (e) {}
            keep();
            post("session " + (navigator.audioSession ? navigator.audioSession.type : "none") + " keep=" + on);
          };
          window.__bingsuSilentMode = apply;
          // 네이티브: 게임이 안 보이거나(홈·다른 앱) 일시정지면 true. 무음 재생이 백그라운드 소리를 살려 두지 않게
          window.__bingsuSilentHold = (h) => { held = !!h; keep(); };
          try { if (navigator.audioSession) navigator.audioSession.type = on ? "playback" : "ambient"; } catch (e) {}
          // 페이지가 뜬 뒤 무음 <audio> 시작, 첫 터치·키에서 한 번 더 (자동 재생이 막힌 경우), 다시 보일 때 다시
          document.addEventListener("DOMContentLoaded", () => apply(on), { once: true });
          for (const t of ["pointerdown", "touchend", "keydown"]) window.addEventListener(t, keep, { once: true, capture: true });
          document.addEventListener("visibilitychange", keep);
        })();
        """
    }

    /// 효과음 감시: 게임이 어떤 소리 파일을 재생하는지 알아내 네이티브로 알린다 (컨트롤러 진동용).
    /// XHR 로 받은 ArrayBuffer → 파일 경로, decodeAudioData 결과 AudioBuffer → 파일 경로를 이어 두고,
    /// AudioBufferSourceNode.start 때 그 경로의 파일 이름만 보낸다 (URL 전체·쿼리는 보내지 않음).
    static let sfxWatch = """
    (() => {
      const post = (b) => { try { window.webkit.messageHandlers.sfx.postMessage(b); } catch (e) {} };
      const dbg = (m) => { if (window.__bingsuKeyDebug) { try { window.webkit.messageHandlers.bowl.postMessage({ event: "sfxdbg", msg: m }); } catch (e) {} } };
      const AUDIO = /\\.(wav|ogg|mp3|m4a|aac|flac|opus|webm)(\\?|$)/i;
      const nameOf = (url) => { try { const p = String(url).split("?")[0].split("#")[0]; return decodeURIComponent(p.split("/").pop() || ""); } catch (e) { return ""; } };
      const byArray = new WeakMap();   // ArrayBuffer → 파일 이름
      const byLength = new Map();      // 바이트 길이 → 파일 이름 (복사된 버퍼 대비, 길이가 겹치면 지움)
      const byAudio = new WeakMap();   // AudioBuffer → 파일 이름
      const remember = (buf, url) => {
        if (!(buf instanceof ArrayBuffer) || !AUDIO.test(String(url))) return;
        const n = nameOf(url); if (!n) return;
        dbg("remember " + n + " " + buf.byteLength);
        byArray.set(buf, n);
        if (byLength.has(buf.byteLength) && byLength.get(buf.byteLength) !== n) byLength.set(buf.byteLength, null);
        else byLength.set(buf.byteLength, n);
      };
      // XHR (Phaser 오디오 로더)
      try {
        // 게임의 onload 보다 먼저 돌도록 open() 때 readystatechange 리스너를 건다 (리스너는 등록 순서대로 실행)
        const open = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (m, url, ...rest) {
          if (!this.__bingsuHooked) {
            this.__bingsuHooked = true;
            this.addEventListener("readystatechange", () => {
              try { if (this.readyState === 4 && this.responseType === "arraybuffer") remember(this.response, this.__bingsuUrl); } catch (e) {}
            });
          }
          this.__bingsuUrl = url;
          return open.call(this, m, url, ...rest);
        };
      } catch (e) {}
      // fetch(...).arrayBuffer()
      try {
        const of = window.fetch;
        window.fetch = function (input, init) {
          const url = typeof input === "string" ? input : (input && input.url) || "";
          const p = of.call(this, input, init);
          if (!AUDIO.test(url)) return p;
          return p.then((r) => {
            try { const ab = r.arrayBuffer.bind(r); r.arrayBuffer = () => ab().then((b) => { remember(b, url); return b; }); } catch (e) {}
            return r;
          });
        };
      } catch (e) {}
      // decodeAudioData: 들어온 ArrayBuffer 의 이름을 결과 AudioBuffer 에 붙인다
      for (const C of [globalThis.AudioContext, globalThis.webkitAudioContext, globalThis.OfflineAudioContext]) {
        if (!C || !C.prototype || !C.prototype.decodeAudioData) continue;
        const orig = C.prototype.decodeAudioData;
        C.prototype.decodeAudioData = function (buf, ok, err) {
          let n = null;
          try { n = (buf instanceof ArrayBuffer && (byArray.get(buf) || byLength.get(buf.byteLength))) || null; } catch (e) {}
          dbg("decode " + (n || "?") + " len=" + (buf && buf.byteLength));
          const tag = (ab) => { if (n && ab) { try { byAudio.set(ab, n); } catch (e) {} } return ab; };
          const r = orig.call(this, buf, ok ? (ab) => ok(tag(ab)) : undefined, err);
          return r && typeof r.then === "function" ? r.then(tag) : r;
        };
      }
      // 재생 시작
      try {
        const S = globalThis.AudioBufferSourceNode;
        const start = S.prototype.start;
        let lastName = "", lastAt = 0;
        S.prototype.start = function (...a) {
          try {
            const n = this.buffer && byAudio.get(this.buffer);
            const now = performance.now();
            if (!n) dbg("start untagged len=" + (this.buffer && this.buffer.length));
            if (n && !(n === lastName && now - lastAt < 40)) { lastName = n; lastAt = now; post({ name: n.slice(0, 80) }); }
          } catch (e) {}
          return start.apply(this, a);
        };
      } catch (e) {}
      // RPG Maker MV·MZ 화면 흔들림: Game_Screen 은 게임 스크립트가 늦게 만든다. 0.5초마다 찾아 한 번 건다 (2분까지)
      let shakeTries = 0;
      const shakeTimer = setInterval(() => {
        try {
          const G = globalThis.Game_Screen;
          if (G && G.prototype && typeof G.prototype.startShake === "function" && !G.prototype.startShake.__bingsu) {
            const orig = G.prototype.startShake;
            const wrapped = function (power, speed, duration) {
              try { const p = Number(power), d = Number(duration); if (p > 0 && d > 0) post({ shake: Math.min(p, 9), frames: Math.min(d, 600) }); } catch (e) {}
              return orig.apply(this, arguments);
            };
            wrapped.__bingsu = true;
            G.prototype.startShake = wrapped;
            clearInterval(shakeTimer);
          } else if (++shakeTries > 240) clearInterval(shakeTimer);
        } catch (e) { clearInterval(shakeTimer); }
      }, 500);
    })();
    """

    /// 포켓로그: 자체 터치 컨트롤은 숨기고, 빙수 가상 패드 입력을 그 숨겨진 버튼([data-key])의 pointer 리스너로 넣는다.
    /// 포켓로그는 키보드 이벤트 대신 이 경로로 Phaser 게임 이벤트("input_down")를 직접 쏘므로 가장 확실하다.
    static let pokerogueBridge = """
    (() => {
      const s = document.createElement("style");
      s.textContent = "#touchControls{display:none!important}";
      (document.head || document.documentElement).appendChild(s);
      // KeyboardEvent.code → 포켓로그 Button 이름 (data-key)
      const MAP = { ArrowUp: "UP", ArrowDown: "DOWN", ArrowLeft: "LEFT", ArrowRight: "RIGHT",
                    KeyZ: "ACTION", Space: "ACTION", KeyX: "CANCEL", Backspace: "CANCEL",
                    KeyC: "STATS", ShiftLeft: "STATS", Escape: "MENU", KeyM: "MENU", Enter: "SUBMIT",
                    KeyR: "CYCLE_SHINY", KeyF: "CYCLE_FORM", KeyG: "CYCLE_GENDER", KeyE: "CYCLE_ABILITY",
                    KeyN: "CYCLE_NATURE", KeyV: "CYCLE_TERA", PageUp: "SPEED_UP", PageDown: "SLOW_DOWN" };
      const held = {};
      const post = (n, b) => { try { window.webkit.messageHandlers[n].postMessage(b); } catch (e) {} };
      const fire = (el, type) => el.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, pointerType: "touch", isPrimary: true }));
      const orig = window.__bingsu && window.__bingsu.key;
      const press = (code, down) => {
        const name = MAP[code];
        const el = name && document.querySelector('[data-key="' + name + '"]');
        if (window.__bingsuKeyDebug) post("bowl", { event: "prkey", msg: code + " → " + name + " el=" + (el ? el.id : "none") + " down=" + down });
        if (!el) { if (orig) orig(code, down); return; }
        if (down) { if (held[code]) return; held[code] = el; fire(el, "pointerdown");
          if (window.__bingsuKeyDebug) post("bowl", { event: "prkey", msg: "after down active=" + el.classList.contains("active") + " tc=" + (document.getElementById("touchControls") || {}).className + " ds=" + JSON.stringify(document.documentElement.dataset) }); }
        else { const h = held[code]; delete held[code]; if (h) fire(h, "pointerup"); }
      };
      const install = () => { if (window.__bingsu) window.__bingsu.key = press; };
      install(); document.addEventListener("DOMContentLoaded", install);
    })();
    """

    /// 3D 그리기 가속 (일시정지 설정, 2026-12-05, 빌드 65 부터 기본 켬). 어떤 웹 게임에도 넣지만, 아래 세 단계가 그대로 나올 때만 손댄다.
    /// 3D 필드 위에 캐릭터를 그리는 게임이 "지형 뒤에 가려지기"를 이렇게 하는 일이 있다 (레조넌스 4.1.0 captureCover):
    ///   ① 다른 캔버스 X 에 화면 캔버스 S 의 한 부분을 복사 (`copy`)
    ///   ② X 를 WebGL 캔버스 G 의 알파로 오림 (`destination-in`)
    ///   ③ X 를 S 의 같은 자리에 다시 덮음
    /// WebKit 은 그리는 도중의 S 를 읽으면(①) 그때까지의 그리기를 GPU 에서 끝내고 넘겨받아야 해서, 캐릭터 수만큼 한 프레임이 멈춘다
    /// (iPhone 16, 칠보시티 바닷가: 가림 4~5번에 25~29fps → 이 방식으로 59~60fps). ① ② 를 미뤄 두었다가 ③ 에서 G 의 그 부분을 S 에 바로 그린다.
    /// 결과는 같은 그림이다(S 의 그 자리는 G 를 옮겨 그린 것이므로). 순서가 어긋나면 미뤄 둔 것을 그때의 설정으로 그려 놓고 손을 뗀다.
    /// 다른 점: G 가 반투명한 자리(물·모서리)는 원래 방식이 "S 에 섞인 색"을 덮고 이 방식은 "G 의 색"을 덮어 조금 다를 수 있다.
    /// 또 캐릭터보다 먼저 화면 전체에 덧칠한 효과(밤 색조 등)가 있으면 그 자리만 효과가 빠진다 — 레조넌스 4.1.0 은 효과를 캐릭터 다음에 덮는다.
    static func drawFix(on: Bool) -> String {
        """
        (() => {
          if (window.__bingsuDrawFixReady) return; window.__bingsuDrawFixReady = true;
          window.__bingsuDrawFix = \(on ? "true" : "false");
          // 맞음(③ 까지 가서 바로 그림)·어긋남(중간에 끊겨 원래대로 그림) 횟수. 계기가 10초마다 성능 기록으로 보낸다
          let hits = 0; const stat = { hit: 0, miss: 0 };
          window.__bingsuDrawFixHits = () => { const h = hits; hits = 0; return h; };
          window.__bingsuDrawFixStats = () => stat;
          const OC = window.OffscreenCanvas;
          const gl = new WeakSet();
          const markGL = (proto) => {
            if (!proto || !proto.getContext) return; const gc = proto.getContext;
            proto.getContext = function (t, ...a) { const c = gc.call(this, t, ...a); if (c && (t === "webgl" || t === "webgl2")) gl.add(this); return c; };
          };
          markGL(window.HTMLCanvasElement && HTMLCanvasElement.prototype); markGL(OC && OC.prototype);
          const onScreen = (c) => c instanceof HTMLCanvasElement && c.isConnected;
          // 그리기 설정: 미룬 그리기를 나중에 할 때 그때의 설정으로 되돌려 그린다 (잘라내기는 읽을 수 없어 clip·restore·reset 전에 먼저 그린다)
          const KEYS = ["globalAlpha", "globalCompositeOperation", "imageSmoothingEnabled", "imageSmoothingQuality", "filter",
                        "shadowBlur", "shadowColor", "shadowOffsetX", "shadowOffsetY"];
          const snap = (c) => { const o = { t: c.getTransform ? c.getTransform() : null }; for (const k of KEYS) if (k in c) o[k] = c[k]; return o; };
          const put = (c, o) => { if (o.t && c.setTransform) c.setTransform(o.t); for (const k of KEYS) if (k in o) { try { c[k] = o[k]; } catch (e) {} } };
          // 미뤄 둔 ①·② (X 하나당 하나)
          let pend = null;
          const P = [window.CanvasRenderingContext2D, window.OffscreenCanvasRenderingContext2D].filter(Boolean).map((k) => k.prototype);
          const raw = new Map(P.map((p) => [p, p.drawImage]));
          // 끊겼을 때 원래대로: ② 까지 왔으면 X 를 G 로 채운다 — 그사이 S 에 캐릭터가 그려졌을 수 있어 S 를 다시 읽지 않는다
          // (맞았을 때와 같은 그림). ① 만이면 S 는 아직 손대지 않은 그대로라 원래 그리기를 한다
          const flush = () => {
            const q = pend; pend = null; if (!q) return;
            stat.miss++;
            const c = q.ctx, now = snap(c);
            try {
              if (q.a2) { put(c, q.st2); c.globalCompositeOperation = "copy"; q.di.call(c, ...q.a2); }
              else { put(c, q.st1); q.di.call(c, ...q.a1); }
            } catch (e) {} finally { put(c, now); }
          };
          for (const p of P) {
            const di = raw.get(p);
            p.drawImage = function (src, ...a) {
              if (window.__bingsuDrawFix === false) { if (pend) flush(); return di.call(this, src, ...a); }
              const x = this.canvas;
              // ① X ← S 한 부분, (0,0) 에 같은 크기로
              if (a.length === 8 && onScreen(src) && x !== src && this.globalCompositeOperation === "copy"
                  && a[4] === 0 && a[5] === 0 && a[2] === a[6] && a[3] === a[7]) {
                if (pend) flush();
                pend = { ctx: this, di, x, s: src, ax: a[0], ay: a[1], w: a[2], h: a[3], a1: [src, ...a], st1: snap(this) };
                return;
              }
              if (pend) {
                // ② X ← G (destination-in)
                if (x === pend.x && !pend.a2 && gl.has(src) && a.length === 8 && this.globalCompositeOperation === "destination-in") {
                  pend.a2 = [src, ...a]; pend.g = src; pend.st2 = snap(this); return;
                }
                // ③ S ← X, 같은 자리 같은 크기
                if (pend.a2 && src === pend.x && x === pend.s && a.length === 8 && a[0] === 0 && a[1] === 0
                    && a[2] === pend.w && a[3] === pend.h && a[4] === pend.ax && a[5] === pend.ay && a[6] === pend.w && a[7] === pend.h) {
                  const q = pend; pend = null; const g = q.a2;
                  const sm = this.imageSmoothingEnabled; this.imageSmoothingEnabled = q.st2.imageSmoothingEnabled;
                  try { hits++; stat.hit++; return di.call(this, q.g, g[1], g[2], g[3], g[4], q.ax + g[5], q.ay + g[6], g[7], g[8]); }
                  finally { this.imageSmoothingEnabled = sm; }
                }
                // ② 전에 S 에 그리면 ① 이 읽을 그림이 바뀌므로 먼저 그린다. X 를 쓰거나 읽어도 먼저
                if (x === pend.x || src === pend.x || (!pend.a2 && x === pend.s)) flush();
              }
              return di.call(this, src, ...a);
            };
            // X 에 다른 그리기·읽기·잘라내기가 끼거나, ② 전에 S 에 그리면 미뤄 둔 것부터
            for (const m of ["getImageData", "putImageData", "fillRect", "clearRect", "fill", "stroke", "fillText", "strokeText",
                             "clip", "restore", "reset", "createPattern"]) {
              const f = p[m]; if (typeof f !== "function") continue;
              p[m] = function (...a) {
                if (pend && (this.canvas === pend.x || (!pend.a2 && this.canvas === pend.s) || (m === "createPattern" && a[0] === pend.x))) flush();
                return f.apply(this, a);
              };
            }
          }
          // X 를 그림·파일로 꺼내 가거나, 3D 텍스처로 올리거나, 크기를 바꾸는 경우
          const before = (proto, names, hit) => {
            if (!proto) return;
            for (const n of names) {
              const f = proto[n]; if (typeof f !== "function") continue;
              proto[n] = function (...a) { if (pend && hit(this, a)) flush(); return f.apply(this, a); };
            }
          };
          before(OC && OC.prototype, ["transferToImageBitmap", "convertToBlob"], (t) => t === pend.x);
          before(window.HTMLCanvasElement && HTMLCanvasElement.prototype, ["toDataURL", "toBlob"], (t) => t === pend.x);
          const cib = window.createImageBitmap;
          if (cib) window.createImageBitmap = function (src, ...a) { if (pend && src === pend.x) flush(); return cib.call(this, src, ...a); };
          for (const k of [window.WebGLRenderingContext, window.WebGL2RenderingContext]) {
            before(k && k.prototype, ["texImage2D", "texSubImage2D"], (t, a) => a.includes(pend.x));
          }
          for (const C of [OC, window.HTMLCanvasElement]) {
            for (const k of ["width", "height"]) {
              const d = C && Object.getOwnPropertyDescriptor(C.prototype, k); if (!d || !d.set) continue;
              Object.defineProperty(C.prototype, k, { ...d, set(v) { if (pend && this === pend.x) flush(); d.set.call(this, v); } });
            }
          }
          // 프레임이 끝날 때까지 ③ 이 안 오면 원래대로 그려 둔다
          const tick = () => { if (pend) flush(); requestAnimationFrame(tick); };
          requestAnimationFrame(tick);
        })();
        """
    }

    #if DEBUG
    /// 디버그 빌드 전용 측정 (DiagLog 로 감). 멈춤마다 그 사이 받은 파일·메인 스레드 막힘·디코딩을, 15초마다 메모리 짐작 수치를 보낸다.
    /// 주소는 경로만(쿼리 없음) 보낸다: 로그인 토큰이 기록에 남지 않게
    static let diag = """
    (() => {
      const post = (m) => { try { window.webkit.messageHandlers.diag.postMessage(String(m).slice(0, 600)); } catch (e) {} };
      const path = (u) => { try { const x = new URL(u, location.href); return (x.host === location.host ? "" : x.host) + x.pathname.slice(-70); } catch (e) { return "?"; } };
      // 그림 종류: 이미지는 주소의 폴더 두 단계(images/pokemon 등), 캔버스는 글자·그림을 그린 것
      const dirOf = (u) => { try { const parts = new URL(u, location.href).pathname.split("/").filter(Boolean); return parts.slice(0, Math.min(3, parts.length - 1)).join("/") || "root"; } catch (e) { return "?"; } };
      // 게임이 XHR 로 받은 그림을 blob: 주소로 바꿔 쓰므로, blob 주소 → 원래 주소를 기억해 둔다
      const blobFrom = new WeakMap(), blobSrc = new Map();
      // Canvas 2D 백킹과 디코딩된 그림. 팥빙수·녹차빙수 게임은 WebGL 을 안 쓰고 캔버스에 직접 그리는 것이 있어
      // (레조넌스가 그렇다: tex=0) 위의 WebGL 계측에 아무것도 안 잡힌다. 그래서 따로 센다.
      // 화면에 안 붙인 캔버스(스프라이트·글자 캐시)도 세야 하므로 DOM 을 훑지 않고 만들 때 등록한다.
      let canvasRefs = []; const WR = window.WeakRef;
      const seenCanvas = typeof WeakSet === "function" ? new WeakSet() : null;
      const regCanvas = (c) => {
        try {
          if (!WR || !c) return;
          if (seenCanvas) { if (seenCanvas.has(c)) return; seenCanvas.add(c); }
          canvasRefs.push(new WR(c));
        } catch (e) {}
      };
      const canvasStat = () => {
        if (!WR) return [-1, 0];
        // HTML 에 직접 적힌 캔버스(레조넌스의 <canvas id="screen">)는 createElement 를 안 지나므로 여기서 줍는다
        try { const list = document.getElementsByTagName("canvas"); for (let i = 0; i < list.length; i++) regCanvas(list[i]); } catch (e) {}
        let n = 0, b = 0; const alive = [];
        for (const r of canvasRefs) {
          const c = r.deref(); if (!c) continue;
          alive.push(r); n++; b += (c.width || 0) * (c.height || 0) * 4;
        }
        canvasRefs = alive;
        return [n, b];
      };
      // 디코딩된 그림: 다 읽힌 뒤 naturalWidth*naturalHeight*4 (디코딩 버퍼의 근삿값).
      // 버려지면 FinalizationRegistry 가 빼므로 "아직 살아 있는 양" 이 나온다
      let imgN = 0, imgBytes = 0; const imgSeen = new Map(); let imgId = 0;
      const imgGone = typeof FinalizationRegistry === "function"
        ? new FinalizationRegistry((id) => { const b = imgSeen.get(id); if (b !== undefined) { imgN--; imgBytes -= b; imgSeen.delete(id); } })
        : null;
      const noteImg = (el) => {
        try {
          if (!el || el.__diagImg) return;
          const b = (el.naturalWidth || 0) * (el.naturalHeight || 0) * 4;
          if (!b) return;
          el.__diagImg = 1; imgN++; imgBytes += b;
          if (imgGone) { const id = ++imgId; imgSeen.set(id, b); imgGone.register(el, id); }
        } catch (e) {}
      };
      const watchImg = (el) => { try { if (el.complete) noteImg(el); else el.addEventListener("load", () => noteImg(el), { once: true }); } catch (e) {} };
      // ImageBitmap: close() 하지 않으면 디코딩된 픽셀이 그대로 남는다. 닫으면 width/height 가 0 이 되므로 그대로 세면 된다.
      // 레조넌스는 그림을 createImageBitmap 으로 만든다 — Image 계측에 안 잡히던 이유
      let bmpRefs = [];
      try {
        const cib = window.createImageBitmap;
        if (cib && WR) window.createImageBitmap = function () {
          return cib.apply(window, arguments).then((b) => { try { bmpRefs.push(new WR(b)); } catch (e) {} return b; });
        };
      } catch (e) {}
      const bmpStat = () => {
        if (!WR) return [-1, 0];
        let n = 0, b = 0; const alive = [];
        for (const r of bmpRefs) {
          const x = r.deref(); if (!x) continue;
          alive.push(r);
          const w = x.width || 0, h = x.height || 0;
          if (w && h) { n++; b += w * h * 4; }
        }
        bmpRefs = alive;
        return [n, b];
      };
      const createEl = document.createElement.bind(document);
      document.createElement = function (tag) {
        const el = createEl.apply(null, arguments);
        try {
          const t = String(tag).toLowerCase();
          if (t === "canvas") regCanvas(el); else if (t === "img") watchImg(el);
        } catch (e) {}
        return el;
      };
      try {
        const I = window.Image;
        if (I) { window.Image = function (w, h) { const el = new I(w, h); watchImg(el); return el; }; window.Image.prototype = I.prototype; }
      } catch (e) {}
      try {
        const OC = window.OffscreenCanvas;
        if (OC) { window.OffscreenCanvas = function (w, h) { const o = new OC(w, h); regCanvas(o); return o; }; window.OffscreenCanvas.prototype = OC.prototype; }
      } catch (e) {}

      // 아직 안 버린 blob 주소와 그 크기. 팥빙수(Electron) 게임의 소리는 Ogg 폴리필이 OfflineAudioContext 로 풀어
      // WAV Blob 주소로 바꿔 끼우기 때문에 AudioContext 계측(decodeAudioData)에 안 잡힌다. 안 푼 WAV 는 크므로 여기서 센다
      const blobLive = new Map(); let blobBytes = 0;
      const cou = URL.createObjectURL, rou = URL.revokeObjectURL;
      URL.createObjectURL = function (o) {
        const u = cou.call(URL, o); const from = o && blobFrom.get(o);
        if (from) { blobSrc.set(u, from); if (blobSrc.size > 5000) blobSrc.clear(); }
        try { const n = o && o.size; if (typeof n === "number" && !blobLive.has(u)) { blobLive.set(u, n); blobBytes += n; } } catch (e) {}
        return u;
      };
      URL.revokeObjectURL = function (u) {
        try { if (blobLive.has(u)) { blobBytes -= blobLive.get(u); blobLive.delete(u); } } catch (e) {}
        return rou.call(URL, u);
      };
      try { const ra = Response.prototype.arrayBuffer; Response.prototype.arrayBuffer = function () { const u = this.url; return ra.call(this).then((b) => { try { abFrom.set(b, path(u)); } catch (e) {} return b; }); }; } catch (e) {}
      try { const rb = Response.prototype.blob; Response.prototype.blob = function () { const u = this.url; return rb.call(this).then((b) => { try { blobFrom.set(b, u); } catch (e) {} return b; }); }; } catch (e) {}
      const kindOf = (s) => {
        if (!s) return "raw";
        if (s instanceof HTMLCanvasElement) return "canvas";
        if (s instanceof HTMLVideoElement) return "video";
        const src = s.currentSrc || s.src;
        if (!src) return s.constructor ? s.constructor.name : "?";
        if (src.startsWith("data:")) return "data-url";
        if (src.startsWith("blob:")) { const o = blobSrc.get(src); return o ? dirOf(o) : "blob"; }
        return dirOf(src);
      };
      // WebGL 텍스처: 만든 것·지운 것·올린 크기 (게임이 그림을 안 지우고 쌓는지)
      const tex = new Map(); let texBytes = 0, texMade = 0, texGone = 0; const bound = new WeakMap(), unitOf = new WeakMap();
      for (const C of [window.WebGLRenderingContext, window.WebGL2RenderingContext]) {
        if (!C) continue; const p = C.prototype;
        const cT = p.createTexture, dT = p.deleteTexture, bT = p.bindTexture, tI = p.texImage2D, aT = p.activeTexture;
        // 텍스처 유닛마다 따로 묶이므로 유닛별로 기억한다 (마지막 것만 보면 다른 유닛의 업로드를 엉뚱한 텍스처에 셈)
        p.activeTexture = function (u) { unitOf.set(this, u); return aT.call(this, u); };
        p.createTexture = function () { const t = cT.call(this); if (t) { tex.set(t, { b: 0, k: "empty" }); texMade++; } return t; };
        p.deleteTexture = function (t) { if (t && tex.has(t)) { texBytes -= tex.get(t).b; tex.delete(t); texGone++; } return dT.call(this, t); };
        p.bindTexture = function (target, t) {
          if (target === this.TEXTURE_2D) { let m = bound.get(this); if (!m) { m = new Map(); bound.set(this, m); } m.set(unitOf.get(this) || this.TEXTURE0, t); }
          return bT.call(this, target, t);
        };
        p.texImage2D = function (...a) {
          try {
            const m = bound.get(this), t = m && m.get(unitOf.get(this) || this.TEXTURE0);
            if (a[0] === this.TEXTURE_2D && a[1] === 0 && t && tex.has(t)) {
              let w = 0, h = 0, k = "raw";
              if (a.length >= 8) { w = a[3]; h = a[4]; k = "raw:" + w + "x" + h; } else {
                const s = a[5]; w = (s && (s.naturalWidth || s.videoWidth || s.width)) || 0; h = (s && (s.naturalHeight || s.videoHeight || s.height)) || 0;
                k = kindOf(s);
              }
              const b = w * h * 4; texBytes += b - tex.get(t).b; tex.set(t, { b, k });
            }
          } catch (e) {}
          return tI.apply(this, a);
        };
      }
      // 오디오 디코딩: 횟수·디코딩된 크기(누적)·최근 디코딩 시간
      let decN = 0, decBytes = 0, liveN = 0, liveBytes = 0; const decLog = [];
      // 아직 버려지지 않은(가비지 컬렉션 안 된) 디코딩 결과
      // 곡별: 아직 살아 있는 디코딩 결과의 이름·크기·표본율 (받은 ArrayBuffer → 주소로 이름을 찾는다)
      const abFrom = new WeakMap(), live = new Map(); let liveId = 0;
      const gone = typeof FinalizationRegistry === "function" ? new FinalizationRegistry((id) => { const x = live.get(id); if (x) { liveN--; liveBytes -= x.b; live.delete(id); } }) : null;
      for (const name of ["AudioContext", "webkitAudioContext"]) {
        const C = window[name]; if (!C || !C.prototype.decodeAudioData) continue;
        const orig = C.prototype.decodeAudioData;
        C.prototype.decodeAudioData = function (buf, ok, err) {
          const t0 = performance.now(), size = buf && buf.byteLength || 0;
          let src = "?"; try { src = (buf && abFrom.get(buf)) || "?"; } catch (e) {}
          const done = (ab) => { if (!ab || ab.__diag) return; ab.__diag = 1; const b = ab.length * ab.numberOfChannels * 4; decN++; decBytes += b;
                                 if (gone) { const id = ++liveId; live.set(id, { n: src, b, r: ab.sampleRate, at: performance.now() }); liveN++; liveBytes += b; gone.register(ab, id); }
                                 decLog.push({ at: performance.now(), ms: performance.now() - t0, kb: size >> 10 }); if (decLog.length > 50) decLog.shift(); };
          const r = orig.call(this, buf, ok ? (ab) => { done(ab); ok(ab); } : undefined, err);
          if (r && typeof r.then === "function") r.then(done, () => {});
          return r;
        };
      }
      // 받은 파일 (최근 것만 보관)
      const res = []; let resN = 0, resBytes = 0;
      try { performance.setResourceTimingBufferSize(500); } catch (e) {}
      try {
        new PerformanceObserver((list) => {
          for (const e of list.getEntries()) {
            resN++; resBytes += e.transferSize || 0;
            res.push({ s: e.startTime, e: e.responseEnd, p: path(e.name), kb: (e.transferSize || 0) >> 10, k: e.initiatorType });
            // 오래 걸린 파일만. wait=보내기 전 대기·연결, ttfb=첫 바이트까지(서버·경로), dl=받기, body=풀린 크기
            if (e.duration > 1500) post("slow " + e.duration.toFixed(0) + "ms " + e.initiatorType + " " + path(e.name) + " " + ((e.transferSize || 0) >> 10) + "KB wait=" + (e.requestStart - e.startTime).toFixed(0) + " ttfb=" + (e.responseStart - e.requestStart).toFixed(0) + " dl=" + (e.responseEnd - e.responseStart).toFixed(0) + " body=" + ((e.decodedBodySize || 0) >> 10) + "KB " + (e.nextHopProtocol || "?") + (document.hidden ? " hidden" : ""));
          }
          if (res.length > 300) res.splice(0, res.length - 300);
          try { performance.clearResourceTimings(); } catch (e) {}
        }).observe({ type: "resource", buffered: true });
      } catch (e) { post("no resource observer " + e); }
      // 아직 안 끝난 요청 (끝난 것만 남는 resource 기록으로는 "응답이 안 와서 계속 로딩" 이 안 보인다)
      const pending = new Map(); let reqId = 0, reqFail = 0;
      const reqStart = (method, url) => { const id = ++reqId; pending.set(id, { m: method, p: path(url), t: performance.now() }); return id; };
      const reqEnd = (id, how) => {
        const r = pending.get(id); if (!r) return; pending.delete(id);
        const ms = performance.now() - r.t;
        if (how !== "ok") reqFail++;
        if (how !== "ok" || ms > 3000) post("req " + how + " " + ms.toFixed(0) + "ms " + r.m + " " + r.p);
      };
      const fetchOrig = window.fetch;
      if (fetchOrig) window.fetch = function (input, init) {
        const url = typeof input === "string" ? input : (input && input.url) || String(input);
        const method = (init && init.method) || (input && input.method) || "GET";
        const id = reqStart(method, url);
        return fetchOrig.apply(this, arguments).then((r) => { reqEnd(id, r.ok ? "ok" : "http" + r.status); return r; },
                                                     (e) => { reqEnd(id, "fail:" + ((e && e.name) || e)); throw e; });
      };
      const xo = XMLHttpRequest.prototype.open, xs = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (method, url) {
        this.__diagReq = [method, url];
        // 소리 이름: 게임의 onload(곧바로 디코딩)보다 먼저 돌도록 open 때 readystatechange 에 건다 (loadend 는 onload 뒤라 늦다)
        if (!this.__diagRS) { this.__diagRS = true; this.addEventListener("readystatechange", () => {
          try { if (this.readyState === 4 && this.responseType === "arraybuffer" && this.response) abFrom.set(this.response, path(this.__diagReq[1])); } catch (e) {}
        }); }
        return xo.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function () {
        const [method, url] = this.__diagReq || ["?", "?"]; const id = reqStart("xhr " + method, url);
        this.addEventListener("loadend", () => {
          reqEnd(id, this.status >= 200 && this.status < 400 ? "ok" : "xhr" + this.status);
          try { if (this.responseType === "blob" && this.response) blobFrom.set(this.response, url); } catch (e) {}
        });
        return xs.apply(this, arguments);
      };
      setInterval(() => {
        const now = performance.now();
        const old = Array.from(pending.values()).filter((r) => now - r.t > 5000);
        if (old.length) post("WAITING " + old.length + " [" + old.slice(0, 6).map((r) => r.m + " " + r.p + " " + ((now - r.t) / 1000).toFixed(0) + "s").join(", ") + "]");
      }, 5000);
      // 메인 스레드 막힘: 100ms 타이머가 늦게 온 만큼
      const blocks = []; let hbLast = performance.now();
      setInterval(() => { const now = performance.now(), gap = now - hbLast; hbLast = now;
        if (gap > 350 && !document.hidden) { blocks.push({ at: now, ms: gap - 100 }); if (blocks.length > 50) blocks.shift(); } }, 100);
      // 화면 멈춤: 0.3초 넘게 프레임이 안 온 때, 그 사이에 있었던 일
      let last = performance.now(), frames = 0, stalls = 0, hiddenAt = 0;
      document.addEventListener("visibilitychange", () => { hiddenAt = performance.now(); post("visible " + !document.hidden); });
      const tick = (t) => {
        const d = t - last; last = t; frames++;
        if (d > 300 && !document.hidden && t - hiddenAt > 1000) {
          stalls++;
          const from = t - d - 200;
          const r = res.filter((x) => x.e >= from || x.s >= from);
          const b = blocks.filter((x) => x.at >= from).reduce((a, x) => a + x.ms, 0);
          const dc = decLog.filter((x) => x.at >= from);
          post("STALL " + d.toFixed(0) + "ms block=" + b.toFixed(0) + "ms files=" + r.length + " [" + r.slice(-6).map((x) => x.p + ":" + x.kb + "KB/" + (x.e - x.s).toFixed(0) + "ms").join(", ") + "]"
               + " dec=" + dc.length + (dc.length ? "(" + dc.map((x) => x.kb + "KB/" + x.ms.toFixed(0)).slice(-4).join(",") + ")" : ""));
        }
        requestAnimationFrame(tick);
      };
      requestAnimationFrame(tick);
      let lastStat = performance.now(), statN = 0;
      setInterval(() => {
        const now = performance.now(), fps = frames * 1000 / (now - lastStat); frames = 0; lastStat = now;
        let nodes = -1; try { nodes = document.getElementsByTagName("*").length; } catch (e) {}
        const cvs = canvasStat(), cvN = cvs[0], cvB = cvs[1];
        const bms = bmpStat(), bmN = bms[0], bmB = bms[1];
        post("stat fps=" + fps.toFixed(1) + " stalls=" + stalls + " tex=" + tex.size + "(" + (texBytes / 1048576).toFixed(0) + "MB +" + texMade + "/-" + texGone + ")"
             + " dec=" + decN + "(" + (decBytes / 1048576).toFixed(0) + "MB) audioLive=" + liveN + "(" + (liveBytes / 1048576).toFixed(0) + "MB)" + " files=" + resN + "(" + (resBytes / 1048576).toFixed(1) + "MB)"
             + " blob=" + blobLive.size + "(" + (blobBytes / 1048576).toFixed(0) + "MB)"
             + " cv2d=" + cvN + "(" + (cvB / 1048576).toFixed(0) + "MB) img=" + imgN + "(" + (imgBytes / 1048576).toFixed(0) + "MB)"
             + " bmp=" + bmN + "(" + (bmB / 1048576).toFixed(0) + "MB)"
             + " dom=" + nodes + " canvas=" + document.getElementsByTagName("canvas").length + " audio=" + document.getElementsByTagName("audio").length
             + " pending=" + pending.size + " reqFail=" + reqFail + (navigator.onLine ? "" : " OFFLINE"));
        stalls = 0;
        if (++statN % 4 === 1) {
          const mix = new Map();
          for (const v of tex.values()) { const m = mix.get(v.k) || { n: 0, b: 0 }; m.n++; m.b += v.b; mix.set(v.k, m); }
          const byDir = new Map();
          for (const x of live.values()) { const d = x.n.split("/").slice(0, 3).join("/"); const m = byDir.get(d) || { n: 0, b: 0 }; m.n++; m.b += x.b; byDir.set(d, m); }
          post("audiomix " + Array.from(byDir.entries()).sort((a, b) => b[1].b - a[1].b).slice(0, 8).map(([k, m]) => k + "=" + m.n + "/" + (m.b / 1048576).toFixed(0) + "MB").join(" "));
          post("audiotop " + Array.from(live.values()).sort((a, b) => b.b - a.b).slice(0, 12)
               .map((x) => x.n.split("/").pop() + ":" + (x.b / 1048576).toFixed(0) + "MB@" + (x.r / 1000).toFixed(0) + "k/" + ((performance.now() - x.at) / 60000).toFixed(0) + "m").join(" "));
          post("texmix " + Array.from(mix.entries()).sort((a, b) => b[1].b - a[1].b).slice(0, 12)
               .map(([k, m]) => k + "=" + m.n + "/" + (m.b / 1048576).toFixed(1) + "MB").join(" "));
        }
      }, 15000);
      window.addEventListener("error", (e) => post("error " + e.message + " @" + path(e.filename || "") + ":" + e.lineno));
      window.addEventListener("unhandledrejection", (e) => post("rejection " + String(e.reason && (e.reason.message || e.reason)).slice(0, 200)));
      post("diag ready dpr=" + devicePixelRatio + " " + innerWidth + "x" + innerHeight);
    })();
    """

    /// 디버그 빌드 전용: 레조넌스 4.1.0 3D 필드 측정 (2026-12-05, 물가에서 10fps 대로 떨어진다는 제보).
    /// 4.1.0 은 필드를 WebGL2 캔버스에 그린 뒤 메인 2D 캔버스로 옮기고, 캐릭터마다 가림 처리를 위해
    /// 장면을 다시 그려(scissor) WebGL 캔버스를 또 2D 로 옮긴다. 그 횟수와 시간을 2초마다 `r3d` 줄로 남긴다.
    /// `mode == "nocover"`: 가림 처리용 3D 다시 그리기·오려 내기를 건너뛴다. 캐릭터가 배경에 덮여 투명해진다 (비용 나누기용).
    /// 우회(메인을 읽지 않고 3D 를 바로 덮기)는 정식 기능이 됐다: `drawFix` (일시정지 › 3D 그리기 가속)
    static func resonance3D(mode: String) -> String {
        """
        (() => {
          const NOCOVER = \(mode == "nocover" ? "true" : "false");
          const post = (m) => { try { window.webkit.messageHandlers.diag.postMessage(String(m).slice(0, 600)); } catch (e) {} };
          const glCanvas = new WeakSet(); let main = null;
          const gc = HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext = function (t, ...a) {
            const c = gc.call(this, t, ...a);
            if (c && (t === "webgl2" || t === "webgl")) glCanvas.add(this);
            return c;
          };
          const z = () => ({ glMain: 0, glMainMs: 0, glCov: 0, glCovMs: 0, glMax: 0, cv: 0, cvMs: 0, img: 0, imgMs: 0, draws: 0, near: 0, skipped: 0, raf: 0 });
          let st = z();
          // 게임은 조각·가림용 캔버스를 OffscreenCanvas 로 만든다: 그쪽 drawImage 도 감싼다
          const isCanvas = (x) => x instanceof HTMLCanvasElement || (window.OffscreenCanvas && x instanceof OffscreenCanvas);
          const wrapDI = (proto) => {
            if (!proto) return; const di = proto.drawImage;
            proto.drawImage = function (src, ...a) {
              const gl = glCanvas.has(src);
              // 메인 캔버스로 옮기는 것은 화면 전체 크기로 그리는 것 (a 가 4개: 0,0,W,H)
              const toMain = gl && a.length === 4 && a[0] === 0 && a[1] === 0 && this.canvas.width === a[2];
              if (toMain) main = this.canvas;
              if (gl && !toMain && NOCOVER) { st.skipped++; return; }

              const t0 = performance.now(); const r = di.call(this, src, ...a); const d = performance.now() - t0;
              if (gl) { if (toMain) { st.glMain++; st.glMainMs += d; } else { st.glCov++; st.glCovMs += d; } if (d > st.glMax) st.glMax = d; }
              else if (isCanvas(src)) { st.cv++; st.cvMs += d; }
              else { st.img++; st.imgMs += d; }
              return r;
            };
          };
          wrapDI(window.CanvasRenderingContext2D && CanvasRenderingContext2D.prototype);
          wrapDI(window.OffscreenCanvasRenderingContext2D && OffscreenCanvasRenderingContext2D.prototype);
          if (window.WebGL2RenderingContext) {
            const P = WebGL2RenderingContext.prototype; let sc = false;
            const en = P.enable, dis = P.disable, de = P.drawElements, cl = P.clear;
            P.enable = function (c) { if (c === this.SCISSOR_TEST) { sc = true; st.near++; } return en.call(this, c); };
            P.disable = function (c) { if (c === this.SCISSOR_TEST) sc = false; return dis.call(this, c); };
            P.drawElements = function (...a) { if (sc && NOCOVER) return; st.draws++; return de.apply(this, a); };
            P.clear = function (m) { if (sc && NOCOVER) return; return cl.call(this, m); };
          }
          // 게임의 rAF 콜백 안에서 쓴 JS 시간 (프레임당)
          const raf0 = window.requestAnimationFrame.bind(window);
          window.requestAnimationFrame = (cb) => raf0((t) => { const t0 = performance.now(); try { cb(t); } finally { st.raf += performance.now() - t0; } });
          const gaps = []; let last = 0;
          const tick = (t) => { if (last) gaps.push(t - last); last = t; raf0(tick); };
          raf0(tick);
          setInterval(() => {
            const n = gaps.length; if (!n || document.hidden) { gaps.length = 0; st = z(); return; }
            const sum = gaps.reduce((x, y) => x + y, 0), s = gaps.slice().sort((x, y) => x - y);
            const f = (v) => (v / n).toFixed(1);
            post("r3d fps=" + (1000 * n / sum).toFixed(1) + " p95=" + s[Math.floor(n * .95)].toFixed(0) + "ms"
                 + " glMain/f=" + f(st.glMain) + " " + f(st.glMainMs) + "ms glCover/f=" + f(st.glCov) + " " + f(st.glCovMs) + "ms max=" + st.glMax.toFixed(1)
                 + " 2dCopy/f=" + f(st.cv) + " " + f(st.cvMs) + "ms img/f=" + f(st.img) + " " + f(st.imgMs) + "ms raf=" + f(st.raf) + "ms near/f=" + f(st.near) + " draws/f=" + f(st.draws)
                 + (NOCOVER ? " NOCOVER skip/f=" + f(st.skipped) : "") + " fix=" + f(window.__bingsuDrawFixHits ? window.__bingsuDrawFixHits() : 0)
                 + (main ? " main=" + main.width + "x" + main.height : "") + " dpr=" + devicePixelRatio);
            gaps.length = 0; st = z();
          }, 2000);
          post("r3d ready nocover=" + NOCOVER + " drawFix=" + (window.__bingsuDrawFix !== false));
        })();
        """
    }

    /// 디버그 빌드 전용: 레조넌스 세이브를 "읽을 때만" 다른 자리로 옮겨 보여 준다 (`BINGSU_RESONANCE_WARP="맵,x,y"`).
    /// 이 판에서 게임이 rcb.* 에 쓰는 것은 모두 버려 실제 세이브·save.json·iCloud 는 그대로 남는다.
    /// 냉동실 스냅샷은 원래 getItem 을 따로 쥐고 있어 바뀐 세이브를 보지 못한다 (atDocumentStart 의 rawGet)
    static func resonanceWarp(map: Int, x: Int, y: Int, surf: Bool = false) -> String {
        """
        (() => {
          const W = { map: \(map), x: \(x), y: \(y), surf: \(surf ? "true" : "false") };
          const post = (m) => { try { window.webkit.messageHandlers.diag.postMessage(String(m).slice(0, 600)); } catch (e) {} };
          const S = Storage.prototype, g = S.getItem, set = S.setItem, rm = S.removeItem;
          const own = (s, k) => s === window.localStorage && String(k).startsWith("rcb.");
          S.getItem = function (k) {
            const v = g.call(this, k);
            if (v && this === window.localStorage && k === "rcb.story.v1") {
              try {
                const d = JSON.parse(v); let n = 0;
                const fix = (e) => { if (e && e.pos) { e.pos = { ...e.pos, map: W.map, x: W.x, y: W.y, dir: 2 }; delete e.pos.bridge; delete e.pos.elevation; if (W.surf) e.pos.surfing = true; else delete e.pos.surfing; n++; } };
                fix(d.auto); (d.slots || []).forEach(fix);
                post("warp story " + n + "곳 → " + W.map + "," + W.x + "," + W.y);
                return JSON.stringify(d);
              } catch (e) { post("warp 실패 " + e); }
            }
            return v;
          };
          let blocked = 0;
          S.setItem = function (k, v) { if (own(this, k)) { if (blocked++ % 20 === 0) post("warp 저장 막음 " + k); return; } return set.call(this, k, v); };
          S.removeItem = function (k) { if (own(this, k)) return; return rm.call(this, k); };
          post("warp ready");
        })();
        """
    }
    #endif

    /// WebKit 그림 겹침 보정 (2026-11-28, 레조넌스 빔 두 갈래).
    /// 게임이 작은 캔버스 하나에 putImageData 로 그림을 채우고 drawImage 로 붙이는 일을 한 프레임에 여러 번 하면,
    /// Chromium 은 drawImage 하는 순간의 그림을 붙이지만 WebKit 은 프레임 끝에 원본을 읽어 앞서 붙인 자리에도 마지막 그림이 찍힌다.
    /// 캔버스 전체 크기 ImageData 를 (0,0) 에 넣은 캔버스만 기억해 두었다가, 그 캔버스를 drawImage 할 때 이 프레임 전용
    /// 임시 캔버스에 같은 그림을 다시 넣어 그것을 붙인다. 다른 방법으로 그린 캔버스·이미지는 그대로 둔다.
    static let canvasSnapshot = """
    (() => {
      if (window.__bingsuCanvasSnapshot) return; window.__bingsuCanvasSnapshot = true;
      const protos = [window.CanvasRenderingContext2D, window.OffscreenCanvasRenderingContext2D].filter(Boolean).map((C) => C.prototype);
      if (!protos.length) return;
      const lastPut = new WeakMap();   // 캔버스 → [ImageData 사본, dx, dy, (dirty 4개)]
      const MAX_POOL = 48;
      const pool = []; let used = 0, scheduled = false;
      const reset = () => { used = 0; scheduled = false; };
      const make = (w, h) => {
        const c = typeof OffscreenCanvas !== "undefined" ? new OffscreenCanvas(w, h) : Object.assign(document.createElement("canvas"), { width: w, height: h });
        return { c, g: c.getContext("2d") };
      };
      const take = (w, h) => {
        if (!scheduled) { scheduled = true; requestAnimationFrame(reset); }   // 일시정지 중엔 미뤄지지만 풀은 MAX_POOL 에서 돌아 쓴다
        const i = used++ % MAX_POOL;
        let p = pool[i]; if (!p || !p.g) p = pool[i] = make(w, h);
        if (p.c.width !== w || p.c.height !== h) { p.c.width = w; p.c.height = h; } else p.g.clearRect(0, 0, w, h);
        return p;
      };
      for (const P of protos) {
        const put = P.putImageData, draw = P.drawImage;
        P.putImageData = function (img, dx, dy) {
          const r = put.apply(this, arguments);
          try {
            const cv = this.canvas;
            if (cv && img && dx === 0 && dy === 0 && img.width === cv.width && img.height === cv.height) {
              const prev = lastPut.get(cv);
              const copy = prev && prev[0].width === img.width && prev[0].height === img.height ? prev[0] : new ImageData(img.width, img.height);
              copy.data.set(img.data);
              const a = Array.prototype.slice.call(arguments); a[0] = copy;
              lastPut.set(cv, a);
            } else if (cv) lastPut.delete(cv);
          } catch (e) {}
          return r;
        };
        for (const k of ["fillRect", "clearRect", "fill", "stroke", "fillText", "strokeText"]) {
          const f = P[k]; if (typeof f !== "function") continue;
          P[k] = function () { try { this.canvas && lastPut.delete(this.canvas); } catch (e) {} return f.apply(this, arguments); };
        }
        P.drawImage = function (src) {
          try {
            this.canvas && lastPut.delete(this.canvas);
            const a = src && lastPut.get(src);
            if (a && arguments.length >= 3) {
              const p = take(a[0].width, a[0].height);
              put.apply(p.g, a);
              const args = Array.prototype.slice.call(arguments); args[0] = p.c;
              return draw.apply(this, args);
            }
          } catch (e) {}
          return draw.apply(this, arguments);
        };
      }
    })();
    """

    /// 전체화면·터치 보정 CSS (웹 게임용)
    static let fullscreenCSS = """
    (() => {
      const s = document.createElement("style");
      // 게임이 안쪽 요소에 user-select 를 다시 켜도 길게 눌러 글자가 잡히지 않게 모든 요소에 건다. 글자 입력 칸은 그대로 둔다
      s.textContent = "html,body{overscroll-behavior:none;-webkit-touch-callout:none;-webkit-user-select:none;user-select:none;-webkit-tap-highlight-color:transparent}"
        + " *:not(input):not(textarea):not([contenteditable]):not([contenteditable] *){-webkit-touch-callout:none!important;-webkit-user-select:none!important;user-select:none!important}";
      (document.head || document.documentElement).appendChild(s);
      let vp = document.querySelector('meta[name=viewport]');
      if (!vp) { vp = document.createElement('meta'); vp.name = 'viewport'; document.head.appendChild(vp); }
      vp.content = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
    })();
    """

    /// 세이브 카드 (빌드 49, Freezer/SaveCard.swift). MV·MZ 가 세이브 파일을 쓰면(`DataManager.saveGame`, 빙수 상태 저장은
    /// `Scoop.mvmzScript` 가 `__bingsuCard` 를 직접) 맵 이름·플레이 시간·파티 캐릭터·캐릭터 그림 한 칸·맵 화면을 "mv" 로 보낸다.
    /// 맵 화면은 메뉴로 넘어갈 때 엔진이 뜨는 `snapForBackground` 직전에 따로 (MV 는 그 사진을 흐리게 하므로) 떠 둔다.
    /// 그림은 엔진이 이미 읽은 것(암호화 풀린 것)을 캔버스로 자른다. 실패해도 게임에는 영향 없게 모두 try
    static let saveCard = #"""
    (function () {
      "use strict";
      let mapSnap = null;
      function post(o) { try { window.webkit.messageHandlers.mv.postMessage(o); } catch (e) {} }
      function canvasOf(b) { try { return b && (b._canvas || b.canvas || b._image) || null; } catch (e) { return null; } }
      function shot(bitmap, side) {
        try {
          const src = canvasOf(bitmap);
          if (!src || !src.width || !src.height) return null;
          const k = Math.min(1, side / Math.max(src.width, src.height));
          const c = document.createElement("canvas");
          c.width = Math.max(1, Math.round(src.width * k)); c.height = Math.max(1, Math.round(src.height * k));
          c.getContext("2d").drawImage(src, 0, 0, c.width, c.height);
          return c.toDataURL("image/jpeg", 0.75);
        } catch (e) { return null; }
      }
      function charImage(name, index) {
        try {
          const b = ImageManager.loadCharacter(name);
          if (!b || !b.isReady() || !b.width) return null;
          const big = ImageManager.isBigCharacter(name);
          const pw = b.width / (big ? 3 : 12), ph = b.height / (big ? 4 : 8);
          const i = big ? 0 : Math.max(0, Math.min(7, index | 0));
          const sx = ((i % 4) * 3 + 1) * pw, sy = Math.floor(i / 4) * 4 * ph;
          const c = document.createElement("canvas");
          c.width = Math.round(pw); c.height = Math.round(ph);
          c.getContext("2d").drawImage(canvasOf(b), sx, sy, pw, ph, 0, 0, pw, ph);
          return c.toDataURL("image/png");
        } catch (e) { return null; }
      }
      function card(name) {
        try {
          let map = "";
          try { map = $gameMap.displayName() || ""; } catch (e) {}
          if (!map) { try { const mi = $dataMapInfos[$gameMap.mapId()]; map = (mi && mi.name) || ""; } catch (e) {} }
          let chars = [];
          try { chars = $gameParty.charactersForSavefile().slice(0, 4).filter(function (c) { return c && c[0]; }); } catch (e) {}
          const o = { op: "card", name: String(name), map: String(map).slice(0, 60), play: 0, chars: chars, charImages: [] };
          try { o.play = $gameSystem.playtime(); } catch (e) {}
          chars.forEach(function (c) { const u = charImage(c[0], c[1]); if (u) o.charImages.push(u); });
          const sc = SceneManager._scene;
          const p = (typeof Scene_Map !== "undefined" && sc instanceof Scene_Map) ? SceneManager.snap() : mapSnap;
          if (p) o.photo = shot(p, 320);
          post(o);
        } catch (e) {}
      }
      window.__bingsuCard = card;
      function install() {
        if (typeof DataManager === "undefined" || typeof SceneManager === "undefined" || typeof StorageManager === "undefined" ||
            typeof DataManager.saveGame !== "function" || typeof Scene_Map === "undefined") return false;
        if (DataManager.__bingsuCard) return true;
        DataManager.__bingsuCard = true;
        const mz = typeof StorageManager.saveObject === "function";
        function fileName(id) {
          if (mz) return DataManager.makeSavename(id) + ".rmmzsave";
          try { const p = String(StorageManager.localFilePath(id)); return p.slice(p.lastIndexOf("/") + 1); } catch (e) { return "file" + id + ".rpgsave"; }
        }
        const snapBg = SceneManager.snapForBackground;
        SceneManager.snapForBackground = function () {
          try {
            if (this._scene instanceof Scene_Map) {
              if (mapSnap && mapSnap.destroy) { try { mapSnap.destroy(); } catch (e) {} }
              mapSnap = this.snap();
            }
          } catch (e) {}
          return snapBg.apply(this, arguments);
        };
        const save = DataManager.saveGame;
        DataManager.saveGame = function (id) {
          const r = save.apply(this, arguments);
          const n = fileName(id);
          if (r && typeof r.then === "function") r.then(function () { card(n); }, function () {});
          else if (r) card(n);
          return r;
        };
        return true;
      }
      if (!install()) {
        let tries = 0;
        const t = setInterval(function () { if (install() || ++tries > 120) clearInterval(t); }, 500);
      }
    })();
    """#

    /// 얼음 단지(`Freezer/IceJar.swift`): save.json 이 담지 않는 **웹 저장소**를 담고 되돌린다.
    /// 담는 것: PREFIX 밖의 localStorage 키 + IndexedDB(스키마와 레코드). 기기 안에서 도는 게임에만 넣는다.
    ///
    /// - 되돌리기는 **비어 있을 때만** 한다: localStorage 는 그 키가 없을 때, IndexedDB 는 그 store 가 비었을 때.
    ///   게임이 이미 쓰고 있는 저장을 덮지 않게 (파일이 더 새것이어도 마찬가지 — 덮어쓰기는 백업 되돌리기로만).
    /// - 담기는 화면을 떠날 때와 60초마다. JSON 으로 만들 수 없는 값(Blob·File 등)은 버린다.
    /// - `restore` 는 `IceJar.load` 가 준 JSON 글자 (`{at, local, idb}`) 또는 nil
    static func webStore(restore: String?, keyPrefix: String) -> String {
        """
        (() => {
          const PREFIX = \(jsString(keyPrefix));
          const MARK = \(jsString(Freezer.markerKey));
          const WEBMARK = \(jsString(IceJar.markerKey));
          const WEB = \(restore ?? "null");
          const CAP = 12 * 1024 * 1024;   // 이보다 크면 보내지 않는다 (앱 쪽 상한은 16MB)
          const post = (name, body) => { try { window.webkit.messageHandlers[name].postMessage(body); } catch (e) {} };
          const mine = (k) => k.startsWith(PREFIX) || k === MARK || k === WEBMARK;

          // ── JSON 으로 담고 되살리기 (Date·이진 데이터만 따로 표시, 나머지는 그대로)
          const b64 = (buf) => { let s = ""; const a = new Uint8Array(buf); for (let i = 0; i < a.length; i++) s += String.fromCharCode(a[i]); return btoa(s); };
          const unb64 = (s) => { const t = atob(s); const a = new Uint8Array(t.length); for (let i = 0; i < t.length; i++) a[i] = t.charCodeAt(i); return a; };
          const pack = (v, depth) => {
            if (depth > 8) return undefined;
            if (v === null || typeof v === "string" || typeof v === "boolean") return v;
            if (typeof v === "number") return Number.isFinite(v) ? v : undefined;
            if (v instanceof Date) return { __bingsu: "date", v: v.getTime() };
            if (v instanceof ArrayBuffer) return { __bingsu: "buf", v: b64(v) };
            if (ArrayBuffer.isView(v) && !(v instanceof DataView)) return { __bingsu: "bytes", t: v.constructor.name, v: b64(v.buffer.slice(v.byteOffset, v.byteOffset + v.byteLength)) };
            if (Array.isArray(v)) { const out = []; for (const x of v) { const p = pack(x, depth + 1); if (p === undefined) return undefined; out.push(p); } return out; }
            if (typeof v === "object") {
              if (v.constructor && v.constructor !== Object) return undefined;   // Blob·File·Map·Set 등은 담지 않는다
              const out = {};
              for (const k of Object.keys(v)) { const p = pack(v[k], depth + 1); if (p === undefined) return undefined; out[k] = p; }
              return out;
            }
            return undefined;
          };
          const unpack = (v) => {
            if (v === null || typeof v !== "object") return v;
            if (Array.isArray(v)) return v.map(unpack);
            if (v.__bingsu === "date") return new Date(v.v);
            if (v.__bingsu === "buf") return unb64(v.v).buffer;
            if (v.__bingsu === "bytes") { const a = unb64(v.v); const C = self[v.t]; return C ? new C(a.buffer) : a; }
            const out = {};
            for (const k of Object.keys(v)) out[k] = unpack(v[k]);
            return out;
          };

          // ── 되돌리기: 비어 있는 자리에만
          const restoreLocal = (data) => {
            let put = 0;
            try {
              for (const [k, v] of Object.entries(data || {})) {
                if (mine(k) || localStorage.getItem(k) !== null) continue;
                localStorage.setItem(k, v); put++;
              }
            } catch (e) {}
            return put;
          };
          const restoreDB = (d) => new Promise((done) => {
            let req;
            try { req = indexedDB.open(d.name, d.version || 1); } catch (e) { return done(); }
            req.onupgradeneeded = () => {
              const db = req.result;
              for (const s of d.stores || []) {
                if (db.objectStoreNames.contains(s.name)) continue;
                try {
                  const os = db.createObjectStore(s.name, { keyPath: s.keyPath ?? null, autoIncrement: !!s.autoIncrement });
                  for (const ix of s.indexes || []) { try { os.createIndex(ix.name, ix.keyPath, { unique: !!ix.unique, multiEntry: !!ix.multiEntry }); } catch (e) {} }
                } catch (e) {}
              }
            };
            req.onerror = () => done();
            req.onblocked = () => done();
            req.onsuccess = () => {
              const db = req.result;
              const names = (d.stores || []).map(s => s.name).filter(n => db.objectStoreNames.contains(n));
              if (!names.length) { db.close(); return done(); }
              let tx;
              try { tx = db.transaction(names, "readwrite"); } catch (e) { db.close(); return done(); }
              tx.oncomplete = () => { db.close(); done(); };
              tx.onerror = () => { db.close(); done(); };
              tx.onabort = () => { db.close(); done(); };
              for (const s of d.stores || []) {
                if (!db.objectStoreNames.contains(s.name)) continue;
                const os = tx.objectStore(s.name);
                const n = os.count();
                n.onsuccess = () => {
                  if (n.result) return;   // 이미 들어 있으면 건드리지 않는다
                  for (const r of s.rows || []) {
                    try { os.keyPath ? os.put(unpack(r.v)) : os.put(unpack(r.v), unpack(r.k)); } catch (e) {}
                  }
                };
              }
            };
          });

          // ── 담기
          const snapLocal = () => {
            const out = {};
            try { for (const k of Object.keys(localStorage)) if (!mine(k)) out[k] = localStorage.getItem(k); } catch (e) {}
            return out;
          };
          const snapDB = (info) => new Promise((done) => {
            let req;
            try { req = indexedDB.open(info.name); } catch (e) { return done(null); }
            req.onerror = () => done(null);
            req.onblocked = () => done(null);
            req.onsuccess = () => {
              const db = req.result;
              const names = Array.from(db.objectStoreNames);
              if (!names.length) { db.close(); return done(null); }
              let tx;
              try { tx = db.transaction(names, "readonly"); } catch (e) { db.close(); return done(null); }
              const stores = [];
              tx.oncomplete = () => { db.close(); done({ name: db.name, version: db.version, stores }); };
              tx.onerror = () => { db.close(); done(null); };
              tx.onabort = () => { db.close(); done(null); };
              for (const n of names) {
                const os = tx.objectStore(n);
                const meta = { name: n, keyPath: os.keyPath, autoIncrement: !!os.autoIncrement, indexes: [], rows: [] };
                for (const i of Array.from(os.indexNames)) {
                  try { const x = os.index(i); meta.indexes.push({ name: i, keyPath: x.keyPath, unique: !!x.unique, multiEntry: !!x.multiEntry }); } catch (e) {}
                }
                stores.push(meta);
                const gv = os.getAll(), gk = os.getAllKeys();
                let vals = null, keys = null;
                const join = () => {
                  if (!vals || !keys) return;
                  for (let i = 0; i < vals.length; i++) {
                    const v = pack(vals[i], 0);
                    if (v === undefined) continue;             // 담을 수 없는 값은 건너뛴다
                    if (os.keyPath) { meta.rows.push({ v }); continue; }
                    const k = pack(keys[i], 0);
                    if (k === undefined) continue;
                    meta.rows.push({ k, v });
                  }
                };
                gv.onsuccess = () => { vals = gv.result || []; join(); };
                gk.onsuccess = () => { keys = gk.result || []; join(); };
              }
            };
          });
          const snapAll = async () => {
            let list = [];
            try { if (indexedDB.databases) list = (await indexedDB.databases()) || []; } catch (e) {}
            const out = [];
            for (const info of list) {
              if (!info || !info.name) continue;
              const d = await snapDB(info);
              if (d && d.stores.length) out.push(d);
            }
            return out;
          };

          let busy = false, lastJSON = "";
          const flush = async () => {
            if (busy) return;
            busy = true;
            try {
              const local = snapLocal();
              const idb = await snapAll();
              if (!Object.keys(local).length && !idb.length) return;
              const body = { at: Date.now(), local, idb };
              const j = JSON.stringify({ local, idb });
              if (j === lastJSON) return;
              if (j.length > CAP) { console.warn("[bingsu] 웹 저장소가 너무 커서 백업하지 않았어요"); return; }
              lastJSON = j;
              post("webstore", body);
            } catch (e) {} finally { busy = false; }
          };

          (async () => {
            if (WEB && localStorage.getItem(WEBMARK) !== String(WEB.at)) {
              const put = restoreLocal(WEB.local);
              for (const d of WEB.idb || []) { try { await restoreDB(d); } catch (e) {} }
              try { localStorage.setItem(WEBMARK, String(WEB.at)); } catch (e) {}
              if (put) console.log("[bingsu] 웹 저장소 되돌림");
            }
            setInterval(flush, 60000);
            document.addEventListener("visibilitychange", () => { if (document.hidden) flush(); });
            window.addEventListener("pagehide", flush);
          })();
        })();
        """
    }

    private static func jsString(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [s])
        let arr = String(data: data, encoding: .utf8)!
        return String(arr.dropFirst().dropLast())
    }
}
