import SwiftUI
import Translation

/// 번역 설정과 번역 목록 (docs/translate/PLAN.md 3.7).
///
/// 왜 이 화면이 1순위인가 — 사람이 읽어 판정해 보니 **뜻이 깨지는 줄이 11~13%** 이고
/// 그 절반은 **한국어가 매끄러워서 틀린 줄 모른다**. 번역 품질을 더 올리는 길은
/// 거의 막혀 있으므로, **틀렸을 때 사람이 고칠 길**이 값이 가장 크다.
///
/// 그래서 이 화면이 하는 일은 셋이다.
/// 1. **원문 병기** — 의심스러우면 원문을 함께 본다
/// 2. **줄 고치기** — 틀린 줄을 직접 고친다. 고친 것은 `by: .user` 라 다시 덮어쓰지 않는다
/// 3. **고유명사 사전**(화면 표기; 전에는 "이름 정하기") — 고유명사·다의어 표기를 한 번 정한다 — 품질을 가장 크게 올리는 자리다
///
/// 화면 문구는 평범한 한국어만 쓴다(PLAN 7장) — "번역", "원문", "낱말".
enum JamUI {
    /// 사람이 읽는 언어 이름. 코드를 박아 두지 않고 시스템에 묻는다
    static func name(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code)
            ?? Locale.current.localizedString(forLanguageCode: code)
            ?? code
    }
}

// MARK: - 이 게임 설정 › 번역 섹션

struct JamSection: View {
    let dish: Dish
    @ObservedObject private var store = DishPrefsStore.shared
    /// 사전 요약 (목록 화면에서 돌아오면 다시 읽는다)
    @State private var summary = ""
    @State private var needsDownload: String?
    /// 미리 번역이 돌고 있으면 그 상태를 칸에 적는다. 몇 시간짜리라 보이지 않으면 멈춘 줄 안다
    @ObservedObject private var prep: JamPrep

    init(dish: Dish) {
        self.dish = dish
        _prep = ObservedObject(wrappedValue: JamPrep.of(dish))
    }

    /// 미리 번역 칸 오른쪽에 적는 말
    private var prepNote: String {
        switch prep.stage {
        case .running(let done, let left): return "\(done.formatted()) / \((done + left).formatted())줄"
        case .stopped(_, let left): return "\(left.formatted())줄 남음"
        case .done: return "끝남"
        case .counting: return "세는 중"
        default: return ""        // 사전 요약은 **번역 목록** 칸이 말한다. 여기서 또 말하면 같은 말이 두 번 나온다
        }
    }

    private var prefs: DishPrefs { store.prefs(for: dish.id) }
    private var jam: JamPrefs { prefs.jam ?? JamPrefs() }

    private func change(_ edit: @escaping (inout JamPrefs) -> Void) {
        store.update(dish.id) {
            var j = $0.jam ?? JamPrefs()
            edit(&j)
            $0.jam = j == JamPrefs() ? nil : j
        }
    }

