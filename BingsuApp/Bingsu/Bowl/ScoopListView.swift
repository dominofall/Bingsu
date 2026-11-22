import SwiftUI

/// 불러오기 목록 (일시정지 › 불러오기, 빌드 49 상태 저장 목록 → 빌드 50).
/// 칸들(최근이 위): 사진 · 시각 · 이름. 자동 저장·예전 빠른 저장 칸도 함께 보인다. 새 칸 저장은 일시정지 화면의 [저장] 이 한다.
/// 칸 누르기 → 확인 → 불러오기. 오른쪽 위 별 = 즐겨찾기. 이름 바꾸기·지우기는 길게 누르기·왼쪽으로 밀기 (오른쪽으로 밀면 즐겨찾기).
/// 단추 줄은 평소에 숨기고, 컨트롤러 Y 칸 메뉴일 때만 보인다.
/// 즐겨찾기한 칸은 맨 위에 오고 지우기가 없다 (즐겨찾기를 빼야 지울 수 있다). 자동 저장은 하나를 덮어쓰고,
/// 즐겨찾기한 자동 저장은 그대로 남는다 (다음 자동 저장은 새 칸에).
/// 컨트롤러: 위·아래 고르기, A 불러오기, Y 칸 메뉴(왼·오른쪽으로 고르고 A), B 닫기. 확인 창은 A 확인·B 취소
@MainActor
final class ScoopList: ObservableObject {
    let dish: Dish
    @Published var entries: [Scoop.Entry] = []
    /// 컨트롤러 초점: 고른 칸 (nil = 아직 안 고름)
    @Published var focus: Scoop.Slot?
    @Published var controllerFocus = false
    /// 컨트롤러 칸 메뉴가 열린 칸과 고른 일
    @Published var menuFor: Scoop.Slot?
    @Published var menuChoice = 0
    @Published var confirmLoad: Scoop.Entry?
    @Published var confirmDelete: Scoop.Entry?
    @Published var renaming: Scoop.Entry?
    @Published var renameText = ""
    @Published var full = false

    /// 저장(새 칸)과 불러오기는 게임 화면이 한다 (시트·일시정지를 닫고 게임의 저장 코드로)
    var onSave: (Scoop.Slot) -> Void = { _ in }
    var onLoad: (Scoop.Slot) -> Void = { _ in }
    var onClose: () -> Void = {}

    init(dish: Dish) { self.dish = dish }

    func reload() {
        ScoopShelf.movePhotos(dish)
        SaveCard.ingest(dish)
        // 즐겨찾기가 위 (각각 최근이 위) — 화면 순서와 컨트롤러 위·아래 순서가 같게
        let all = Scoop.entries(dish)
        entries = all.filter(\.starred) + all.filter { !$0.starred }
        if let f = focus, !entries.contains(where: { $0.slot == f }) { focus = nil }
    }

    var stateCount: Int { entries.filter { if case .state = $0.slot { return true }; return false }.count }

    func saveNew() {
        guard let slot = Scoop.slotForNew(dish) else {
            NSLog("[Scoop] 상태 저장 칸이 가득 참 (\(Scoop.maxStates))")
            full = true
            return
        }
        onSave(slot)
    }

    func rename(_ e: Scoop.Entry) {
        // 이름이 없으면 저장 시각이 이름 (그대로 두거나 고쳐 쓴다)
        renameText = e.name ?? SaveCard.when(e.date)
        renaming = e
    }

    func commitRename() {
        guard let e = renaming else { return }
        // 시각을 그대로 두면 이름 없음으로 ("오늘"이 내일 틀리지 않게)
        let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        ScoopShelf.setName(t == SaveCard.when(e.date) ? nil : t, dish, e.slot)
        renaming = nil
        reload()
    }

    /// 즐겨찾기 켜고 끄기. 자동 저장도 그 칸 그대로 즐겨찾기한다 (돌려 쓰기에서 빠져 덮어써지지 않음)
    func toggleStar(_ e: Scoop.Entry) {
        ScoopShelf.setStar(!e.starred, dish, e.slot)
        Rumble.shared.tap(intensity: 0.2)
        reload()
    }

    func delete(_ e: Scoop.Entry) {
        Scoop.remove(dish, e.slot)
        NSLog("[Scoop] 칸 지움 \(e.slot.tag)")
        reload()
    }

    enum Action { case star, unstar, load, rename, delete
        var title: String {
            switch self {
            case .star: return "즐겨찾기"
            case .unstar: return "즐겨찾기 빼기"
            case .load: return "불러오기"
            case .rename: return "이름 바꾸기"
            case .delete: return "지우기"
            }
        }
        var icon: String {
            switch self {
            case .star: return "star"
            case .unstar: return "star.slash"
            case .load: return "arrow.uturn.backward"
            case .rename: return "pencil"
            case .delete: return "trash"
            }
        }
    }

