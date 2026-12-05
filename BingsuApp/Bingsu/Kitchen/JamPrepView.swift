import SwiftUI

/// 미리 번역 화면. 패치 적용 화면(`ToppingView`)과 같은 틀 —
/// 단계마다 한 가지만 보여 주고, 하고 있을 때는 실수로 닫히지 않게 한다.
///
/// 다른 점은 **시간**이다. 압축 풀기는 10초지만 이건 몇 시간이라, 먼저 세어서 보여 주고
/// 시작할지 정하게 한다. 화면을 닫아도 `JamPrep` 이 계속 돌고, 다시 들어오면 그 자리부터다
struct JamPrepView: View {
    let dish: Dish
    @ObservedObject private var prep: JamPrep
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DishPrefsStore.shared

    init(dish: Dish) {
        self.dish = dish
        _prep = ObservedObject(wrappedValue: JamPrep.of(dish))
    }

    private var jam: JamPrefs { store.prefs(for: dish.id).jam ?? JamPrefs() }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                switch prep.stage {
                case .idle, .counting: counting
                case .reading(let d, let n): reading(done: d, total: n)
                case .ready(let p): ready(p)
                case .running(let done, let left): running(done: done, left: left)
                case .stopped(let done, let left): stopped(done: done, left: left)
                case .done(let n): finished(n)
                case .failed(let why): failed(why)
                }
            }
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .background(Palette.background)
        .navigationTitle("번역")
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .idle = prep.stage { prep.count() } }
    }

    // MARK: - 단계

    private var counting: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("게임에서 글을 찾는 중이에요").font(.headline)
            Text("게임 파일만 읽어요. 몇 초면 끝나요.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 40)
    }

    /// 2단계 · 이야기 읽기 (기기 안 AI)
    private func reading(done: Int, total: Int) -> some View {
        VStack(spacing: 12) {
            ProgressView(value: Double(done), total: Double(max(1, total))).tint(Palette.accent)
            Text("이야기를 읽는 중이에요 (\(done)/\(total))").font(.headline)
            Text("기기 안 AI 가 줄거리와 이름을 읽어요. 통신하지 않아요.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 40)
    }

    private func ready(_ p: JamPrep.Plan) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("번역할 글 \(p.left.formatted())줄").font(.title2.bold())
            if p.already > 0 {
                Text("\(p.total.formatted())줄 중 \(p.already.formatted())줄은 이미 돼 있어요.")
                    .foregroundStyle(.secondary)
            }
            Label(p.timeText, systemImage: "clock")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                row("자주 나오는 글부터 해요. 다 끝나기 전에도 화면 대부분이 바뀌어요.")
                row("이 화면을 닫아도 계속 돼요. 다시 들어오면 이어서 해요.")
                row("빙수가 앞에 있을 때만 돌아요. 기기가 뜨거우면 쉬었다 가요.")
                row("통신하지 않아요. 번역은 기기 안에서 해요.")
            }
            .font(.footnote).foregroundStyle(.secondary)

            Button {
                prep.start(target: JamTargets.current, source: jam.src, langs: jam.langs)
            } label: {
                Text("번역 시작").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)
        }
    }

    private func running(done: Int, left: Int) -> some View {
        // **게임 전체를 기준으로 센다.** 이번에 시작한 몫만 세면 번역 화면의 퍼센트와 달라진다
        // (사용자 2026-12-02: "중간부터 시작하면 이미 되어 있는 건 빼고 세는데?")
        // **사전에 든 줄 수로 세지 않는다** — 게임이 더는 찾지 않는 옛 줄이 섞여 실제보다 좋게 나온다.
        // `JamPrep` 이 지금 찾은 글 가운데 끝난 것만 세어 준다. 남은 시간도 이번에 실제로 돈 속도로 낸다
        let p = prep.progress
        let whole = max(1, p?.total ?? (done + left))
        let made = min(whole, p?.made ?? done)
        let plan = p?.plan ?? JamPrep.Plan(total: whole, already: made)
        return VStack(alignment: .leading, spacing: 14) {
            Text("\(Int(Double(made) / Double(whole) * 100))%").font(.title2.bold())
            ProgressView(value: Double(made), total: Double(whole))
            Text(plan.timeText + " 남았어요")
                .font(.footnote).foregroundStyle(.secondary)
            Text("전체 \(whole.formatted())줄 중 \(made.formatted())줄 · 이번에 \(done.formatted())줄 했어요")
                .font(.footnote).foregroundStyle(.secondary)
            if !prep.current.isEmpty {
                Text(prep.current)
                    .font(.footnote.monospaced())
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text("이 화면을 닫아도 계속 돼요.").font(.footnote).foregroundStyle(.secondary)
            Button(role: .destructive) { prep.stop() } label: {
                Text("멈추기").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private func stopped(done: Int, left: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("멈췄어요").font(.title2.bold())
            Text("\(done.formatted())줄 했고 \(left.formatted())줄 남았어요. 한 것은 그대로 남아 있어요.")
                .foregroundStyle(.secondary)
            // 바로 번역으로 간다 — 준비를 다시 거치면 "번역 시작" 을 또 눌러야 한다
            Button {
                prep.start(target: JamTargets.current, source: jam.src, langs: jam.langs)
            } label: {
                Text("이어서 하기").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private func finished(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("끝났어요", systemImage: "checkmark.circle.fill")
                .font(.title2.bold()).foregroundStyle(.green)
            Text("\(n.formatted())줄을 번역했어요. 이제 게임을 켜면 한국어로 나와요.")
                .foregroundStyle(.secondary)
            Text("번역이 어색한 줄은 번역 목록에서 고칠 수 있어요.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func failed(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("못 했어요", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(.orange)
            Text(why).foregroundStyle(.secondary)
            // 하면서 번역하던 고리는 걷어냈다. 그걸 가리키는 안내가 남아 있으면 거짓말이 된다
            Text("글이 그림 안에 박혀 있거나 게임 스크립트에 직접 적혀 있으면 찾지 못해요. 번역 목록에서 한 줄씩 넣을 수는 있어요.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func row(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("·")
            Text(s)
        }
    }
}