    var body: some View {
        Section {
            // 아직 만드는 중인 기능이라 테스터가 먼저 알 수 있게 맨 위에 적어 둔다 (빌드 59)
            Label("아직 개발 중인 기능이에요. 잘 안 되는 곳이 있을 수 있어요", systemImage: "hammer")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Toggle(isOn: Binding(get: { jam.on == true },
                                 set: { on in change { $0.on = on ? true : nil } })) {
                Text("번역해서 보여 주기")
                Text("번역해 둔 글을 \(JamTargets.currentTarget.name)로 바꿔 보여 줘요")
            }

            if jam.on == true {
                // 미리 번역이 이 기능의 전부다 — 켜기만 하면 바뀌는 것이 아니라 여기서 한 번 돌려야 한다
                NavigationLink { JamPrepView(dish: dish) } label: {
                    Label {
                        HStack {
                            Text("번역")
                            Spacer()
                            Text(prepNote).foregroundStyle(.secondary).font(.footnote)
                        }
                    } icon: {
                        Image(systemName: "character.book.closed")
                    }
                }

                // 원문 언어 — 판별한 값을 기본으로 두고 직접 고를 수 있다.
                // 짧은 줄에서 판별이 흔들려서 사람이 고치는 길이 반드시 있어야 한다
                Picker(selection: Binding(get: { jam.src ?? "" },
                                          set: { c in change { $0.src = c.isEmpty ? nil : c; $0.srcChosen = c.isEmpty ? nil : true } })) {
                    Text("번역할 때 알아서 가려요").tag("")
                    ForEach(JamLang.translatable, id: \.self) { code in
                        Text(JamUI.name(code)).tag(code)
                    }
                } label: {
                    Text("게임 글의 언어")
                    if jam.src != nil, jam.srcChosen != true { Text("번역하며 빙수가 가린 값이에요") }
                }

                Toggle(isOn: Binding(get: { jam.showOriginal == true },
                                     set: { on in change { $0.showOriginal = on ? true : nil } })) {
                    Text("원문 함께 보기")
                    Text("번역 뒤에 원문을 괄호로 붙여요. 번역이 이상할 때 바로 확인할 수 있어요")
                }

                // 말투 맞추기(4.3)는 **아직 만들지 않았다.** 설정만 있고 하는 일이 없는 스위치는
                // 보여 주지 않는다. 사전의 `cast` 자리와 `JamPrefs.tone` 은 그대로 둔다 — 만들 때 쓴다

                NavigationLink {
                    JamListView(dish: dish)
                } label: {
                    HStack {
                        Text("번역 목록")
                        Spacer()
                        Text(summary).foregroundStyle(.secondary).font(.footnote)
                    }
                }
                NavigationLink { JamWordsView(dish: dish) } label: { Text("고유명사 사전") }
            }
        } header: {
            Text("번역 · 개발 중")
        } footer: {
            if let needsDownload {
                Text("\(needsDownload) 번역 자료가 아직 없어요. 설정 › 일반 › 번역에서 언어를 받아 주세요.")
            } else if jam.on == true {
                Text("**번역**을 한 번 돌려야 글이 바뀌어요. 번역은 기기 안에서 하고 인터넷을 쓰지 않아요. 기계 번역이라 틀릴 수 있고, 뜻이 이상한 줄은 번역 목록에서 고칠 수 있어요.")
            } else {
                Text("한국어가 아닌 게임의 글을 \(JamTargets.currentTarget.name)로 바꿔 보여 줘요. 켠 뒤 번역을 한 번 돌려 두면 게임을 켤 때부터 바뀌어 있어요. 그림 안에 박힌 글자는 바꾸지 못해요.")
            }
        }
        .task(id: jam.on) { await refresh() }
    }

    /// 사전 요약과 언어 자료 상태를 읽는다. 둘 다 화면을 열 때마다 바뀔 수 있다
    private func refresh() async {
        summary = JamShelf.summary(dish.id)
        guard jam.on == true, let src = jam.src else { needsDownload = nil; return }
        if case .supported = await AppleNMT.status(from: src, to: JamTargets.current) {
            needsDownload = JamUI.name(src)
        } else {
            needsDownload = nil
        }
    }
}

// MARK: - 번역 목록

/// 원문과 번역을 나란히 보여 주고 고치게 한다. **공유 단추는 두지 않는다**
/// (사용자 2026-11-29: "제작자가 원하지 않을 수도 있어서").
struct JamListView: View {
    let dish: Dish
    @State private var dict = JamDict()
    @State private var query = ""
    @State private var editing: Row?
    @State private var onlyFixed = false

    /// 목록 한 줄. 줄과 덩어리를 한 가지로 다룬다
    struct Row: Identifiable, Equatable {
        var id: String { key }
        let key: String                 // 원문 (사전 키)
        var translated: String
        var by: JamDict.By
        var uncertain: Double?
        var isChunk: Bool
    }

