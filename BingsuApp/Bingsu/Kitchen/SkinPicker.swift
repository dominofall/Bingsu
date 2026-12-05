import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// `.bingsuskin` (zip). project.yml 의 UTExportedTypeDeclarations
    static let bingsuSkin = UTType(exportedAs: "com.minwoo.bingsu.skin", conformingTo: .zip)
}

/// 가져온 스킨·배치를 어디에 적용할지 (전역 기본 패드 또는 특정 게임, 빌드 56)
enum PadApplyTarget: Hashable {
    case global
    case dish(String)
}

/// 스킨 고르기 줄: 그 스킨으로 그린 작은 미리보기 썸네일을 가로로. 설정·이 게임 설정(PadPrefsControls)과 일시정지 화면이 쓴다.
/// 줄 끝 "관리…"는 스킨 목록(가져오기·복제·내보내기·지우기)으로 간다 (NavigationStack 안에서만).
struct SkinPicker: View {
    @Binding var prefs: PadPrefs
    var showsManage = true
    var compact = false
    var target: PadApplyTarget = .global
    @ObservedObject private var changes = SkinShelf.Changes.shared

    var body: some View {
        let list = SkinShelf.list()
        let current = prefs.effectiveSkin
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: compact ? 8 : 10) {
                    ForEach(list) { s in
                        Button { select(s.id) } label: { SkinThumb(summary: s, prefs: prefs, on: s.id == current, compact: compact) }
                            .buttonStyle(.plain)
                            .id(s.id)
                            .accessibilityLabel("스킨 \(s.name)")
                            .accessibilityAddTraits(s.id == current ? .isSelected : [])
                    }
                    if showsManage {
                        NavigationLink { SkinLibraryView(prefs: $prefs, defaultTarget: target) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "ellipsis.circle").font(.title2)
                                Text("관리…").font(.caption)
                            }
                            .frame(width: 64, height: compact ? 56 : 74)
                            .foregroundStyle(Palette.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(current, anchor: .center) }
        }
    }

    private func select(_ id: String) {
        prefs.skin = id == SpoonSkin.defaultID ? nil : id
    }
}

/// 썸네일 하나: 그 스킨으로 그린 가로 미리보기 + 이름
struct SkinThumb: View {
    let summary: SkinShelf.Summary
    let prefs: PadPrefs
    let on: Bool
    var compact = false

    var body: some View {
        var p = prefs
        p.skin = summary.id
        if p.kind == .oneHand { p.kind = .simple }   // 썸네일은 늘 가로
        p.opacity = max(p.opacity, 0.55)
        return VStack(spacing: 4) {
            SpoonPreview(prefs: p, skin: SkinShelf.skin(id: summary.id), showZone: false)
                .frame(width: compact ? 88 : 112)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Palette.accent : .clear, lineWidth: 2.5))
            Text(summary.name).font(.caption2.weight(on ? .bold : .regular)).lineLimit(1)
                .foregroundStyle(on ? Palette.accent : .primary)
                .frame(width: compact ? 88 : 112)
        }
    }
}

/// 스킨 목록 (설정 › 가상 패드 › 스킨 › 관리…). 앱에 든 스킨과 내 스킨, 고르기·복제해서 고치기·내보내기·지우기, 파일에서 가져오기·새로 만들기
struct SkinLibraryView: View {
    @Binding var prefs: PadPrefs
    var defaultTarget: PadApplyTarget = .global
    @ObservedObject private var changes = SkinShelf.Changes.shared
    @State private var picking = false
    @State private var importing = false
    @State private var importResult: SkinShelf.ImportResult?
    @State private var message: String?
    @State private var designing: SkinDesigner.Start?
    @State private var sharing: ShareItem?
    @State private var deleting: SkinShelf.Summary?

