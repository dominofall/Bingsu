import AVFoundation
import WebKit

/// 긴 곡 빙수가 틀기 (빌드 64 메모리, 디버그 시험 — docs/memory/SOUND-LAYER.md).
/// 레조넌스는 배경음악을 Web Audio 로 통째로 풀어 웹 프로세스에 곡마다 30~40MB 를 쥔다(곡 두 개까지).
/// 페이지 스크립트(`BowlScripts.musicHand`)가 큰 ogg 를 푸는 대신 여기로 넘기고, 게임에는 길이만 맞춘 작은 소리를 준다.
/// 여기서는 stb_vorbis 로 풀어 흘려 틀고(반복 구간은 표본 단위), 음량은 게임이 건 예약(페이드)을 그대로 받아 같은 시각에 따라 한다.
/// 앱 소리 규칙(`BingsuApp.configureAudioSession`)을 그대로 따르므로 "다른 앱 소리와 함께 듣기"·PiP 도 지금과 같다.
///
/// 지연 줄이기 (2026-12-07):
/// - 곡 첫머리 0.25초를 prepare 때 미리 풀어 두어 재생 신호가 오면 바로 튼다
/// - 페이지 소리 시계(ctx.currentTime)와 여기 시계의 차이를 신호마다 재어 가장 작은 값을 쓴다 → 예약 시작·페이드를 같은 시각에
/// - 게임의 음량 예약(setValueAtTime·램프·setTarget·취소)을 받아 여기서 계산한다. 50ms 신호는 예약 없는 값과 보정용
/// - 빙수 일시정지·배경은 페이지를 거치지 않고 바로 멈춘다(`holdNote`), 게임의 suspend/resume 도 그 순간 알린다
/// - 페이지 소식이 2초 끊길 때만 멈춘다 (배틀 진입처럼 페이지가 잠깐 굳어도 음악은 계속)
@MainActor
final class BowlMusic: NSObject, WKScriptMessageHandlerWithReply {
    /// 빙수가 게임 소리를 붙잡거나 놓을 때 (BowlContainerView.setWebAudioHeld). userInfo["held"]: Bool
    static let holdNote = Notification.Name("bingsu.music.hold")
    /// 소리만 끄기(이어폰이 빠짐). 곡은 게임과 맞춰 계속 흐르고 음량만 0. userInfo["muted"]: Bool
    static let muteNote = Notification.Name("bingsu.music.mute")

    private let resolve: (URL) -> URL?
    weak var webView: WKWebView?
    private let engine = AVAudioEngine()
    private var voices: [Int: MusicVoice] = [:]
    private var lines: [Int: ParamLine] = [:]
    private var heads: [String: AVAudioPCMBuffer] = [:]
    private var headOrder: [String] = []
    /// 페이지가 마지막으로 소식을 보낸 때. 소식이 끊기면(새로고침·치움) 소리를 멈춘다
    private var lastTick = Date.distantPast
    private var silentHold = false
    private var userHold = false
    private var muted = false
    private var ctxRunning = true
    /// 여기 시계(초) − 페이지 소리 시계. 최근 신호들 중 가장 작은 값 (메시지가 늦게 올수록 커지므로)
    private var clockSamples: [(at: Double, off: Double)] = []
    private var clockOffset: Double?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private static let silentLimit = 2.0
    private static let headSec = 0.25