    private var rows: [Row] {
        var out: [Row] = []
        for (k, v) in dict.lines {
            out.append(Row(key: k, translated: v.t, by: v.by, uncertain: v.c, isChunk: false))
        }
        for (k, v) in dict.chunks {
            out.append(Row(key: k, translated: v.t.joined(separator: "\n"), by: v.by, uncertain: v.c, isChunk: true))
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            out = out.filter { $0.key.localizedCaseInsensitiveContains(q) || $0.translated.localizedCaseInsensitiveContains(q) }
        }
        if onlyFixed { out = out.filter { $0.by == .user } }
        // **확실하지 않은 줄을 먼저** (4.7). 그다음은 원문 차례로 — 같은 순서로 다시 열리게
        return out.sorted { ($0.uncertain ?? 0, $1.key) > ($1.uncertain ?? 0, $0.key) }
    }

    var body: some View {
        List {
            if dict.lines.isEmpty && dict.chunks.isEmpty {
                Section {
                    Text("아직 번역한 글이 없어요")
                    Text("게임을 켜서 글이 나오면 하나씩 번역해 여기에 모아요.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Toggle("내가 고친 것만", isOn: $onlyFixed)
                }
                Section {
                    ForEach(rows) { row in
                        Button { editing = row } label: { line(row) }
                            .buttonStyle(.plain)
                    }
                } footer: {
                    Text("줄을 눌러 고칠 수 있어요. 고친 줄은 다시 번역해도 그대로 남아요.")
                }
            }
        }
        .navigationTitle("번역 목록")
        .searchable(text: $query, prompt: "원문이나 번역으로 찾기")
        .onAppear { dict = JamShelf.load(dish.id) }
        .sheet(item: $editing) { row in
            JamLineEditor(dish: dish, row: row) { dict = JamShelf.load(dish.id) }
        }
    }

    private func line(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if row.by == .user {
                    Image(systemName: "pencil").font(.caption2).foregroundStyle(.tint)
                } else if (row.uncertain ?? 0) > 0 {
                    Image(systemName: "questionmark.circle").font(.caption2).foregroundStyle(.orange)
                }
                Text(row.translated.isEmpty ? "(비어 있음)" : row.translated)
                    .foregroundStyle(Color.primary)
            }
            Text(row.key)
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// 한 줄 고치기. 저장하면 `by: .user` 로 들어가 **다시 덮어쓰이지 않는다**
struct JamLineEditor: View {
    let dish: Dish
    let row: JamListView.Row
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("원문") {
                    Text(row.key).textSelection(.enabled)
                }
                Section {
                    TextField("번역", text: $text, axis: .vertical).lineLimit(2...8)
                } header: {
                    Text("번역")
                } footer: {
                    Text(row.isChunk
                         ? "줄바꿈은 그대로 두세요. 창 폭에 맞춰 다시 나눠요."
                         : "원문에 있던 기호(\\n·\\c[1] 같은 것)는 지우지 마세요. 게임이 읽는 표시예요.")
                }
            }
            .navigationTitle("줄 고치기")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save(); dismiss() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { text = row.translated }
        }
    }

    private func save() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        JamShelf.update(dish.id) { d in
            if row.isChunk {
                return d.put(chunk: row.key, .init(t: t.components(separatedBy: "\n"), by: .user))
            }
            return d.put(row.key, .init(t: t, by: .user))
        }
        JamShelf.flush(dish.id)
        done()
    }
}

// MARK: - 고유명사 사전

/// 고유명사·다의어의 표기를 한 번에 정한다. **많이 나온 것부터** 보여 준다 —
/// 많이 나온 것 몇십 개만 정해도 용어가 크게 맞아진다. 품질을 가장 크게 올리는 자리다.
struct JamWordsView: View {
    let dish: Dish
    @State private var dict = JamDict()
    @State private var editing: Item?

    struct Item: Identifiable, Equatable {
        var id: String { word }
        let word: String
        var reading: String
        var hits: Int
        var kind: String?
        var keepOriginal: Bool
        /// 사전이 "뜻이 갈린다"고 적어 둔 낱말이면 보기들 (4.10 `ambiguous`)
        var senses: [String]
    }