    var body: some View {
        let list = SkinShelf.list()
        List {
            Section {
                Button { picking = true } label: { Label("파일에서 가져오기", systemImage: "square.and.arrow.down") }
                    .disabled(importing)
                Button { designing = .new(from: SpoonSkin.defaultID) } label: { Label("새로 만들기", systemImage: "plus.circle") }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("스킨 파일(.bingsuskin 또는 skin.json 이 든 zip)을 가져오거나, 아무 스킨이나 복제해서 색을 바꿔 보세요. 만드는 법은 빙수 안내 문서의 스킨 항목(docs/skins)에 있어요.")
            }
            Section("앱에 든 스킨") {
                ForEach(list.filter(\.isBundled)) { row($0) }
            }
            let mine = list.filter { !$0.isBundled }
            Section("내 스킨") {
                if mine.isEmpty { Text("아직 없어요").foregroundStyle(.secondary) }
                ForEach(mine) { row($0) }
            }
        }
        .navigationTitle("스킨")
        .navigationBarTitleDisplayMode(.inline)
        .background(GamePicker(isPresented: $picking, types: [.bingsuSkin, .zip]) { url in if let url { importFile(url) } }.frame(width: 0, height: 0))
        .sheet(item: $importResult) { r in
            SkinImportCard(result: r, defaultTarget: defaultTarget) { useSkin, useLayouts, chosenTarget in
                if useSkin || useLayouts {
                    SkinImportCard.apply(result: r, useSkin: useSkin, useLayouts: useLayouts, to: chosenTarget)
                    if chosenTarget == defaultTarget { prefs = chosenTarget.resolved }
                }
                importResult = nil
            }
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(item: $designing) { start in
            SkinDesigner(start: start, prefs: prefs) { savedID in
                designing = nil
                if let savedID { prefs.skin = savedID; message = "저장했어요" }
            }
        }
        .sheet(item: $sharing) { ShareSheet(items: [$0.url]) }
        .confirmationDialog("이 스킨을 지울까요?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { s in
            Button("\(s.name) 지우기", role: .destructive) {
                if prefs.effectiveSkin == s.id { prefs.skin = nil }
                SkinShelf.removeUser(s.id)
            }
        } message: { _ in Text("이 스킨을 쓰던 게임은 얼음 스킨으로 보여요.") }
    }

    private func row(_ s: SkinShelf.Summary) -> some View {
        let on = prefs.effectiveSkin == s.id
        return Button { prefs.skin = s.id == SpoonSkin.defaultID ? nil : s.id } label: {
            HStack(spacing: 12) {
                SpoonPreview(prefs: thumbPrefs(s.id), skin: SkinShelf.skin(id: s.id), showZone: false).frame(width: 96)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).font(.body.weight(on ? .semibold : .regular)).foregroundStyle(.primary)
                    if let note = s.note { Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    let credit = [s.author.map { "만든 사람 \($0)" }, s.license].compactMap { $0 }.joined(separator: " · ")
                    if !credit.isEmpty { Text(credit).font(.caption2).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 4)
                if on { Image(systemName: "checkmark").foregroundStyle(Palette.accent) }
            }
        }
        .contextMenu { actions(s) }
        .swipeActions(edge: .trailing) {
            if !s.isBundled { Button(role: .destructive) { deleting = s } label: { Label("삭제", systemImage: "trash") } }
            Button { export(s) } label: { Label("내보내기", systemImage: "square.and.arrow.up") }.tint(Palette.accent)
        }
        .swipeActions(edge: .leading) {
            Button { designing = .copy(of: s.id) } label: { Label("복제", systemImage: "plus.square.on.square") }.tint(.indigo)
        }
    }

    @ViewBuilder private func actions(_ s: SkinShelf.Summary) -> some View {
        Button { prefs.skin = s.id == SpoonSkin.defaultID ? nil : s.id } label: { Label("고르기", systemImage: "checkmark.circle") }
        Button { designing = .copy(of: s.id) } label: { Label("복제해서 고치기", systemImage: "plus.square.on.square") }
        if !s.isBundled { Button { designing = .edit(s.id) } label: { Label("고치기", systemImage: "slider.horizontal.3") } }
        Button { export(s) } label: { Label("내보내기", systemImage: "square.and.arrow.up") }
        if !s.isBundled { Button(role: .destructive) { deleting = s } label: { Label("삭제", systemImage: "trash") } }
    }

    private func thumbPrefs(_ id: String) -> PadPrefs {
        var p = prefs
        p.skin = id
        if p.kind == .oneHand { p.kind = .simple }
        p.opacity = max(p.opacity, 0.55)
        return p
    }

    private func export(_ s: SkinShelf.Summary) {
        do { sharing = ShareItem(url: try SkinShelf.exportZip(id: s.id)) } catch { message = "내보내지 못했어요: \(error.localizedDescription)" }
    }

    private func importFile(_ url: URL) {
        importing = true
        message = nil
        Task.detached(priority: .userInitiated) {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() }; Delivery.removeInboxCopy(url) }
            let r = Result { try SkinShelf.importZip(at: url) }
            await MainActor.run {
                importing = false
                switch r {
                case .success(let res): importResult = res
                case .failure(let e): message = "가져오지 못했어요: " + ((e as? SkinShelf.Rejection)?.reason ?? e.localizedDescription)
                }
            }
        }
    }
}

/// 파일에서 `.bingsuskin` 을 골라 이 자리(전역 또는 이 게임)에 적용하는 흐름 (빌드 56).
/// `isPresented` 를 켜면 파일 고르기 → 가져오기 카드까지 이어진다. 설정·이 게임 설정·일시정지의
/// "스킨·배치 주고받기" 메뉴가 같이 쓴다 (화면에 줄을 더 쓰지 않으려고 뷰가 아니라 수식어로 둔다)
struct SkinImportFlow: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var prefs: PadPrefs
    /// 가져온 것을 기본으로 적용할 곳 (가져오기 카드에서 바꿀 수 있다)
    var target: PadApplyTarget = .global

    @State private var result: SkinShelf.ImportResult?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .background(GamePicker(isPresented: $isPresented, types: [.bingsuSkin, .zip]) { url in if let url { load(url) } }
                .frame(width: 0, height: 0))
            .sheet(item: $result) { r in
                SkinImportCard(result: r, defaultTarget: target) { useSkin, useLayouts, chosen in
                    if useSkin || useLayouts {
                        SkinImportCard.apply(result: r, useSkin: useSkin, useLayouts: useLayouts, to: chosen)
                        if chosen == target { reread() }
                    }
                    result = nil
                }
                .presentationDetents([.medium, .large])
            }
            .alert("가져오지 못했어요", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("확인", role: .cancel) {}
            } message: { Text(failure ?? "") }
    }

    /// 적용한 곳이 이 화면의 설정과 같으면 다시 읽어 와 화면을 맞춘다
    private func reread() { prefs = target.resolved }

    private func load(_ url: URL) {
        Task.detached(priority: .userInitiated) {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() }; Delivery.removeInboxCopy(url) }
            let r = Result { try SkinShelf.importZip(at: url) }
            await MainActor.run {
                switch r {
                case .success(let res): result = res
                case .failure(let e): failure = (e as? SkinShelf.Rejection)?.reason ?? e.localizedDescription
                }
            }
        }
    }
}