    /// 즐겨찾기한 칸은 지우기가 없다
    static func actions(_ e: Scoop.Entry) -> [Action] {
        e.starred ? [.unstar, .load, .rename] : [.star, .load, .rename, .delete]
    }

    func run(_ e: Scoop.Entry, _ a: Action) {
        menuFor = nil
        switch a {
        case .star, .unstar: toggleStar(e)
        case .load: confirmLoad = e
        case .rename: rename(e)
        case .delete: if !e.starred { confirmDelete = e }
        }
    }

    /// 컨트롤러 버튼
    func handle(_ b: PadButton) {
        controllerFocus = true
        // 열린 확인 창: A 확인, B 취소
        if let e = confirmLoad {
            if b == .a { confirmLoad = nil; onLoad(e.slot) } else if b == .b || b == .menu { confirmLoad = nil }
            return
        }
        if let e = confirmDelete {
            if b == .a { confirmDelete = nil; if !e.starred { delete(e) } } else if b == .b || b == .menu { confirmDelete = nil }
            return
        }
        if full { if b == .a || b == .b { full = false }; return }
        if renaming != nil { if b == .b { renaming = nil }; return }
        if let m = menuFor, let e = entries.first(where: { $0.slot == m }) {
            switch b {
            case .left: menuChoice = max(0, menuChoice - 1)
            case .right: menuChoice = min(Self.actions(e).count - 1, menuChoice + 1)
            case .a: run(e, Self.actions(e)[min(menuChoice, Self.actions(e).count - 1)])
            case .b, .y, .menu: menuFor = nil
            case .up, .down: menuFor = nil; move(b == .down ? 1 : -1)
            default: break
            }
            return
        }
        switch b {
        case .up: move(-1)
        case .down: move(1)
        case .a:
            if let f = focus, let e = entries.first(where: { $0.slot == f }) { confirmLoad = e } else { move(1) }
        case .y:
            if let f = focus { menuFor = f; menuChoice = 0 }
        case .b, .menu, .home: onClose()
        default: break
        }
    }

    private func move(_ d: Int) {
        let order = entries.map(\.slot)
        guard !order.isEmpty else { return }
        guard let f = focus, let i = order.firstIndex(of: f) else { focus = order[0]; Rumble.shared.tap(intensity: 0.15); return }
        let n = min(order.count - 1, max(0, i + d))
        if n != i { focus = order[n]; Rumble.shared.tap(intensity: 0.15) }
    }
}