    private var items: [Item] {
        let sense = dict.src.flatMap { JamSense.bundled($0) }
        return dict.words
            .sorted { ($0.value.hits ?? 0, $1.key) > ($1.value.hits ?? 0, $0.key) }
            .map { (w, v) in
                Item(word: w, reading: v.t, hits: v.hits ?? 0, kind: v.kind,
                     keepOriginal: v.keepOriginal == true,
                     senses: sense?.ambiguous[w] ?? [])
            }
    }

    var body: some View {
        List {
            if items.isEmpty {
                Text("아직 모은 낱말이 없어요")
                Text("게임 글을 훑어 이름·지명·도구를 모으면 여기에 많이 나온 것부터 보여 줘요.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(items) { item in
                        Button { editing = item } label: { row(item) }.buttonStyle(.plain)
                    }
                } footer: {
                    Text("많이 나온 낱말부터예요. 위에서 몇십 개만 정해도 번역이 크게 좋아져요.")
                }
            }
        }
        .navigationTitle("고유명사 사전")
        .onAppear { dict = JamShelf.load(dish.id) }
        .sheet(item: $editing) { item in
            JamWordEditor(dish: dish, item: item) { dict = JamShelf.load(dish.id) }
        }
    }

    private func row(_ item: Item) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.keepOriginal ? item.word : item.reading).foregroundStyle(Color.primary)
                    if !item.senses.isEmpty {
                        Image(systemName: "questionmark.circle").font(.caption2).foregroundStyle(.orange)
                    }
                }
                HStack(spacing: 6) {
                    Text(item.word)
                    if let kind = item.kind { Text("· \(kind)") }
                    if item.hits > 0 { Text("· \(item.hits)번") }
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }
}

/// 낱말 하나의 표기 정하기. 원문을 그대로 둘지도 여기서 고른다 (4.5)
struct JamWordEditor: View {
    let dish: Dish
    let item: JamWordsView.Item
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reading = ""
    @State private var keepOriginal = false

    var body: some View {
        NavigationStack {
            Form {
                Section("낱말") {
                    Text(item.word).textSelection(.enabled)
                    if let kind = item.kind { LabeledContent("종류", value: kind) }
                    if item.hits > 0 { LabeledContent("나온 횟수", value: "\(item.hits)번") }
                }
                // 뜻이 갈리는 낱말이면 보기를 눌러 고르게 한다 — 직접 쓰는 것보다 빠르다
                if !item.senses.isEmpty {
                    Section {
                        ForEach(item.senses, id: \.self) { s in
                            Button { reading = s } label: {
                                HStack {
                                    Text(s).foregroundStyle(Color.primary)
                                    Spacer()
                                    if reading == s { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                        }
                    } header: {
                        Text("뜻이 갈리는 낱말이에요")
                    } footer: {
                        Text("이 게임에서 어느 뜻인지 골라 주세요. 한 번 정하면 그 게임 안에서는 계속 그 뜻으로 번역해요.")
                    }
                }
                Section {
                    Toggle(isOn: $keepOriginal) {
                        Text("원문 그대로 두기")
                        Text("번역하지 않고 \(item.word) 로 남겨요")
                    }
                    if !keepOriginal {
                        TextField("표기", text: $reading)
                    }
                } header: {
                    Text("어떻게 쓸까요")
                } footer: {
                    Text("정한 표기는 번역하기 전에 원문에 미리 넣어요. 그래야 제대로 번역돼요.")
                }
            }
            .navigationTitle("표기 정하기")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save(); dismiss() }
                        .disabled(!keepOriginal && reading.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                reading = item.keepOriginal ? "" : item.reading
                keepOriginal = item.keepOriginal
            }
        }
    }

    private func save() {
        let t = keepOriginal ? item.word : reading.trimmingCharacters(in: .whitespaces)
        JamShelf.update(dish.id) { d in
            d.put(word: item.word, .init(t: t, kind: item.kind,
                                         canon: nil, keepOriginal: keepOriginal ? true : nil,
                                         by: .user, hits: item.hits > 0 ? item.hits : nil))
        }
        JamShelf.flush(dish.id)
        done()
    }
}
