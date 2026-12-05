import SwiftUI

/// 홈 화면 › 번역 — **들어오자마자 할 수 있게** (사용자 2026-12-02 재설계, 시안 design/jam-home-v2.html).
///
/// 전에는 상태만 보여 주고 시작은 게임마다 들어가야 했다. 가장 중요한 단추가 가장 깊은 데 있었다.
/// 그래서 셋을 바꿨다:
/// 1. **카드 안에서 바로 시작·멈춤**한다. 세기와 시작을 한 번 묻는 것으로 합쳤다
/// 2. **합친 퍼센트를 버렸다.** 13,815줄짜리와 300줄짜리를 한 숫자로 섞으면 뜻이 없다 — 게임마다 퍼센트
/// 3. **여기서 게임을 켠다.** 전에는 "홈에서 길게 눌러 켜요"로 끝나는 막다른 길이었다
///
/// "느려지면 쉬기"는 맨 위다 (사용자 2026-12-02)
struct JamHomeView: View {
    @EnvironmentObject private var menu: MenuBoardStore
    @ObservedObject private var store = DishPrefsStore.shared
    @Environment(\.dismiss) private var dismiss

    /// 처음 들어오면 설명을 띄운다. 켜 두기만 해서는 아무 일도 안 일어나는 기능이라 건너뛸 수 없다
    @State private var showIntro = false
    /// 번역할 게임 고르기
    @State private var showPicker = false
    /// 시작을 누른 게임. 세기가 끝나면 걸리는 시간을 한 번 묻는다
    @State private var starting: String?
    /// 1초마다 다시 그리게 하는 값. **이 화면은 진행 상황을 보기만 하고 구독하지 않는다** —
    /// `JamPrep` 은 게임마다 따로 살아 있어 목록에서 게임마다 구독할 수가 없다.
    /// 그래서 목록이 멈춘 숫자를 그렸다. 들어가면 700줄인데 목록은 171줄이었다 (사용자 2026-12-02)
    @State private var tick = 0
    /// 성능이 떨어지면 번역을 쉬게 할지. 기본 켬
    @AppStorage(JamPrep.restKey) private var restWhenHot = true

    // MARK: - 게임 한 장

    private struct Card: Identifiable {
        let dish: Dish
        let total: Int          // 0 이면 아직 세어 보지 않은 게임
        let done: Int
        /// 한 줄에 걸리는 시간(초). 이번에 잰 값이 있으면 그것, 없으면 평소 값
        var pace: Double = JamPrep.Plan.usualPace
        let stage: JamPrep.Stage?
        var id: String { dish.id }
        var ratio: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
        var running: Bool { stage?.isRunning == true }
        var finished: Bool {
            if case .done = stage { return true }
            return total > 0 && done >= total
        }
    }

    /// 번역을 켠 게임. **돌고 있는 것이 먼저, 끝난 것은 맨 뒤**
    private var cards: [Card] {
        menu.dishes
            .filter { store.prefs(for: $0.id).jam?.on == true }
            .map { d in
                let live = JamPrep.peek(d.id)
                // 돌고 있으면 그 숫자, 아니면 적어 둔 숫자. **사전에 든 줄 수로 세지 않는다** —
                // 게임이 더는 찾지 않는 옛 줄이 섞여 진행률이 실제보다 좋게 나온다 (2026-12-03 기기)
                if let p = live?.progress ?? JamPrep.Progress.saved(d.id) {
                    return Card(dish: d, total: p.total, done: min(p.made, p.total),
                                pace: p.pace ?? JamPrep.Plan.usualPace, stage: live?.stage)
                }
                // 아직 한 번도 세어 보지 않은 게임 (옛 빌드에서 돌리던 것 포함)
                let dict = JamShelf.load(d.id)
                return Card(dish: d,
                            total: JamHarvestCache.total(d.id) ?? 0,
                            done: dict.lines.count + dict.chunks.count,
                            stage: live?.stage)
            }
            .sorted { a, b in
                if a.running != b.running { return a.running }
                if a.finished != b.finished { return b.finished }
                return a.dish.title < b.dish.title
            }
    }

