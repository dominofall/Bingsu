import SwiftUI

/// 홈 › 번역에 **처음 들어갈 때 화면을 덮는 튜토리얼** (사용자 2026-12-02 조건 1: 슬라이드로 설명).
///
/// 번역은 다른 기능과 달리 **켜 두기만 하면 아무 일도 안 일어난다** — 미리 번역을 한 번 돌려야 글이 바뀐다.
/// 그 한 가지를 모르면 "켰는데 영어다" 로 끝나기 때문에 설명을 건너뛸 수가 없다.
/// 걸리는 시간, **나눠 줄 수 없다는 것**, 기계 번역의 한계도 여기서 미리 말한다.
///
/// "시작"을 누르면 본 것으로 적고 다시 뜨지 않는다. 다시 보려면 번역 화면 왼쪽 위 설명 단추.
enum JamIntro {
    static let seenKey = "bingsu.jamIntroSeen"
    static var seen: Bool {
        get { UserDefaults.standard.bool(forKey: seenKey) }
        set { UserDefaults.standard.set(newValue, forKey: seenKey) }
    }

    struct Slide: Identifiable {
        let symbol: String
        let title: String
        let body: String
        /// 본문 아래 작은 단서 (첫 장의 "* 애플 인텔리전스…")
        var note: String? = nil
        var id: String { title }
    }

    /// 문안은 사용자가 직접 쓴 것(2026-12-02). 다듬기만 하고 뜻은 건드리지 않는다.
    /// 다섯째 장의 "공유 불가"는 기능이 아니라 **약속**이다 — 제작자가 번역을 원하지 않을 수 있어
    /// 사전을 내보내거나 받는 길을 아예 만들지 않았다. 고유명사 사전만 예외로 둔다
    static let slides: [Slide] = [
        .init(symbol: "sparkles",
              title: "번역 기능에\n오신 것을 환영합니다",
              body: "빙수는 온디바이스 AI를 통한 게임 번역 기능을 제공합니다. 애플의 신경망 번역기로 번역하고, 기기에 내장된 AI(LLM)가 스토리와 이름을 먼저 읽도록 설계하여, 단순 번역보다 좋은 수준의 번역을 제공합니다."),
        .init(symbol: "hand.tap",
              title: "번역 기능 활성화하기",
              body: "홈에서 게임을 길게 눌러 이 게임 설정 › 번역에서 번역 기능을 활성화하면, 이 화면에서 전체 진행 상황을 확인할 수 있습니다."),
        .init(symbol: "gamecontroller",
              title: "번역하는 동안\n게임 플레이",
              body: "번역은 게임에 따라 수십 분에서 수 시간까지 걸릴 수 있습니다. 처음 몇 분은 게임의 글을 찾고 스토리를 읽는 준비 단계이며, 준비가 끝나야 번역을 시작할 수 있어 그동안은 화면을 벗어날 수 없습니다. 번역하는 동안 앱이 종료되면 번역도 중단됩니다. 종료되어도 자동저장 되고, 다시 돌아오면 이어서 진행됩니다. 대신, 게임을 하면서 번역을 기다려 보세요."),
        .init(symbol: "character.book.closed",
              title: "고유명사 사전",
              body: "이 게임 설정 › 번역 › 고유명사 사전에서 고유명사의 원문을 쉽게 확인할 수 있습니다. 공략을 찾아볼 때 유용하게 활용할 수 있습니다."),
        .init(symbol: "lock",
              title: "공유 불가",
              body: "AI 번역 기능은 창작자의 권리 보호를 위해 외부로 전송할 수 없습니다. 공유하거나 편집할 수 있는 것은 고유명사 사전이 전부입니다."),
        .init(symbol: "hammer",
              title: "아직 개발 중인 기능입니다",
              body: "한글 패치가 나오지 않은 게임을 위해 만든 보조 기능입니다. 사람이 하는 한글 패치보다 성능이 다소 떨어질 수 있으며, 아직 개발 단계이기에 어색하거나 이상한 문장이 포함될 수 있습니다."),
    ]
}

/// 화면을 덮는 슬라이드. 마지막 장에서 "시작"
struct JamIntroView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private var slides: [JamIntro.Slide] { JamIntro.slides }
    private var last: Bool { page >= slides.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                Button("건너뛰기") { done() }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)

            TabView(selection: $page) {
                ForEach(Array(slides.enumerated()), id: \.element.id) { i, s in
                    slide(s).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .interactive))

            Button {
                if last { done() } else { withAnimation { page += 1 } }
            } label: {
                Text(last ? "시작" : "다음").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(Palette.background)
        .tint(Palette.accent)
    }

    private func slide(_ s: JamIntro.Slide) -> some View {
        // 위에서부터 고정 간격 — 가운데에 띄우면 제목 줄 수에 따라 아이콘이 장마다 위아래로 흔들린다
        VStack(spacing: 22) {
            Color.clear.frame(height: 96)
            Image(systemName: s.symbol)
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 92, height: 92)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            Text(s.title)
                .font(.title.weight(.semibold))
                .foregroundStyle(Palette.syrup)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(s.body)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let note = s.note {
                Text("* " + note)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 30)
        .frame(maxWidth: .infinity)
    }

    private func done() { JamIntro.seen = true; dismiss() }
}
