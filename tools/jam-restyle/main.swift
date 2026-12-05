import Foundation

// 앱의 말투 고치기(`JamKorean` · `JamTone`)가 실험 코드와 **같은 결과**를 내는지 맥에서 맞춰 본다.
// 실험 자료(게임 대사)는 저장소에 없다 — 자료 폴더를 인자로 준다 (docs/translate/lab/2026-12-03-llm/data).
//
//   sh tools/jam-restyle/run.sh <실험 data 폴더>
//
// 보는 것 넷:
//   1. 본보기 (JamKoreanCases)
//   2. 한국어 고치기 — restyled.json 의 줄마다 (원문 · 번역 · 종류 · 듣는 사람) → 고친 글이 같은가
//   3. 화자 · 듣는 사람 · 종류 — 맵 파일에서 다시 뽑아 speakers.json · scores2.json 과 같은가
//   4. 통째로 — 맵 파일 → 줄마다 할 일 → 사전의 번역을 고친 것이 restyled.json 과 같은가, 얼마나 걸리나

/// 앱에서는 `RGSSProbe` 가 글자 인코딩을 가려 준다. 여기서는 UTF-8 로만 읽는다
enum RGSSProbe {
    static func decodeText(_ d: Data) -> String? { String(decoding: d, as: UTF8.self) }
}

let args = CommandLine.arguments
guard args.count >= 3 else { print("쓰는 법: jam-restyle <실험 data 폴더> <tone-en.json>"); exit(2) }
let dir = URL(fileURLWithPath: args[1], isDirectory: true)
func json(_ name: String) -> Any {
    guard let d = try? Data(contentsOf: dir.appendingPathComponent(name)), let j = try? JSONSerialization.jsonObject(with: d) else {
        print("못 읽음: \(name)"); exit(2)
    }
    return j
}
var failed = false

// 1
let bad = JamKoreanCases.failures()
bad.prefix(20).forEach { print("  틀림", $0) }
print("1. 본보기 \(JamKoreanCases.count - bad.count) / \(JamKoreanCases.count)")
if !bad.isEmpty { failed = true }

// 2
let rows = json("restyled.json") as? [[String: String]] ?? []
var same = 0, shown = 0
for r in rows {
    guard let src = r["src"], let old = r["old"], let want = r["new"], let kind = r["kind"], let to = r["to"] else { continue }
    let act = JamTone.act(kind: kind, line: .init(source: src, toPlayer: to == "주인공"))
    let got = JamTone.apply(act, source: src, to: old)
    if got == want { same += 1 } else if shown < 15 {
        shown += 1
        print("  다름 [\(kind)/\(to)] \(old)\n     실험: \(want)\n     앱  : \(got)")
    }
}
print("2. 한국어 고치기 \(same) / \(rows.count) 줄이 같다")
if same != rows.count { failed = true }

// 3
guard let cueData = try? Data(contentsOf: URL(fileURLWithPath: args[2])), let cues = JamTone.Cues(cueData) else { print("낱말 표를 못 읽음"); exit(2) }
let dict = json("../data/xenoverse-ex.json") as? [String: Any] ?? [:]
let chunks = dict["chunks"] as? [String: [String: Any]] ?? [:], lines = dict["lines"] as? [String: [String: Any]] ?? [:]
func translated(_ k: String) -> String? {
    if let t = chunks[k]?["t"] as? [String] { return t.joined(separator: "\n") }
    return lines[k]?["t"] as? String
}
let began = Date()
let people = JamTone.speakers(inDataFolder: dir.appendingPathComponent("maps")) { k in
    guard let t = translated(k) else { return false }
    return t != k
}
let took = Date().timeIntervalSince(began)
let lab = (json("speakers.json") as? [[String: Any]] ?? []).filter { $0["by"] as? String == "초상화" }
let scores = json("scores2.json") as? [String: [String: Any]] ?? [:]
var labLines: [String: [String: Bool]] = [:]
for w in lab {
    guard let k = w["key"] as? String else { continue }
    var m: [String: Bool] = [:]
    for l in w["lines"] as? [[String: Any]] ?? [] { if let s = l["src"] as? String { m[s] = (l["to"] as? String) == "주인공" } }
    labLines[k] = m
}
var okPeople = 0, okKinds = 0, lineSame = 0, lineAll = 0, shown3 = 0
for w in people {
    let mine = Dictionary(w.lines.map { ($0.source, $0.toPlayer) }, uniquingKeysWith: { a, _ in a })
    if let theirs = labLines[w.key], theirs == mine { okPeople += 1 }
    else if shown3 < 8 { shown3 += 1; print("  화자 다름: \(w.key) — 앱 \(mine.count)줄 · 실험 \(labLines[w.key]?.count ?? -1)줄") }
    if let theirs = labLines[w.key] { for (s, t) in mine { lineAll += 1; if theirs[s] == t { lineSame += 1 } } }
    let j = JamTone.judge(w.lines.map(\.source), sprite: w.sprite, cues: cues)
    let v = scores[w.key]?["verdict"] as? String, k = scores[w.key]?["kind"] as? String
    let mineV = j.verdict == .notAPerson ? "not_a_person" : j.verdict.rawValue
    if v == mineV, (k ?? "모름") == j.kind || mineV == "not_a_person" { okKinds += 1 }
    else if shown3 < 16 { shown3 += 1; print("  종류 다름: \(w.key) — 앱 \(mineV)/\(j.kind) · 실험 \(v ?? "-")/\(k ?? "-")") }
}
print("3. 화자 \(people.count)명 (실험 \(lab.count)명) · 대사와 듣는 사람이 같은 화자 \(okPeople) · 듣는 사람이 같은 줄 \(lineSame)/\(lineAll) · 판정과 종류가 같은 화자 \(okKinds)")
if people.count != lab.count || okPeople != people.count || okKinds != people.count { failed = true }
print(String(format: "   맵 읽기 %.1f초", took))

