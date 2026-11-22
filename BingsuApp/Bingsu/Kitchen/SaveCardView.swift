import SwiftUI

/// 세이브 카드 한 장 (빌드 49). 상태 저장 목록(`ScoopListView`)과 세이브 파일 화면(`SaveFilesView`)이 같이 쓴다.
/// ┌사진┬ 장소(맵 이름)                       슬롯 1
/// │    │ 캐릭터 그림 · 플레이 1시간 23분      (Essentials: 트레이너 · 배지 N개, 포켓몬 아이콘)
/// └────┴ 어제 오후 3:12
/// 파일 이름은 보이지 않는다 (자세히 메뉴에서만). 정보는 `SaveCard.card` 가 고른다
struct SaveCardView: View {
    let dish: Dish
    let fileName: String
    let date: Date?
    /// 상태 저장 칸에 붙인 이름
    var name: String? = nil
    /// 즐겨찾기 칸: 칸 이름표에 별
    var starred = false
    /// 낮은 칸 (불러오기 목록): 사진·그림 작게, 시각을 플레이 시간 줄에
    var compact = false
    /// 있으면 오른쪽 위에 늘 별 단추 (불러오기 목록): 빈 별 ☆ 은 칸 이름표 옆, 즐겨찾기면 "★ 즐겨찾기" 이름표가 단추
    var onStar: (() -> Void)? = nil
    @State private var card: SaveCard.Card?

    private var label: String? { SaveCard.slotLabel(fileName) }

    var body: some View {
        HStack(alignment: .center, spacing: compact ? 10 : 12) {
            photo
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                if compact, let date {
                    // 불러오기 목록: 제목은 붙인 이름, 없으면 저장 시각. 그 아래 (이름이 있으면 시각 ·) 장소
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(givenName ?? SaveCard.when(date)).font(.headline).monospacedDigit().foregroundStyle(.primary).lineLimit(1)
                            .layoutPriority(1)
                        Spacer(minLength: 6)
                        if let onStar {
                            starButton(onStar)
                        } else if starred { badge("즐겨찾기") } else if let label { badge(label) }
                    }
                    place
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                        Spacer(minLength: 6)
                        if starred { badge("즐겨찾기") } else if let label, title != label { badge(label) }
                    }
                    if let name, !name.isEmpty, name != title {
                        Text(name).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    }
                }
                if let card, !card.chars.isEmpty || detail != nil {
                    HStack(spacing: 6) {
                        if !card.chars.isEmpty {
                            HStack(spacing: 1) {
                                ForEach(card.chars.indices, id: \.self) { i in sprite(card.chars[i], height: compact ? 22 : 30) }
                            }
                        }
                        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                if let card, !card.party.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(card.party.indices, id: \.self) { i in sprite(card.party[i], height: compact ? 22 : 28) }
                    }
                    .accessibilityLabel("포켓몬 \(card.party.count)마리")
                }
                if let date, !compact {
                    Text(SaveCard.when(date)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, compact ? 0 : 2)
        .task(id: "\(fileName)|\(date?.timeIntervalSince1970 ?? 0)") {
            let d = dish, n = fileName
            card = await Task.detached(priority: .userInitiated) { SaveCard.card(d, n) }.value
        }
    }

    private var givenName: String? { name.flatMap { $0.isEmpty ? nil : $0 } }

    /// 낮은 칸의 둘째 줄: 이름을 붙였으면 "저장 시각 · 장소", 아니면 장소
    private var place: some View {
        let map = card?.info?.map.flatMap { $0.isEmpty ? nil : $0 }
        let when = givenName != nil ? date.map(SaveCard.when) : nil
        // 별 단추가 오른쪽 위를 차지하면 칸 이름표("자동 저장"·"상태 저장 1")는 이 줄 끝에
        // 칸 번호("상태 저장 3")는 시각이 제목이라 빼고, 자동 저장·빠른 저장만
        let slot = onStar != nil ? label.flatMap { $0.hasPrefix("상태 저장") ? nil : $0 } : nil
        let parts = [when, map, slot].compactMap { $0 }
        return Text(parts.isEmpty ? (label ?? fileName) : parts.joined(separator: " · "))
            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
    }

    private var title: String {
        if let m = card?.info?.map, !m.isEmpty { return m }
        if let name, !name.isEmpty { return name }
        return label ?? fileName
    }

    private var detail: String? {
        guard let info = card?.info else { return nil }
        var parts: [String] = []
        if let t = info.trainer { parts.append(t) }
        if let b = info.badges, info.trainer != nil || !(info.party ?? []).isEmpty { parts.append("배지 \(b)개") }
        if let p = info.play, p > 0 { parts.append((parts.isEmpty ? "플레이 " : "") + SaveCard.playText(p)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var photo: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let p = card?.photo {
                Image(uiImage: p).resizable().scaledToFill()
            } else if let c = card?.chars.first {
                Image(uiImage: c).resizable().interpolation(.none).scaledToFit().padding(14)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: compact ? 84 : 104, height: compact ? 60 : 78)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }

    private func sprite(_ img: UIImage, height: CGFloat) -> some View {
        let w = img.size.height > 0 ? height * img.size.width / img.size.height : height
        return Image(uiImage: img).resizable().interpolation(.none).frame(width: w, height: height)
    }

    private func badge(_ t: String?) -> some View {
        let quick = t == "빠른 저장"
        return HStack(spacing: 3) {
            if starred { Image(systemName: "star.fill").font(.caption2.weight(.bold)) }
            if let t { Text(t) }
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(starred ? Self.starInk : quick ? Color.white : Color.secondary)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(starred ? AnyShapeStyle(Self.starFill) : quick ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Capsule())
        .fixedSize()
        .accessibilityLabel(t ?? "")
    }

    /// 즐겨찾기 단추: 즐겨찾기면 "★ 즐겨찾기" 이름표, 아니면 빈 별. 누르는 자리는 넉넉하게
    private func starButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if starred {
                    badge("즐겨찾기")
                } else {
                    Image(systemName: "star").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 26, height: 20)
                }
            }
            .padding(.vertical, 10).padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -10).padding(.trailing, -6)
        .accessibilityLabel(starred ? "즐겨찾기 빼기" : "즐겨찾기")
    }

    /// 즐겨찾기 별 색 (밝은·어두운 화면 둘 다 읽히는 호박색)
    static let starInk = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.8, blue: 0.3, alpha: 1)
                                                                                 : UIColor(red: 0.72, green: 0.45, blue: 0, alpha: 1) })
    static let starFill = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.75, blue: 0.1, alpha: 0.2)
                                                                                  : UIColor(red: 1, green: 0.78, blue: 0.1, alpha: 0.25) })
}