    /// 아직 번역을 켜지 않은 게임 (고르기 시트)
    private var offDishes: [Dish] {
        menu.dishes.filter { $0.recipe.servable && store.prefs(for: $0.id).jam?.on != true }
    }

    var body: some View {
        let _ = tick
        let list = cards
        return NavigationStack {
            Group {
                if list.isEmpty { empty } else { main(list) }
            }
            .background(Palette.background)
            .navigationTitle("번역")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button { showIntro = true } label: { Label("설명", systemImage: "questionmark.circle") }
                }
            }
            // 화면을 덮는 슬라이드다 — 시트로 올리면 아래에 목록이 비쳐 설명에 집중이 안 된다
            .fullScreenCover(isPresented: $showIntro) { JamIntroView() }
            .sheet(isPresented: $showPicker) { picker }
            // **준비 동안은 붙잡아 둔다.** 덮는 화면이라 쓸어내려 닫히지 않는다 —
            // 전에는 세기 중에 나가면 "시작할까요?" 가 사라져 번역이 조용히 안 돌았다
            .fullScreenCover(isPresented: Binding(get: { starting != nil },
                                                  set: { if !$0 { starting = nil } })) {
                if let id = starting, let d = menu.dishes.first(where: { $0.id == id }) {
                    PrepareCover(dish: d, onStart: { begin(d) }, onClose: { starting = nil })
                }
            }
            // 화면을 떠나면 저절로 멈춘다
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    tick &+= 1
                }
            }
            .task {
                // 개발용: BINGSU_JAMINTRO=1 이면 본 적이 있어도 띄운다 (모양 확인)
                guard !JamIntro.seen || DevEnv["BINGSU_JAMINTRO"] == "1" else { return }
                // 화면이 올라오는 동안 겹쳐 뜨면 둘 다 어색하다
                try? await Task.sleep(for: .seconds(0.35))
                showIntro = true
            }
        }
    }

    // MARK: - 본문

    private func main(_ list: [Card]) -> some View {
        List {
            Section { restRow }
            if let now = list.first(where: \.running) {
                Section { nowCard(now) }
            }
            Section {
                ForEach(list) { card in
                    gameCard(card)
                        // 여기서 켤 수 있으면 뺄 수도 있어야 한다. 사전은 지우지 않는다 —
                        // 다시 켜면 하던 데서 이어서 한다
                        .swipeActions(edge: .trailing) {
                            Button("빼기", role: .destructive) {
                                JamPrep.peek(card.id)?.stop()
                                store.update(card.id) { $0.jam?.on = nil }
                            }
                        }
                }
            } header: {
                Text("번역을 켠 게임")
            }
            Section {
                Button { showPicker = true } label: {
                    Label("번역할 게임 고르기", systemImage: "plus")
                }
            } footer: {
                Text("번역은 빙수가 앞에 있을 때만 돌아요. 다른 앱을 쓰거나 화면이 꺼지면 멈췄다가, 돌아오면 이어서 해요.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    /// 맨 위 스위치. 설명은 한 줄로 — 두 줄이면 바로 아래 "번역 중" 칸과 무게가 겹친다
    private var restRow: some View {
        Toggle(isOn: $restWhenHot) {
            Text("게임 중 게임 성능 저하 시 번역 일시정지")
            Text("번역과 게임을 동시에 돌릴 때 약간의 성능저하가 있을 수 있어요")
        }
    }

    /// 지금 돌고 있는 것. **아무것도 안 돌면 이 칸은 아예 없다** — 빈 카드로 자리만 차지하지 않는다
    private func nowCard(_ c: Card) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(JamPrep.resting ? "기기가 뜨거워 쉬는 중" : "번역 중")
                .font(.caption.weight(.semibold)).opacity(0.85)
            Text(c.dish.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(c.total > 0 ? "\(Int(c.ratio * 100))%" : "세는 중")
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            if c.total > 0 {
                ProgressView(value: c.ratio).tint(.white)
                Text(JamPrep.Plan(total: c.total, already: c.done, pace: c.pace).timeText + " 남음")
                    .font(.caption).opacity(0.9)
            }
            Button { JamPrep.peek(c.id)?.stop() } label: {
                Text("멈추기").frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 2)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Palette.accent, Palette.accent.opacity(0.82)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    /// 게임 한 장. 단추가 카드 안에 있어 들어가지 않고도 시작·멈춤할 수 있다
    private func gameCard(_ c: Card) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(c.dish.title).lineLimit(2)
                Spacer(minLength: 8)
                if c.finished {
                    Text("다 됐어요").font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.green.opacity(0.15), in: Capsule())
                        .foregroundStyle(.green)
                } else if c.total > 0 {
                    Text("\(Int(c.ratio * 100))%")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.syrup)
                        .contentTransition(.numericText())
                }
            }
            if c.total > 0, !c.finished { ProgressView(value: c.ratio).tint(Palette.accent) }
            Text(note(c)).font(.footnote).foregroundStyle(.secondary)
            if !c.finished {
                // 꺾쇠는 NavigationLink 가 알아서 그린다 — 직접 그리면 두 개가 된다
                HStack(spacing: 10) {
                    action(c)
                    NavigationLink { JamPrepView(dish: c.dish) } label: { EmptyView() }
                        .fixedSize()
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 3)
    }

    /// 카드 안의 단추. 지금 무엇을 할 수 있는지 하나만 보여 준다
    @ViewBuilder private func action(_ c: Card) -> some View {
        switch c.stage {
        case .counting, .reading:
            Button {} label: { Text("준비 중").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).disabled(true)
        case .running:
            Button { JamPrep.peek(c.id)?.stop() } label: { Text("멈추기").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
        case .stopped:
            // **바로 번역으로 간다.** 전에는 준비(`count`)만 다시 하고 멈춰서, "이어서 하기" 를 누른 뒤
            // "번역 시작" 을 두 번 더 눌러야 했다 (2026-12-03). 준비는 이미 끝난 일이고,
            // 남은 줄은 `start` 가 사전을 보고 스스로 추린다
            Button { begin(c.dish) } label: { Text("이어서 하기").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
        default:
            if c.done > 0 {
                // 앱을 껐다 켜면 멈춤 상태가 사라지지만(메모리에만 있다) **하던 것은 사전에 남아 있다.**
                // 한 번 시작했던 게임이므로 다시 묻지 않는다
                Button { begin(c.dish) } label: { Text("이어서 하기").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button { ask(c.dish) } label: { Text("번역 시작").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func note(_ c: Card) -> String {
        switch c.stage {
        case .counting: return "게임에서 글을 찾는 중"
        case .reading(let d, let n): return "이야기를 읽는 중 (\(d)/\(n))"
        case .running:
            if JamPrep.resting { return "식으면 이어서 해요" }
            return c.total > 0 ? "번역 중 · " + JamPrep.Plan(total: c.total, already: c.done, pace: c.pace).timeText + " 남음"
                               : "번역 중"
        case .stopped:
            return c.total > 0 ? "멈춤 · " + JamPrep.Plan(total: c.total, already: c.done, pace: c.pace).timeText + " 남음" : "멈춤"
        case .failed(let why): return why
        default:
            if c.finished { return JamShelf.summary(c.dish.id) }
            return c.total > 0 ? "멈춰 있어요" : "아직 시작 전"
        }
    }

    // MARK: - 시작하기 (세기와 시작을 한 번 묻는 것으로 합친다)

    private func ask(_ dish: Dish) {
        starting = dish.id
        JamPrep.of(dish).count()
    }

    private func begin(_ dish: Dish) {
        let jam = store.prefs(for: dish.id).jam ?? JamPrefs()
        JamPrep.of(dish).start(target: JamTargets.current, source: jam.src, langs: jam.langs)
        starting = nil
    }

    // MARK: - 게임 고르기

    private var picker: some View {
        NavigationStack {
            List {
                if offDishes.isEmpty {
                    Text("더 고를 게임이 없어요").foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(offDishes) { d in
                            Button {
                                store.update(d.id) {
                                    var j = $0.jam ?? JamPrefs()
                                    j.on = true
                                    $0.jam = j
                                }
                                showPicker = false
                            } label: {
                                HStack {
                                    Text(d.title).foregroundStyle(Color.primary).lineLimit(2)
                                    Spacer(minLength: 8)
                                    Image(systemName: "plus.circle").foregroundStyle(Palette.accent)
                                }
                            }
                        }
                    } footer: {
                        Text("켠 게임은 번역 화면에 모여요. 한국어로 나온 게임은 켜도 바뀌는 게 없어요.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .navigationTitle("번역할 게임")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { showPicker = false } }
            }
        }
    }

    // MARK: - 켠 게임이 없을 때

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "character.book.closed")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 78, height: 78)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text("한국어가 없는 게임을\n한국어로")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("번역할 게임을 고르면 빙수가 게임 안의 글을 찾아 한국어로 바꿔 둬요.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button { showPicker = true } label: {
                Text("번역할 게임 고르기").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 6)
            Button("설명 다시 보기") { showIntro = true }
                .font(.subheadline)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 번역을 시작하기 전 **준비**. 글 찾기 → 고유명사 → 이야기 읽기.
///
/// 이 동안은 화면을 덮는다. 짧고(십수 초~몇 분), **끝나야 비로소 "몇 시간 걸립니다"를
/// 말할 수 있고**, 중간에 나가면 물음이 사라져 번역이 조용히 안 돌았다 (사용자 2026-12-02).
/// 번역이 시작되면 바로 내려간다 — 그건 몇 시간짜리라 붙잡으면 기능을 못 쓴다
private struct PrepareCover: View {
    let dish: Dish
    @ObservedObject private var prep: JamPrep
    let onStart: () -> Void
    let onClose: () -> Void

    init(dish: Dish, onStart: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.dish = dish
        _prep = ObservedObject(wrappedValue: JamPrep.of(dish))
        self.onStart = onStart
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Text(dish.title).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            switch prep.stage {
            case .idle, .counting:
                ProgressView().controlSize(.large)
                Text("게임에서 글을 찾는 중이에요").font(.headline)
                Text("게임 파일만 읽어요. 오래 걸리지 않아요.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .reading(let d, let n):
                ProgressView(value: Double(d), total: Double(max(1, n)))
                    .tint(Palette.accent).frame(maxWidth: 260)
                Text("이야기를 읽는 중이에요 (\(d)/\(n))").font(.headline)
                Text("기기 안 AI 가 줄거리와 이름을 읽어요. 통신하지 않아요.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            case .ready(let p):
                Image(systemName: "character.book.closed")
                    .font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 66, height: 66)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("\(p.left.formatted())줄을 번역해요").font(.title3.weight(.semibold))
                Text(p.timeText + " 걸려요. 빙수가 앞에 있을 때만 돌아요.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            case .failed(let why):
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle).foregroundStyle(.secondary)
                Text(why).font(.subheadline).multilineTextAlignment(.center)
            default:
                Color.clear.frame(height: 1)
            }
            Spacer(minLength: 0)
            // 덮는 화면이라 빠져나갈 수는 없지만, **앱을 떠나면 멈춘다** — 그건 막을 수 없으니 말해 준다
            if prep.stage.isPreparing {
                Label("준비가 끝날 때까지 빙수를 떠나지 마세요", systemImage: "exclamationmark.circle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.syrup)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .background(Palette.sky, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.bottom, 6)
            }
            footer
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
        .onAppear { if case .idle = prep.stage { prep.count() } }
        // 번역이 시작되면 붙잡을 이유가 없다
        .onChange(of: prep.stage.isRunning) { _, now in if now { onClose() } }
    }

    @ViewBuilder private var footer: some View {
        switch prep.stage {
        case .ready:
            Button(action: onStart) { Text("번역 시작").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Button("나중에") { onClose() }.font(.subheadline).padding(.top, 2)
        case .failed:
            Button("닫기") { onClose() }.buttonStyle(.bordered).controlSize(.large)
        default:
            Button("그만두기") { prep.cancelPrepare(); onClose() }
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