struct ScoopListView: View {
    @ObservedObject var model: ScoopList
    @AppStorage(Scoop.autoKey) private var autoOn = true

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if model.entries.isEmpty {
                        Text("아직 저장한 게 없어요. 일시정지 화면의 저장을 눌러 주세요").foregroundStyle(.secondary)
                    } else {
                        // 즐겨찾기는 맨 위 (ScoopList.reload 가 정렬)
                        Section {
                            rows(model.entries)
                        } header: {
                            Text("저장 \(model.entries.count)개")
                        } footer: {
                            Text("\(Scoop.maxStates)칸까지 저장돼요(지금 \(model.stateCount)칸). 다 차면 즐겨찾기가 아닌 가장 오래된 칸부터 새 저장으로 바뀌어요. 즐겨찾기는 맨 위에 두고 지워지지 않아요. 사진과 이름은 이 기기에만 남아요.")
                        }
                    }
                    Section {
                        Toggle("자동 저장", isOn: $autoOn).tint(Palette.accent)
                    } footer: {
                        Text("게임을 나갈 때와 \(max(1, Int(Scoop.autoEvery / 60)))분마다 '자동 저장' 칸에 덮어써요. 남기고 싶은 자동 저장은 즐겨찾기하면 그대로 남아요. 맵에서 자유롭게 움직일 수 있을 때만 돼요.")
                    }
                }
                .onChange(of: model.focus) { _, f in
                    withAnimation(.easeOut(duration: 0.15)) {
                        if let f { proxy.scrollTo(f, anchor: .center) }
                    }
                }
            }
            .navigationTitle("불러오기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { model.onClose() } }
            }
        }
        .onAppear { model.reload() }
        .alert("이 상태로 돌아갈까요?", isPresented: present(\.confirmLoad), presenting: model.confirmLoad) { e in
            Button("불러오기") { model.onLoad(e.slot) }
            Button("취소", role: .cancel) {}
        } message: { e in
            Text("\(Scoop.clock(e.date))에 저장한 상태로 돌아가요. 지금까지 한 진행 중 저장하지 않은 것은 사라져요. 게임 안 저장 칸은 그대로예요.")
        }
        .alert("이 칸을 지울까요?", isPresented: present(\.confirmDelete), presenting: model.confirmDelete) { e in
            Button("지우기", role: .destructive) { model.delete(e) }
            Button("취소", role: .cancel) {}
        } message: { e in
            Text("\(Scoop.clock(e.date))에 저장한 상태를 지워요. 다른 기기에서도 지워져요.")
        }
        .alert("이름 바꾸기", isPresented: present(\.renaming)) {
            TextField("이름", text: $model.renameText)
            Button("저장") { model.commitRename() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("비워 두면 저장한 시각이 이름이 돼요.")
        }
        .alert("칸이 가득 찼어요", isPresented: $model.full) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("저장 \(Scoop.maxStates)칸이 모두 즐겨찾기예요. 즐겨찾기를 하나 빼 주세요.")
        }
    }

    /// 편집 단추: 아이콘 위·글자 아래, 칸마다 같은 너비
    private func actionButton(_ e: Scoop.Entry, _ a: ScoopList.Action, chosen: Bool) -> some View {
        let ink: Color = a == .delete ? .red : (a == .star || a == .unstar) ? SaveCardView.starInk : Palette.accent
        let fill: Color = a == .unstar ? SaveCardView.starFill : ink.opacity(0.12)
        return Button { withAnimation(.easeOut(duration: 0.2)) { model.run(e, a) } } label: {
            VStack(spacing: 3) {
                Image(systemName: a == .unstar ? "star.fill" : a.icon).font(.system(size: 17, weight: .semibold))
                Text(a == .unstar ? "즐겨찾기" : a.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.accent, lineWidth: chosen ? 2.5 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a.title)
    }

    @ViewBuilder
    private func rows(_ list: [Scoop.Entry]) -> some View {
        ForEach(list) { e in
            row(e)
                .id(e.slot)
                .listRowBackground(rowBackground(model.controllerFocus && model.focus == e.slot))
                .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
        }
    }

    private func present<T>(_ kp: ReferenceWritableKeyPath<ScoopList, T?>) -> Binding<Bool> {
        Binding(get: { model[keyPath: kp] != nil }, set: { if !$0 { model[keyPath: kp] = nil } })
    }

    private func rowBackground(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(on ? Palette.accent.opacity(0.18) : Color(uiColor: .secondarySystemGroupedBackground))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.accent, lineWidth: on ? 2 : 0))
    }

    @ViewBuilder
    private func row(_ e: Scoop.Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { model.confirmLoad = e } label: {
                SaveCardView(dish: model.dish, fileName: Scoop.fileName(model.dish, e.slot) ?? "", date: e.date, name: e.name, starred: e.starred, compact: true,
                            onStar: { withAnimation(.easeOut(duration: 0.25)) { model.toggleStar(e) } })
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if model.menuFor == e.slot {
                let acts = ScoopList.actions(e)
                HStack(spacing: 8) {
                    ForEach(acts.indices, id: \.self) { i in
                        actionButton(e, acts[i], chosen: model.menuFor == e.slot && model.menuChoice == i)
                    }
                    // 즐겨찾기 칸은 단추가 둘뿐이라 넓어지지 않게 빈 자리를 채운다
                    ForEach(acts.count..<4, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .contextMenu {
            if let f = Scoop.fileName(model.dish, e.slot) {
                Section("자세히") {
                    Text(f)
                    Text(ByteCountFormatter.string(fromByteCount: Scoop.url(model.dish, e.slot).flatMap {
                        (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize }.map(Int64.init) ?? 0, countStyle: .file))
                }
            }
            ForEach(ScoopList.actions(e), id: \.self) { a in
                Button(role: a == .delete ? .destructive : nil) { model.run(e, a) } label: { Label(a.title, systemImage: a.icon) }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { model.toggleStar(e) } label: { Label(e.starred ? "즐겨찾기 빼기" : "즐겨찾기", systemImage: e.starred ? "star.slash" : "star") }.tint(.yellow)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !e.starred {
                Button(role: .destructive) { model.confirmDelete = e } label: { Label("지우기", systemImage: "trash") }
            }
            Button { model.rename(e) } label: { Label("이름", systemImage: "pencil") }.tint(.gray)
            Button { model.confirmLoad = e } label: { Label("불러오기", systemImage: "arrow.uturn.backward") }.tint(Palette.accent)
        }
    }
}