    init(resolve: @escaping (URL) -> URL?) {
        self.resolve = resolve
        super.init()
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setUserHold(true, "background") }
        })
        observers.append(nc.addObserver(forName: Self.holdNote, object: nil, queue: .main) { [weak self] n in
            let held = n.userInfo?["held"] as? Bool ?? false
            MainActor.assumeIsolated { self?.setUserHold(held, "bingsu") }
        })
        observers.append(nc.addObserver(forName: Self.muteNote, object: nil, queue: .main) { [weak self] n in
            let m = n.userInfo?["muted"] as? Bool ?? false
            MainActor.assumeIsolated { self?.muted = m }   // step() 이 30ms 에 걸쳐 줄이고 키운다
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartEngine("config change") }
        })
    }

    static func hostNow() -> Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    /// 페이지 소리 시계로 본 지금 (모르면 nil)
    private var rowsCt: Double?
    private var fadeK: Float = 1
    private static let fadeStep: Float = 0.005 / 0.03

    private func ctxNow() -> Double? { clockOffset.map { Self.hostNow() - $0 } }

    private func noteClock(_ ct: Double?) {
        guard let ct, ct > 0, ctxRunning else { return }
        let h = Self.hostNow()
        clockSamples.append((h, h - ct))
        clockSamples.removeAll { h - $0.at > 3 }
        clockOffset = clockSamples.map(\.off).min()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let b = message.body as? [String: Any], let op = b["op"] as? String else { replyHandler(nil, nil); return }
        switch op {
        case "prepare": prepare(b["url"] as? String, reply: replyHandler); return
        case "play": play(b)
        case "stop": if let id = b["v"] as? Int { stop(id, ctxWhen: b["when"] as? Double, delay: b["delay"] as? Double ?? 0) }
        case "tick": noteClock(b["ct"] as? Double); rowsCt = b["ct"] as? Double; tick(b["v"] as? [[Any]] ?? [])
        case "auto": auto(b)
        case "state": setCtxRunning((b["run"] as? Int ?? 1) == 1)
        default: break
        }
        replyHandler(nil, nil)
    }

    // MARK: 곡 준비 · 재생 · 멈춤

    /// 곡 정보를 읽어 주고(표본율·채널·길이), 첫머리 0.25초를 미리 풀어 둔다
    private func prepare(_ s: String?, reply: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let s, let url = URL(string: s), let file = resolve(url) else { reply(nil, "not found"); return }
        let path = file.path
        // 첫 곡 시작이 기기에서 220ms 걸렸다(엔진 켜기) — 곡을 준비할 때 미리 켜 둔다
        // 빈 엔진은 켜면 예외로 앱이 죽는다 — 믹서를 불러 출력까지 이어 둔 다음에 켠다
        if !engine.isRunning { _ = engine.mainMixerNode; do { try engine.start() } catch { NSLog("[Music] engine warm failed: \(error.localizedDescription)") } }
        DispatchQueue.global(qos: .userInitiated).async {
            var err: Int32 = 0
            var out: [String: Int]? = nil
            var head: AVAudioPCMBuffer? = nil
            if let v = stb_vorbis_open_filename(path, &err, nil) {
                let info = stb_vorbis_get_info(v)
                out = ["sr": Int(info.sample_rate), "ch": Int(info.channels), "frames": Int(stb_vorbis_stream_length_in_samples(v))]
                head = MusicVoice.decode(v, channels: Int(info.channels), sampleRate: Double(info.sample_rate), seconds: Self.headSec)
                stb_vorbis_close(v)
            }
            let result = out, firstBit = head
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let firstBit { self.keepHead(path, firstBit) }
                    if let result { reply(result, nil) } else { reply(nil, "vorbis \(err)") }
                }
            }
        }
    }

    private func keepHead(_ path: String, _ b: AVAudioPCMBuffer) {
        heads[path] = b
        headOrder.removeAll { $0 == path }; headOrder.append(path)
        while headOrder.count > 6 { heads[headOrder.removeFirst()] = nil }
    }

    private func play(_ b: [String: Any]) {
        guard let id = b["v"] as? Int, let s = b["url"] as? String, let url = URL(string: s), let file = resolve(url) else { return }
        let t0 = Self.hostNow()
        if voices.isEmpty { lastTick = Date() }   // 곡이 없던 동안은 페이지가 소식을 안 보낸다 — 끊김으로 보지 않는다
        stop(id, ctxWhen: nil, delay: 0)
        noteClock(b["ct"] as? Double)
        guard let v = MusicVoice(id: id, path: file.path, offset: b["offset"] as? Double ?? 0, loop: b["loop"] as? Bool ?? false,
                                 loopStart: b["ls"] as? Double ?? 0, loopEnd: b["le"] as? Double ?? 0, head: heads[file.path]) else {
            NSLog("[Music] open failed \(file.lastPathComponent)"); return
        }
        engine.attach(v.player); engine.attach(v.varispeed); engine.attach(v.eq)
        engine.connect(v.player, to: v.varispeed, format: v.format)
        engine.connect(v.varispeed, to: v.eq, format: v.format)
        engine.connect(v.eq, to: engine.mainMixerNode, format: v.format)
        v.params = (b["path"] as? [[Any]] ?? []).compactMap { r in (r.first as? Int).map { ($0, (r.count > 1 ? r[1] as? Double : nil) ?? 1) } }
        v.measured = Float(b["g"] as? Double ?? 0)
        apply(v, cutoff: b["cut"] as? Double, pan: b["pan"] as? Double, rate: b["rate"] as? Double)
        v.player.volume = held || muted ? 0 : gain(of: v) * fadeK
        v.onEnded = { [weak self] in MainActor.assumeIsolated { self?.ended(id) } }
        voices[id] = v
        if !engine.isRunning { do { try engine.start() } catch { NSLog("[Music] engine start failed: \(error.localizedDescription)") } }
        // 시작 시각: 페이지 시계를 알면 게임이 정한 시각(when)에, 모르면 받은 지연만큼 뒤에
        var delay = max(0, b["delay"] as? Double ?? 0)
        if let when = b["when"] as? Double, when > 0, let off = clockOffset { delay = max(0, when + off - Self.hostNow()) }
        let go: @MainActor () -> Void = { [weak self] in
            guard let self, self.voices[id] === v, !self.held, self.ctxRunning else { return }
            v.start(after: delay)
            NSLog("[Music] play #\(id) \(file.lastPathComponent) head=\(v.usedHead) ready=\(String(format: "%.1f", (Self.hostNow() - t0) * 1000))ms delay=\(String(format: "%.0f", delay * 1000))ms loop=\(v.loopInfo)")
        }
        if v.usedHead { v.scheduleHeadAndFill(); go() } else { v.primeFirst { MainActor.assumeIsolated { go() } } }
        startTimer()
    }

    private func stop(_ id: Int, ctxWhen: Double?, delay: Double) {
        var wait = delay
        if let w = ctxWhen, w > 0, let off = clockOffset { wait = w + off - Self.hostNow() }
        if wait > 0.005 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.stop(id, ctxWhen: nil, delay: 0) }
            return
        }
        guard let v = voices.removeValue(forKey: id) else { return }
        #if DEBUG
        NSLog("[Music] stop #\(id) gainErr max=\(String(format: "%.4f", v.errMax)) mean=\(String(format: "%.4f", v.errN > 0 ? v.errSum / Float(v.errN) : 0)) n=\(v.errN) over1%=\(v.errBig) lines=\(v.params.filter { lines[$0.0] != nil }.count)/\(v.params.count)")
        #endif
        v.stop()
        engine.detach(v.player); engine.detach(v.varispeed); engine.detach(v.eq)
        if voices.isEmpty { timer?.invalidate(); timer = nil }
    }

    /// 반복이 아닌 곡이 끝났다 → 페이지의 재생 노드를 끝내 게임이 onended 를 받게 한다
    private func ended(_ id: Int) {
        guard voices[id] != nil else { return }
        stop(id, ctxWhen: nil, delay: 0)
        webView?.evaluateJavaScript("window.__bingsuMusic && __bingsuMusic.ended(\(id))", completionHandler: nil)
    }

    // MARK: 음량

    /// 게임이 건 음량 예약 하나 이상. reset 이면 그 파라미터의 기록을 새로 받는다
    private func auto(_ b: [String: Any]) {
        guard let p = b["p"] as? Int else { return }
        let line = lines[p] ?? ParamLine()
        if b["reset"] as? Bool == true { line.events.removeAll() }
        for e in b["e"] as? [[Any]] ?? [] {
            guard e.count >= 4, let k = e[0] as? String, let t = e[1] as? Double else { continue }
            line.add(ParamLine.Event(kind: k, t: t, v: e[2] as? Double ?? 0, tc: e[3] as? Double ?? 0))
        }
        lines[p] = line
    }

    /// 지금 이 곡에 걸린 음량: 지나는 Gain 들의 값을 곱한다. 예약이 있으면 여기서 계산, 없으면 마지막 신호 값
    private func gain(of v: MusicVoice, at at: Double? = nil) -> Float {
        guard !v.params.isEmpty else { return v.measured }
        let now = at ?? ctxNow()
        var g = 1.0
        for (p, last) in v.params {
            if let now, let line = lines[p], let x = line.value(at: now) { g *= x } else { g *= last }
        }
        return Float(max(0, g))
    }

    /// [id, 음량, 저역 차단 Hz, 좌우, 속도, 돌고 있나(1/0), [[파라미터 id, 값]...]]
    private func tick(_ rows: [[Any]]) {
        lastTick = Date()
        if silentHold { silentHold = false; NSLog("[Music] page ticking again"); resumeAll() }
        if !voices.isEmpty, !engine.isRunning { restartEngine("not running") }
        for r in rows {
            guard r.count >= 6, let id = r[0] as? Int, let v = voices[id] else { continue }
            v.measured = Float((r[1] as? Double) ?? 0)
            #if DEBUG
            // 맞춤 검사: 페이지가 잰 그 순간(ct)의 값을 빙수 계산과 비교
            if let ct = (rowsCt), ctxRunning {
                let mine = gain(of: v, at: ct), e = abs(mine - v.measured)
                v.noteErr(e)
                if e > 0.01 {
                    let ps = v.params.map { p in "\(p.0):\(p.1)→\(lines[p.0]?.value(at: ct).map { String(format: "%.3f", $0) } ?? "-") [\(lines[p.0]?.events.suffix(3).map { "\($0.kind)@\(String(format: "%.2f", $0.t))=\($0.v)" }.joined(separator: ",") ?? "")]" }
                    NSLog("[Music] gain off #\(v.id) ct=\(String(format: "%.3f", ct)) page=\(v.measured) mine=\(mine) \(ps.joined(separator: " "))")
                }
            }
            #endif
            if r.count >= 7, let ps = r[6] as? [[Any]] {
                v.params = ps.compactMap { x in (x.first as? Int).map { ($0, (x.count > 1 ? x[1] as? Double : nil) ?? 1) } }
            }
            apply(v, cutoff: r[2] as? Double, pan: r[3] as? Double, rate: r[4] as? Double)
            v.ctxRun = (r[5] as? Int ?? 0) == 1
        }
        let anyRun = rows.contains { ($0.count >= 6 ? $0[5] as? Int : nil) == 1 }
        if !rows.isEmpty, anyRun != ctxRunning { setCtxRunning(anyRun) }
    }

    private func apply(_ v: MusicVoice, cutoff: Double?, pan: Double?, rate: Double?) {
        if let c = cutoff {
            let band = v.eq.bands[0]
            if c >= 18000 { if !band.bypass { band.bypass = true } } else { band.bypass = false; band.frequency = Float(max(20, c)) }
        }
        if let p = pan { v.player.pan = Float(max(-1, min(1, p))) }
        if let r = rate, r > 0 {
            let k = Float(max(0.25, min(4, r)))
            if abs(v.varispeed.rate - k) > 0.0005 { v.varispeed.rate = k }
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.005, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 5ms 마다 음량을 맞춘다. 페이지 소식이 2초 끊기면 멈춘다
    private func step() {
        if !silentHold, !voices.isEmpty, Date().timeIntervalSince(lastTick) > Self.silentLimit {
            silentHold = true; NSLog("[Music] hold (page silent)"); pauseAll()
        }
        // 멈춤 · 재개는 30ms 에 걸쳐 줄이고 키운다 — 한 번에 0 으로 떨어뜨리면 "틱" 깨진다
        let goal: Float = held || muted ? 0 : 1
        if fadeK != goal { fadeK = goal > fadeK ? min(goal, fadeK + Self.fadeStep) : max(goal, fadeK - Self.fadeStep) }
        for v in voices.values {
            let t: Float = gain(of: v) * fadeK
            if v.player.volume != t { v.player.volume = t }
            if held, fadeK == 0, v.player.isPlaying { v.player.pause() }
        }
    }

    // MARK: 멈춤 · 재개

    private var held: Bool { userHold || silentHold || !ctxRunning }

    private func setUserHold(_ h: Bool, _ why: String) {
        guard userHold != h else { return }
        userHold = h
        NSLog("[Music] \(h ? "hold" : "release") (\(why))")
        if h { pauseAll() } else { resumeAll() }
    }

    private func setCtxRunning(_ r: Bool) {
        guard ctxRunning != r else { return }
        ctxRunning = r
        // 페이지 시계가 멈췄다 다시 가면 차이가 바뀐다 → 새로 잰다
        clockSamples.removeAll(); clockOffset = nil
        if r { resumeAll() } else { pauseAll() }
    }

    /// 실제 멈춤은 step() 이 소리를 0 까지 줄인 다음에 한다
    private func pauseAll() {
        if voices.isEmpty { fadeK = 0 } else { startTimer() }
    }

    private func resumeAll() {
        guard !held else { return }
        if !voices.isEmpty, !engine.isRunning { try? engine.start() }
        for v in voices.values where v.started && !v.player.isPlaying { v.player.volume = 0; v.player.play() }
        if !voices.isEmpty { startTimer() }
    }

    private func restartEngine(_ why: String) {
        guard !voices.isEmpty else { return }
        NSLog("[Music] engine restart (\(why))")
        do { try engine.start() } catch { NSLog("[Music] engine restart failed: \(error.localizedDescription)"); return }
        resumeAll()
    }

    /// 화면을 치울 때: 모든 소리를 멈추고 엔진을 내린다
    func stopAll() {
        for id in Array(voices.keys) { stop(id, ctxWhen: nil, delay: 0) }
        timer?.invalidate(); timer = nil
        engine.stop()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
    }
}

/// Web Audio AudioParam 예약 계산 (setValueAtTime · linear/exponential 램프 · setTargetAtTime · 취소).
/// 시각은 페이지 소리 시계(초)
final class ParamLine {
    struct Event { var kind: String; var t: Double; var v: Double; var tc: Double }
    var events: [Event] = []

    func add(_ e: Event) {
        switch e.kind {
        case "cancel": events.removeAll { $0.t >= e.t }
        case "hold":
            let v = value(at: e.t)
            events.removeAll { $0.t >= e.t }
            if let v { events.append(Event(kind: "set", t: e.t, v: v, tc: 0)) }
        default:
            let i = events.firstIndex { $0.t > e.t } ?? events.count
            events.insert(e, at: i)
        }
        // 오래된 것 정리: 지금보다 한참 전 사건은 마지막 하나만 있으면 된다
        if events.count > 48 { events.removeFirst(events.count - 48) }
    }

    /// 그 시각의 값. 첫 사건 전이면 nil (마지막 신호 값을 쓴다)
    func value(at t: Double) -> Double? {
        guard let first = events.first, first.t <= t else { return nil }
        var v: Double? = nil
        var prevT = first.t
        for (i, e) in events.enumerated() {
            if e.t > t {
                guard let pv = v else { return nil }
                switch e.kind {
                case "lin": return e.t > prevT ? pv + (e.v - pv) * (t - prevT) / (e.t - prevT) : pv
                case "exp": return pv > 0 && e.v > 0 && e.t > prevT ? pv * pow(e.v / pv, (t - prevT) / (e.t - prevT)) : pv
                default: return pv
                }
            }
            switch e.kind {
            case "tgt":
                let start = v ?? e.v
                let next = i + 1 < events.count ? events[i + 1].t : t
                let end = min(t, next)
                v = e.v + (start - e.v) * exp(-(end - e.t) / max(e.tc, 0.0001))
                prevT = end
            default:
                v = e.v; prevT = e.t
            }
        }
        return v
    }
}

/// 곡 하나: 자기 디코더로 0.5초씩 풀어 3조각 앞서 넣는다. 반복 구간에 닿으면 표본 단위로 되감는다
final class MusicVoice: @unchecked Sendable {
    #if DEBUG
    var errMax: Float = 0, errSum: Float = 0, errN = 0, errBig = 0
    func noteErr(_ e: Float) { errMax = max(errMax, e); errSum += e; errN += 1; if e > 0.01 { errBig += 1 } }
    #endif
    let id: Int
    let player = AVAudioPlayerNode()
    let varispeed = AVAudioUnitVarispeed()
    let eq = AVAudioUnitEQ(numberOfBands: 1)
    let format: AVAudioFormat
    // 메인 스레드에서만 쓴다
    var started = false
    var ctxRun = true
    var measured: Float = 0
    var params: [(Int, Double)] = []
    var onEnded: (() -> Void)?
    private(set) var usedHead = false
    private var headBuf: AVAudioPCMBuffer?

    private let q = DispatchQueue(label: "bingsu.music.voice", qos: .userInitiated)
    private let vf: OpaquePointer
    private var total: Int
    private var pos: Int
    private let loop: Bool
    private let loopStart: Int
    private let loopEnd: Int
    private var pending = 0
    private var done = false
    private var stopped = false
    private static let chunkSec = 0.5
    private static let ahead = 3

    var loopInfo: String { loop ? "\(loopStart)..\(loopEnd)/\(total)" : "off" }

    init?(id: Int, path: String, offset: Double, loop: Bool, loopStart ls: Double, loopEnd le: Double, head: AVAudioPCMBuffer?) {
        var err: Int32 = 0
        guard let v = stb_vorbis_open_filename(path, &err, nil) else { return nil }
        let info = stb_vorbis_get_info(v)
        guard info.channels > 0, info.sample_rate > 0,
              let fmt = AVAudioFormat(standardFormatWithSampleRate: Double(info.sample_rate), channels: AVAudioChannelCount(info.channels)) else {
            stb_vorbis_close(v); return nil
        }
        self.id = id; vf = v; format = fmt
        let sr = Double(info.sample_rate)
        total = Int(stb_vorbis_stream_length_in_samples(v))
        // Web Audio 와 같게: 구간이 맞지 않으면 곡 전체를 반복한다
        var a = Int((ls * sr).rounded()), b = Int((le * sr).rounded())
        if !(b > a && b > 0) { a = 0; b = total }
        b = min(b, total); a = max(0, min(a, b - 1))
        self.loop = loop; loopStart = a; loopEnd = b
        var p = max(0, Int((offset * sr).rounded()))
        if loop, p >= b, b > a { p = a + (p - a) % (b - a) }
        pos = min(p, total)
        // 처음부터 트는 곡이면 미리 풀어 둔 첫머리를 바로 넣는다 (반복 끝이 첫머리 안이면 쓰지 않는다)
        if pos == 0, let head, head.format == fmt, Int(head.frameLength) > 0, !loop || Int(head.frameLength) <= loopEnd {
            headBuf = head; pending = 1; usedHead = true
            pos = Int(head.frameLength)
        }
        if pos > 0 { stb_vorbis_seek(v, UInt32(pos)) }
        let band = eq.bands[0]
        band.filterType = .lowPass; band.frequency = 20000; band.bypass = true
    }

    deinit { stb_vorbis_close(vf) }

    /// 첫 조각 하나만 풀어 넣고 알린 뒤 나머지를 푼다
    func primeFirst(_ then: @escaping @Sendable () -> Void) {
        q.async {
            self.fill(max: 1)
            DispatchQueue.main.async(execute: then)
            self.fill()
        }
    }

    /// 엔진에 붙인 뒤 부른다: 미리 풀어 둔 첫머리를 넣고 나머지를 푼다
    func scheduleHeadAndFill() {
        if let h = headBuf {
            headBuf = nil
            player.scheduleBuffer(h, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.chunkPlayed() }
        }
        q.async { self.fill() }
    }

    func start(after delay: Double) {
        started = true
        if delay > 0.003 {
            player.play(at: AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: delay)))
        } else {
            player.play()
        }
    }

    func stop() {
        q.sync { stopped = true }
        player.stop()
    }

    private func chunkPlayed() {
        q.async {
            self.pending -= 1
            if self.stopped { return }
            if self.done, self.pending == 0 { self.finish() } else { self.fill() }
        }
    }

    private func fill(max limit: Int = MusicVoice.ahead) {
        while !stopped, !done, pending < limit {
            guard let buf = decodeChunk() else { done = true; break }
            pending += 1
            player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.chunkPlayed() }
        }
        if done, pending == 0, !stopped { finish() }
    }

    private func finish() {
        let cb = onEnded
        DispatchQueue.main.async { cb?() }
    }

    /// 첫머리 미리 풀기용: 처음부터 seconds 만큼
    static func decode(_ v: OpaquePointer, channels n: Int, sampleRate sr: Double, seconds: Double) -> AVAudioPCMBuffer? {
        guard n > 0, let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: AVAudioChannelCount(n)) else { return nil }
        let cap = Int(seconds * sr)
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(cap)), let ch = buf.floatChannelData else { return nil }
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: n)
        defer { ptrs.deallocate() }
        var filled = 0
        while filled < cap {
            for i in 0..<n { ptrs[i] = ch[i] + filled }
            let got = Int(stb_vorbis_get_samples_float(v, Int32(n), ptrs, Int32(cap - filled)))
            if got <= 0 { break }
            filled += got
        }
        guard filled > 0 else { return nil }
        buf.frameLength = AVAudioFrameCount(filled)
        return buf
    }

    private func decodeChunk() -> AVAudioPCMBuffer? {
        let cap = Int(Self.chunkSec * format.sampleRate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(cap)), let ch = buf.floatChannelData else { return nil }
        let n = Int(format.channelCount)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: n)
        defer { ptrs.deallocate() }
        var filled = 0, rewinds = 0
        while filled < cap {
            let limit = loop ? loopEnd : total
            if pos >= limit {
                guard loop, rewinds < 4 else { break }
                stb_vorbis_seek(vf, UInt32(loopStart)); pos = loopStart; rewinds += 1
                continue
            }
            for i in 0..<n { ptrs[i] = ch[i] + filled }
            let got = Int(stb_vorbis_get_samples_float(vf, Int32(n), ptrs, Int32(min(cap - filled, limit - pos))))
            if got <= 0 {
                // 파일이 예상보다 일찍 끝났다: 그 자리를 끝으로 본다
                total = pos
                if loop { pos = limit; continue }
                break
            }
            filled += got; pos += got
        }
        guard filled > 0 else { return nil }
        buf.frameLength = AVAudioFrameCount(filled)
        return buf
    }
}