extension View {
    /// 스킨·배치 파일 가져오기 (`SkinImportFlow`)
    func skinImport(isPresented: Binding<Bool>, prefs: Binding<PadPrefs>, target: PadApplyTarget = .global) -> some View {
        modifier(SkinImportFlow(isPresented: isPresented, prefs: prefs, target: target))
    }
}


/// 배치 코드 넣기 (2026-12-05): 글자 칸에 붙여 넣고 읽으면 같은 시트 안에서 가져오기 카드로 넘어간다.
/// "스킨·배치 주고받기" 메뉴 셋(설정·이 게임 설정·일시정지)이 같이 쓴다
struct PadCodeImportFlow: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var prefs: PadPrefs
    var target: PadApplyTarget = .global

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            PadCodeSheet(defaultTarget: target) { r, useSkin, useLayouts, chosen in
                if let r, useSkin || useLayouts {
                    SkinImportCard.apply(result: r, useSkin: useSkin, useLayouts: useLayouts, to: chosen)
                    if chosen == target { prefs = target.resolved }
                }
                isPresented = false
            }
            .presentationDetents([.medium, .large])
        }
    }
}

private struct PadCodeSheet: View {
    var defaultTarget: PadApplyTarget
    let onDone: (SkinShelf.ImportResult?, Bool, Bool, PadApplyTarget) -> Void
    @State private var text = ""
    @State private var failure: String?
    @State private var result: SkinShelf.ImportResult?
    @FocusState private var focused: Bool

    var body: some View {
        if let result {
            SkinImportCard(result: result, defaultTarget: defaultTarget) { s, l, t in onDone(result, s, l, t) }
        } else {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("받은 배치 코드를 붙여 넣어요. BS2- 로 시작해요.")
                        .font(.footnote).foregroundStyle(.secondary)
                    TextEditor(text: $text)
                        .font(.system(.caption, design: .monospaced))
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($focused)
                        .frame(minHeight: 110)
                        .padding(6)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10))
                    if let failure {
                        Text(failure).font(.footnote).foregroundStyle(.orange)
                    }
                    HStack {
                        PasteButton(payloadType: String.self) { s in
                            if let first = s.first { text = first; read() }
                        }
                        .labelStyle(.titleAndIcon)
                        Spacer()
                        Button("읽기", action: read)
                            .buttonStyle(.borderedProminent).tint(Palette.accent)
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Spacer(minLength: 0)
                }
                .padding(20)
                .navigationTitle("배치 코드 넣기")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { onDone(nil, false, false, defaultTarget) } } }
            }
        }
    }

    private func read() {
        do {
            let (layouts, skin) = try PadCode.read(text)
            let s = SkinShelf.skin(id: skin ?? SpoonSkin.defaultID)
            result = SkinShelf.ImportResult(id: s.id, name: s.name, replaced: false, installed: skin != nil,
                                            layouts: layouts, warnings: [], fromCode: true)
            failure = nil
        } catch {
            failure = (error as? SkinShelf.Rejection)?.reason ?? error.localizedDescription
        }
    }
}

extension PadCode {
    /// 지금 설정의 배치를 코드로 만들어 클립보드에 넣고, 알림에 쓸 글을 돌려준다
    @MainActor
    static func copy(_ layouts: [String: PadArrangement], skin: String?) -> String {
        guard let code = make(layouts: layouts, skin: skin) else {
            return "직접 바꾼 배치가 없어서 만들 코드가 없어요. 배치 편집에서 자리를 바꾼 뒤 다시 복사해 주세요."
        }
        UIPasteboard.general.string = code
        return "배치 코드(\(code.count)자)를 복사했어요. 메시지나 커뮤니티에 붙여 넣어 보내면, 받은 사람이 패드 › 받기에서 넣을 수 있어요."
    }
}

extension View {
    /// 배치 코드 넣기 (`PadCodeImportFlow`)
    func padCodeImport(isPresented: Binding<Bool>, prefs: Binding<PadPrefs>, target: PadApplyTarget = .global) -> some View {
        modifier(PadCodeImportFlow(isPresented: isPresented, prefs: prefs, target: target))
    }
}

extension SkinShelf.ImportResult: Identifiable {}

/// 스킨을 가져온 결과: 넣었다는 알림 + 경고 + (배치가 들어 있으면) 같은 기종 확인 + 적용 대상(전역/게임) 고르기.
/// 게임 가져오기 화면과 스킨 목록이 같이 쓴다 (빌드 56)
struct SkinImportCard: View {
    let result: SkinShelf.ImportResult
    var defaultTarget: PadApplyTarget = .global
    /// (스킨 쓰기, 배치 쓰기, 적용할 곳). 둘 다 false = 나중에
    let onChoose: (Bool, Bool, PadApplyTarget) -> Void

    @EnvironmentObject private var menu: MenuBoardStore
    @State private var target: PadApplyTarget

    init(result: SkinShelf.ImportResult, defaultTarget: PadApplyTarget = .global,
         onChoose: @escaping (Bool, Bool, PadApplyTarget) -> Void) {
        self.result = result
        self.defaultTarget = defaultTarget
        self.onChoose = onChoose
        _target = State(initialValue: defaultTarget)
    }

    private var matchingLayouts: [String: PadArrangement] {
        result.layouts.map { PadArrangement.matchingIdiom($0) } ?? [:]
    }

    private var mismatchLabel: String? {
        result.layouts.flatMap { PadArrangement.mismatchedIdiomLabel($0) }
    }

    private var currentIdiomLabel: String {
        SpoonLayout.currentIdiom == .pad ? "iPad" : "iPhone"
    }