// 4
let plan = JamTone.plan(people, cues: cues)
var want: [String: Set<String>] = [:]
for r in rows { if let s = r["src"], let n = r["new"] { want[s, default: []].insert(n) } }
var e2e = 0, e2eAll = 0, clash = 0, shown4 = 0
for (k, act) in plan.acts {
    guard let t = translated(k), let w = want[k] else { continue }
    e2eAll += 1
    let got = JamTone.apply(act, source: k, to: t)
    if w.contains(got) { e2e += 1 }
    else if w.count > 1 || act == .keep { clash += 1 }
    else if shown4 < 10 { shown4 += 1; print("  다름 \(act): \(t)\n     실험: \(w.first ?? "")\n     앱  : \(got)") }
}
print("4. 통째로 \(e2e) / \(e2eAll) 줄이 같다 · 말투가 다른 사람들이 같은 글을 말해 그대로 둔 줄 \(clash) (계획의 부딪힘 \(plan.clashes))")
print("   화자 \(plan.speakers)명 · 종류 \(plan.kinds.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: " · "))")
if e2e + clash != e2eAll { failed = true }

// 앱은 번역이 없는 줄도 본다 (게임을 켤 때는 사전이 덜 찼을 수 있다) — 그때의 숫자
let began2 = Date()
let all = JamTone.speakers(inDataFolder: dir.appendingPathComponent("maps"))
let planAll = JamTone.plan(all, cues: cues)
print(String(format: "앱에서처럼 (모든 줄): 화자 %d명 · 줄 %d · 부딪힘 %d · %.1f초", planAll.speakers, planAll.acts.count, planAll.clashes, Date().timeIntervalSince(began2)))
var moved = 0
for (k, a) in plan.acts where planAll.acts[k] != a { moved += 1 }
print("   실험과 할 일이 달라지는 줄 \(moved) / \(plan.acts.count)")
// 5 (있을 때만): 칸마다의 원문 · 번역(slots.json — [{k, slots, t}])으로 화자 없는 글을 한다체로 바꿔 본다
if args.count >= 4, let d = try? Data(contentsOf: URL(fileURLWithPath: args[3])),
   let slots = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
    var bySlot: [String: [(String, String)]] = [:]
    for r in slots {
        guard let k = r["k"] as? String, let t = r["t"] as? String, !t.isEmpty else { continue }
        for s in r["slots"] as? [String] ?? [] { bySlot[s, default: []].append((k, t)) }
    }
    var changed: [(String, String, String)] = [], speech: [String] = [], left = 0, lines = 0
    for (s, rows) in bySlot {
        if s == "map" {
            for (k, t) in rows where JamTone.isAside(k) { lines += 1; let n = JamTone.narrate(source: k, t); if n != t { changed.append((s, t, n)) } }
            continue
        }
        guard JamTone.isNarration(rows.map(\.0)) else { speech.append(s); continue }
        for (k, t) in rows {
            lines += 1
            let n = JamTone.narrate(source: k, t)
            if n != t { changed.append((s, t, n)) }
            left += JamKorean.endings(n).filter { $0 != .other }.count
        }
    }
    print("5. 화자 없는 글 \(lines)줄 가운데 \(changed.count)줄을 한다체로 · 말하는 칸으로 본 것 \(speech.sorted()) · 남은 높임 끝 \(left)")
    var g = SystemRandomNumberGenerator()
    for (s, t, n) in changed.shuffled(using: &g).prefix(Int(args.count >= 5 ? args[4] : "40") ?? 40) {
        print("  [\(s)] \(t.replacingOccurrences(of: "\n", with: "⏎"))\n      → \(n.replacingOccurrences(of: "\n", with: "⏎"))")
    }
}
exit(failed ? 1 : 0)