    private var canApplySomething: Bool {
        result.installed || !matchingLayouts.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: result.fromCode ? "number.square.fill" : "paintpalette.fill").font(.system(size: 40)).foregroundStyle(Palette.accent)
                Text(title).font(.title3.bold()).multilineTextAlignment(.center)
                SpoonPreview(prefs: previewPrefs, skin: SkinShelf.skin(id: result.id), showZone: false)
                    .frame(maxWidth: 320)
                if !result.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("일부는 빼고 넣었어요").font(.subheadline.weight(.semibold))
                        ForEach(result.warnings, id: \.self) { Text("· " + $0).font(.caption).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                }
                if let mismatch = mismatchLabel {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("이 배치는 \(mismatch)용이에요. \(currentIdiomLabel)에서는 적용할 수 없고"
                             + (result.installed ? " 스킨만 쓸 수 있어요." : " 같은 기종(\(mismatch))에서만 쓸 수 있어요."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                }
                if canApplySomething {
                    HStack {
                        Text("적용할 곳").font(.subheadline)
                        Spacer()
                        Picker("적용할 곳", selection: $target) {
                            Text("모든 게임 (기본 패드)").tag(PadApplyTarget.global)
                            ForEach(menu.dishes) { dish in
                                Text(dish.title).tag(PadApplyTarget.dish(dish.id))
                            }
                        }
                        .labelsHidden()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                }
                if !matchingLayouts.isEmpty {
                    Text(result.fromCode ? "이 배치를 쓸까요? (\(Self.layoutSummary(matchingLayouts)))"
                                         : "이 파일에 든 배치도 쓸까요? (\(Self.layoutSummary(matchingLayouts)))")
                        .font(.subheadline).multilineTextAlignment(.center)
                    if result.fromCode, result.installed {
                        Button { onChoose(true, true, target) } label: { Text("배치와 스킨 '\(result.name)' 쓰기").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Palette.accent)
                        Button { onChoose(false, true, target) } label: { Text("배치만 쓰기").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                    } else if result.installed {
                        Button { onChoose(true, true, target) } label: { Text("스킨과 배치 쓰기").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Palette.accent)
                        Button { onChoose(true, false, target) } label: { Text("스킨만 쓰기").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                    } else {
                        Button { onChoose(false, true, target) } label: { Text("배치 쓰기").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Palette.accent)
                    }
                } else if result.installed {
                    Button { onChoose(true, false, target) } label: { Text(mismatchLabel == nil ? "지금 쓰기" : "스킨만 쓰기").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(Palette.accent)
                }
                Button(canApplySomething ? "나중에" : "확인") { onChoose(false, false, target) }
            }
            .frame(maxWidth: 420)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private var previewPrefs: PadPrefs {
        var p = PadPrefs(opacity: 0.7, skin: result.id)
        if let kind = PadArrangement.inferredKind(from: matchingLayouts), kind != .oneHand { p.kind = kind }
        if !matchingLayouts.isEmpty { p.layouts = matchingLayouts }
        return p
    }

    private var title: String {
        if result.fromCode { return "배치 코드를 읽었어요" }
        if !result.installed { return "앱에 든 스킨 '\(result.name)'의 배치를 가져왔어요" }
        return "스킨 '\(result.name)'을 \(result.replaced ? "새 판으로 바꿨어요" : "넣었어요")"
    }

    /// 가져온 스킨·배치(같은 기종만)를 선택한 대상(전역 또는 특정 게임)에 반영한다 (빌드 56).
    /// 배치가 들었으면 내 패드로 넣고 그 자리가 그 패드를 가리키게 한다 (docs/pad-system/DESIGN.md). 스킨만이면 그 자리의 스킨을 바꾼다
    @MainActor
    static func apply(result: SkinShelf.ImportResult, useSkin: Bool, useLayouts: Bool, to target: PadApplyTarget) {
        let matched = useLayouts ? (result.layouts.map { PadArrangement.matchingIdiom($0) } ?? [:]) : [:]
        let lib = PadLibrary.shared
        var n = target.resolved
        if !matched.isEmpty {
            let kind = PadArrangement.inferredKind(from: matched)
                ?? matched.keys.sorted().compactMap(PadArrangement.kind(of:)).first ?? .simple
            let keys = PadLibrary.keys(kind, idiom: SpoonLayout.currentIdiom)
            let p = PadPreset(name: lib.uniqueName(result.fromCode ? lib.suggestedName("받은 패드") : "\(result.name) 배치"), kind: kind,
                              idiom: PadLibrary.tag(SpoonLayout.currentIdiom), layouts: matched.filter { keys.contains($0.key) },
                              skin: useSkin ? result.id : nil)
            lib.add(p, force: true)
            n.pad = p.id
            n.kind = kind
        } else if useSkin, result.installed {
            n.skin = result.id == SpoonSkin.defaultID ? nil : result.id
        }
        target.write(n)
    }

    /// "가로 · 기본 외 1개"
    static func layoutSummary(_ l: [String: PadArrangement]) -> String {
        let keys = l.keys.sorted()
        guard let first = keys.first else { return "" }
        return PadArrangement.keyTitle(first) + (keys.count > 1 ? " 외 \(keys.count - 1)개" : "")
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// 공유 시트 (내보낸 .bingsuskin)
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

extension PadApplyTarget {
    /// 이 자리의 저장값 (패드 id 를 풀지 않은 것). 게임이 모든 게임과 같으면 전역 값
    @MainActor var stored: PadPrefs {
        switch self {
        case .global: return PadPrefs.global()
        case .dish(let id): return DishPrefsStore.shared.storedPad(for: id)
        }
    }
    /// 이 자리에서 지금 쓰는 값 (풀린 값)
    @MainActor var resolved: PadPrefs { PadLibrary.shared.resolve(stored) }
    /// 풀린 값을 이 자리에 쓴다 (게임이면 이 게임만 따로가 된다)
    @MainActor func write(_ p: PadPrefs) {
        switch self {
        case .global: PadLibrary.shared.setGlobal(p)
        case .dish(let id): DishPrefsStore.shared.setPad(p, for: id)
        }
    }
}

/// 패드 고르기 (docs/pad-system/DESIGN.md, 2026-12-05): 내 패드와 빙수 기본 다섯. 누르면 바로 바뀐다.
/// 설정(모든 게임)·이 게임 설정·일시정지에서 시트로 연다. `prefs` 는 풀린 값이고, 바인딩이 저장할 때 흡수한다
struct PadPickerView: View {
    @Binding var prefs: PadPrefs
    var target: PadApplyTarget = .global
    /// 맨 위 작은 글: "모든 게임에 적용돼요" / "포켓몬 레조넌스에만 적용돼요"
    var targetTitle: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = PadLibrary.shared
    @ObservedObject private var store = DishPrefsStore.shared

    @State private var renaming: PadPreset?
    @State private var nameText = ""
    @State private var notice: String?
    @State private var deleting: PadPreset?
    @State private var sharing: ShareItem?

    private var mine: [PadPreset] { library.presets() }
    private var currentID: String { library.current(prefs).id }
    /// 이 자리의 기본 스킨 (스킨을 정하지 않은 패드가 따르는 것)
    private var baseSkin: String? { target.stored.skin }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { copyCurrent() } label: { Label("지금 패드를 복제", systemImage: "plus.square.on.square") }
                    NavigationLink { PadReceiveView(prefs: $prefs, onUse: { dismiss() }) } label: {
                        LabeledContent { Text("코드 · 파일") } label: { Label("받기", systemImage: "tray.and.arrow.down") }
                    }
                    // 공유가 꾹 누르기 안에만 있으면 안 보인다: 지금 패드 보내기를 한 줄로 (사용자 2026-12-05)
                    PadShareMenu(prefs: $prefs, target: target, receive: false) {
                        LabeledContent { Text("코드 · 파일") } label: { Label("보내기", systemImage: "square.and.arrow.up") }
                    }
                } footer: {
                    Text("\(targetTitle). 누르면 바로 바뀌어요.")
                }
                Section {
                    SkinPicker(prefs: $prefs, target: target)
                } header: {
                    Text("스킨")
                } footer: {
                    Text(library.isBuiltin(prefs) ? "빙수 기본 패드는 여기서 고른 스킨으로 보여요."
                                                  : "'\(library.current(prefs).name)' 패드에 저장돼요.")
                }
                Section("내 패드") {
                    if mine.isEmpty {
                        Text("아직 없어요. 빙수 기본 패드를 복제하거나 배치 편집에서 고치면 여기에 생겨요.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(mine) { row($0) }
                        .onMove { library.move(from: $0, to: $1) }
                }
                Section("빙수 기본") {
                    ForEach(PadLibrary.builtins) { row($0) }
                }
            }
            .navigationTitle("패드")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
                if mine.count > 1 { ToolbarItem(placement: .topBarLeading) { EditButton() } }
            }
            .alert("이름 바꾸기", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("이름", text: $nameText)
                Button("저장") { if let r = renaming { library.rename(r.id, to: nameText) }; renaming = nil }
                Button("취소", role: .cancel) { renaming = nil }
            }
            .alert("패드", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("확인", role: .cancel) {}
            } message: { Text(notice ?? "") }
            .confirmationDialog("이 패드를 지울까요?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { p in
                Button("'\(p.name)' 지우기", role: .destructive) { library.remove(p.id) }
            } message: { p in Text(deleteNote(p)) }
            .sheet(item: $sharing) { ShareSheet(items: [$0.url]) }
        }
    }

    private func row(_ p: PadPreset) -> some View {
        let builtin = PadLibrary.builtinKind(p.id) != nil
        let on = p.id == currentID
        return Button { choose(p) } label: {
            HStack(spacing: 12) {
                SpoonPreview(prefs: previewPrefs(p), showZone: false)
                    .frame(width: p.kind == .oneHand ? 44 : 96)
                    .frame(width: 96)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    Text(note(p)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                if on {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent).accessibilityLabel("쓰는 중")
                } else if builtin {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary).accessibilityLabel("고칠 수 없음")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !builtin {
                Button { notice = PadCode.copy(p.layouts, skin: p.skin ?? baseSkin ?? SpoonSkin.defaultID) } label: { Label("코드 복사", systemImage: "doc.on.doc") }
                Button { share(p) } label: { Label("파일로 공유", systemImage: "square.and.arrow.up") }
                Divider()
                Button { nameText = p.name; renaming = p } label: { Label("이름 바꾸기", systemImage: "pencil") }
            }
            Button { library.duplicate(p, name: builtin ? "\(p.name) (내 배치)" : nil) } label: { Label("복제", systemImage: "plus.square.on.square") }
            if !builtin {
                Divider()
                Button(role: .destructive) { deleting = p } label: { Label("지우기", systemImage: "trash") }
            }
        }
        .swipeActions(edge: .trailing) {
            if !builtin {
                Button(role: .destructive) { deleting = p } label: { Label("지우기", systemImage: "trash") }
                Button { nameText = p.name; renaming = p } label: { Label("이름", systemImage: "pencil") }.tint(.gray)
            }
        }
    }

    private func choose(_ p: PadPreset) {
        var n = prefs
        n.pad = p.id
        n.kind = p.kind
        prefs = n
    }

    /// 지금 패드를 복제해 그것으로 바꾼다
    private func copyCurrent() {
        let cur = library.current(prefs)
        let builtin = PadLibrary.builtinKind(cur.id) != nil
        let id = library.duplicate(cur, name: builtin ? "\(cur.name) (내 배치)" : nil)
        var n = prefs
        n.pad = id
        prefs = n
    }

    private func previewPrefs(_ p: PadPreset) -> PadPrefs {
        var q = prefs
        q.pad = nil
        q.kind = p.kind
        q.layouts = p.layouts.isEmpty ? nil : p.layouts
        q.skin = p.skin.map { $0 == SpoonSkin.defaultID ? nil : $0 } ?? baseSkin
        q.opacity = max(q.opacity, 0.6)
        return q
    }

    /// "기본 바탕 · 네온 · 모든 게임 · 게임 2개"
    private func note(_ p: PadPreset) -> String {
        if let k = PadLibrary.builtinKind(p.id) { return PadLibrary.builtinNote(k) }
        // 스킨을 정하지 않은 패드는 이 자리의 기본 스킨을 따른다: 그 이름을 보인다
        let skin = SkinShelf.skin(id: p.skin ?? baseSkin ?? SpoonSkin.defaultID).name
        let u = library.users(of: p.id)
        var parts = ["\(p.kind.shortLabel) 바탕", skin]
        if u.global { parts.append("모든 게임") }
        if u.games > 0 { parts.append("게임 \(u.games)개") }
        if !u.global && u.games == 0 { parts.append("아직 안 씀") }
        return parts.joined(separator: " · ")
    }

    private func deleteNote(_ p: PadPreset) -> String {
        let u = library.users(of: p.id)
        var s: [String] = []
        if u.games > 0 { s.append("이 패드를 쓰던 게임 \(u.games)개는 모든 게임과 같은 패드로 돌아가요.") }
        if u.global { s.append("모든 게임은 빙수 기본 '\(p.kind.shortLabel)' 패드로 바뀌어요.") }
        return s.isEmpty ? "지운 패드는 되돌릴 수 없어요." : s.joined(separator: " ")
    }

    private func share(_ p: PadPreset) {
        do {
            sharing = ShareItem(url: try SkinShelf.exportZip(id: p.skin ?? baseSkin ?? SpoonSkin.defaultID,
                                                             layouts: p.layouts.isEmpty ? nil : p.layouts, nameSuffix: p.name))
        } catch {
            notice = "공유하지 못했어요: " + ((error as? SkinShelf.Rejection)?.reason ?? error.localizedDescription)
        }
    }
}

/// 레이아웃 칸: 빙수 기본 다섯과 내 레이아웃을 칸으로 늘어놓고, 누르면 바로 바뀐다. 아래 한 줄에 추가·배치 편집·공유.
/// 패드 고르기 시트는 누르면 무엇이 바뀌는지 안 보이고 한 번 더 들어가야 해서, 예전 종류 칸처럼 그 자리에서 고르게 한다
/// (사용자 2026-12-05). 이름 바꾸기·지우기는 내 레이아웃 칸을 꾹 누르면, 스킨과 전체 목록은 "목록" 칸에서.
struct PadLayoutStrip: View {
    @Binding var prefs: PadPrefs
    var target: PadApplyTarget
    /// 목록 시트 맨 위 작은 글
    var targetTitle: String
    /// 배치 편집 열기. nil 이면 추가·배치 편집 버튼을 숨긴다
    var onEdit: (() -> Void)?
    /// 컨트롤러 초점이 가 있는 기본 칸 (일시정지)
    var focusKind: PadKind? = nil
    @ObservedObject private var library = PadLibrary.shared
    @State private var showList = false
    @State private var confirmCopy = false
    @State private var renaming: PadPreset?
    @State private var nameText = ""
    @State private var deleting: PadPreset?

    var body: some View {
        let cur = library.current(prefs)
        let mine = library.presets()
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(PadKind.allCases, id: \.self) { k in
                    Button { choose(PadLibrary.builtin(k)) } label: { PadKindThumb(kind: k, on: cur.id == PadLibrary.builtinID(k)) }
                        .buttonStyle(.plain)
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Palette.accent, lineWidth: focusKind == k ? 2.5 : 0).padding(-4).allowsHitTesting(false))
                        .accessibilityLabel("레이아웃 \(k.label)")
                        .accessibilityAddTraits(cur.id == PadLibrary.builtinID(k) ? .isSelected : [])
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(mine) { m in
                        Button { choose(m) } label: { chip(m.name, on: cur.id == m.id) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { nameText = m.name; renaming = m } label: { Label("이름 바꾸기", systemImage: "pencil") }
                                Button { library.duplicate(m) } label: { Label("복제", systemImage: "plus.square.on.square") }
                                Button(role: .destructive) { deleting = m } label: { Label("지우기", systemImage: "trash") }
                            }
                            .accessibilityAddTraits(cur.id == m.id ? .isSelected : [])
                    }
                    Button { showList = true } label: { chip(mine.isEmpty ? "목록 · 스킨" : "목록", on: false, icon: "ellipsis") }
                        .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                if let onEdit {
                    Button { add(then: onEdit) } label: { action("추가", "plus") }
                        .disabled(library.isFull)
                    Button { if library.isBuiltin(prefs) { confirmCopy = true } else { onEdit() } } label: { action("배치 편집", "hand.draw") }
                }
                PadShareMenu(prefs: $prefs, target: target) { action("공유", "square.and.arrow.up") }
            }
            .buttonStyle(.bordered).menuStyle(.button).tint(Palette.accent)
        }
        .sheet(isPresented: $showList) { PadPickerView(prefs: $prefs, target: target, targetTitle: targetTitle) }
        .alert("'\(cur.name)'".withObjectParticle + " 복제해서 고칠까요?", isPresented: $confirmCopy) {
            Button("복제해서 고치기") { if let onEdit { add(then: onEdit) } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("빙수 기본 레이아웃은 그대로 두고, 복제한 것을 고쳐요.")
        }
        .alert("이름 바꾸기", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("이름", text: $nameText)
            Button("저장") { if let r = renaming { library.rename(r.id, to: nameText) }; renaming = nil }
            Button("취소", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("이 레이아웃을 지울까요?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { p in
            Button("'\(p.name)' 지우기", role: .destructive) { library.remove(p.id) }
        } message: { _ in Text("지운 레이아웃은 되돌릴 수 없어요.") }
    }

    private func chip(_ name: String, on: Bool, icon: String? = nil) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(name).lineLimit(1)
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.vertical, 9).padding(.horizontal, 12)
        .foregroundStyle(on ? Color.white : Palette.syrup)
        .background(on ? Palette.accent : Palette.sky, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func action(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity).padding(.vertical, 2)
    }

    private func choose(_ p: PadPreset) {
        var n = prefs
        n.pad = p.id
        n.kind = p.kind
        prefs = n
    }

    /// 지금 레이아웃을 복제해 그것으로 바꾸고 배치 편집을 연다
    private func add(then edit: () -> Void) {
        let cur = library.current(prefs)
        var n = prefs
        n.pad = library.duplicate(cur, name: library.isBuiltin(prefs) ? "\(cur.name) (내 배치)" : nil)
        prefs = n
        edit()
    }
}

/// "주고받기" 메뉴: 지금 패드를 코드·파일로 보내거나, 받기를 연다. 패드 고르기 시트 안(꾹 누르기)에만 있으면
/// 공유할 수 있다는 것이 안 보여서 설정·일시정지에 한 줄로 꺼내 둔다 (사용자 2026-12-05)
struct PadShareMenu<L: View>: View {
    @Binding var prefs: PadPrefs
    var target: PadApplyTarget
    /// 받기도 메뉴에 넣을지 (패드 고르기 시트에는 받기 줄이 따로 있다)
    var receive = true
    @ViewBuilder var label: () -> L
    @ObservedObject private var library = PadLibrary.shared
    @State private var notice: String?
    @State private var sharing: ShareItem?
    @State private var receiving = false

    var body: some View {
        let cur = library.current(prefs)
        let builtin = library.isBuiltin(prefs)
        let skin = cur.skin ?? target.stored.skin ?? SpoonSkin.defaultID
        Menu {
            Section(builtin ? "빙수 기본 패드는 복제하면 보낼 수 있어요" : "'\(cur.name)' 보내기") {
                Button { notice = PadCode.copy(cur.layouts, skin: skin) } label: { Label("코드 복사", systemImage: "doc.on.doc") }
                    .disabled(builtin)
                Button {
                    do {
                        sharing = ShareItem(url: try SkinShelf.exportZip(id: skin, layouts: cur.layouts.isEmpty ? nil : cur.layouts, nameSuffix: cur.name))
                    } catch {
                        notice = "공유하지 못했어요: " + ((error as? SkinShelf.Rejection)?.reason ?? error.localizedDescription)
                    }
                } label: { Label("파일로 공유", systemImage: "square.and.arrow.up") }
                    .disabled(builtin)
            }
            if receive {
                Button { receiving = true } label: { Label("받기 (코드 · 파일)", systemImage: "tray.and.arrow.down") }
            }
        } label: { label() }
        .alert("패드", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .sheet(item: $sharing) { ShareSheet(items: [$0.url]) }
        .sheet(isPresented: $receiving) {
            NavigationStack {
                PadReceiveView(prefs: $prefs, onUse: { receiving = false })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { receiving = false } } }
            }
        }
    }
}

/// 패드 › 받기: 배치 코드나 스킨 파일(.bingsuskin)을 읽어 미리 보고, 목록에 넣는다 (써 보기를 고르면 바로 바꾼다)
struct PadReceiveView: View {
    @Binding var prefs: PadPrefs
    /// 써 보기로 바꾼 뒤 (패드 시트를 닫는다)
    var onUse: () -> Void
    @ObservedObject private var library = PadLibrary.shared

    private enum Source: Hashable { case code, file }
    private struct Found { var kind: PadKind; var layouts: [String: PadArrangement]; var skin: String?; var note: String? }

    @State private var source: Source = .code
    @State private var text = ""
    @State private var picking = false
    @State private var loading = false
    @State private var failure: String?
    @State private var done: String?
    @State private var found: Found?
    @State private var name = ""

    var body: some View {
        Form {
            Section {
                Picker("받을 것", selection: $source) {
                    Text("코드").tag(Source.code)
                    Text("파일").tag(Source.file)
                }
                .pickerStyle(.segmented)
            }
            if source == .code {
                Section {
                    TextField("BS2- 로 시작하는 코드", text: $text, axis: .vertical)
                        .font(.system(.caption, design: .monospaced))
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .lineLimit(3...6)
                    HStack {
                        PasteButton(payloadType: String.self) { s in
                            if let first = s.first { text = first; read() }
                        }
                        .labelStyle(.titleAndIcon)
                        Spacer()
                        Button("읽기", action: read)
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } footer: {
                    Text("받은 배치 코드를 붙여 넣어요. BS2- 로 시작해요.")
                }
            } else {
                Section {
                    Button { picking = true } label: { Label("파일 고르기", systemImage: "folder") }
                        .disabled(loading)
                } footer: {
                    Text("스킨 파일(.bingsuskin)을 골라요. 배치가 든 파일은 패드로, 스킨만 든 파일은 스킨 목록에 들어가요.")
                }
            }
            if let failure {
                Section { Text(failure).font(.footnote).foregroundStyle(.orange) }
            }
            if let done {
                Section { Text(done).font(.footnote) }
            }
            if let f = found {
                Section("읽은 패드") {
                    SpoonPreview(prefs: preview(f), showZone: false)
                        .frame(maxWidth: 320)
                        .frame(maxWidth: .infinity)
                    LabeledContent("이름") {
                        TextField("이름", text: $name).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("바탕 · 스킨", value: "\(f.kind.shortLabel) · \(f.skin.map { SkinShelf.skin(id: $0).name } ?? "기본 스킨")")
                    if let note = f.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Section {
                    Button { save(f, use: true) } label: { Text("목록에 넣고 써 보기").bold().frame(maxWidth: .infinity) }
                    Button { save(f, use: false) } label: { Text("넣기만").frame(maxWidth: .infinity) }
                } footer: {
                    Text("마음에 안 들면 패드 목록에서 원래 패드를 누르면 돼요.")
                }
            }
        }
        .navigationTitle("받기")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: source) { _, _ in failure = nil; done = nil }
        .background(GamePicker(isPresented: $picking, types: [.bingsuSkin, .zip]) { url in if let url { load(url) } }
            .frame(width: 0, height: 0))
    }

    private func read() {
        done = nil
        do {
            let (layouts, skin) = try PadCode.read(text)
            take(layouts, skin: skin, name: library.suggestedName("받은 패드"))
        } catch {
            found = nil
            failure = (error as? SkinShelf.Rejection)?.reason ?? error.localizedDescription
        }
    }

    /// 이 기기 종류의 배치 한 종류만 한 벌로
    private func take(_ layouts: [String: PadArrangement], skin: String?, name suggested: String) {
        let matched = PadArrangement.matchingIdiom(layouts)
        guard !matched.isEmpty else {
            found = nil
            failure = layouts.isEmpty ? "배치가 들어 있지 않아요."
                : "이 배치는 \(PadArrangement.mismatchedIdiomLabel(layouts) ?? "다른 기기")용이라 이 기기에서는 쓸 수 없어요."
            return
        }
        let kind = PadArrangement.inferredKind(from: matched)
            ?? matched.keys.sorted().compactMap(PadArrangement.kind(of:)).first ?? .simple
        let keys = PadLibrary.keys(kind, idiom: SpoonLayout.currentIdiom)
        let l = matched.filter { keys.contains($0.key) }
        found = Found(kind: kind, layouts: l, skin: skin,
                      note: l.count < matched.count ? "여러 종류가 섞여 있어서 \(kind.shortLabel) 배치만 넣어요." : nil)
        name = suggested
        failure = nil
    }

    private func load(_ url: URL) {
        loading = true
        failure = nil
        done = nil
        Task.detached(priority: .userInitiated) {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() }; Delivery.removeInboxCopy(url) }
            let r = Result { try SkinShelf.importZip(at: url) }
            await MainActor.run {
                loading = false
                SkinShelf.Changes.shared.bump()
                switch r {
                case .success(let res):
                    if let l = res.layouts, !l.isEmpty {
                        take(l, skin: res.id, name: library.uniqueName(res.name))
                        if found == nil, res.installed { failure = (failure ?? "") + " 스킨 '\(res.name)'은 스킨 목록에 넣었어요." }
                    } else {
                        found = nil
                        done = res.installed ? "스킨 " + "'\(res.name)'".withObjectParticle + " 스킨 목록에 넣었어요. 패드 › 스킨에서 고를 수 있어요."
                                             : "이 파일에는 배치가 없어요."
                    }
                case .failure(let e):
                    found = nil
                    failure = "가져오지 못했어요: " + ((e as? SkinShelf.Rejection)?.reason ?? e.localizedDescription)
                }
            }
        }
    }

    private func preview(_ f: Found) -> PadPrefs {
        var q = prefs
        q.pad = nil
        q.kind = f.kind
        q.layouts = f.layouts.isEmpty ? nil : f.layouts
        q.skin = f.skin.map { $0 == SpoonSkin.defaultID ? nil : $0 } ?? prefs.skin
        q.opacity = max(q.opacity, 0.6)
        return q
    }

    private func save(_ f: Found, use: Bool) {
        guard !library.isFull else {
            failure = "내 패드는 \(PadLibrary.maxPresets)개까지예요. 안 쓰는 패드를 지운 뒤 다시 넣어 주세요."
            return
        }
        let p = PadPreset(name: library.uniqueName(name), kind: f.kind, idiom: PadLibrary.tag(SpoonLayout.currentIdiom),
                          layouts: f.layouts, skin: f.skin)
        library.add(p)
        if use {
            var n = prefs
            n.pad = p.id
            n.kind = p.kind
            prefs = n
            onUse()
        } else {
            done = "'\(p.name)'".withObjectParticle + " 목록에 넣었어요."
            found = nil
            text = ""
        }
    }
}
