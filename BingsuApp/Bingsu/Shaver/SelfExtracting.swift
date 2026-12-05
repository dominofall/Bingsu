import Foundation

/// 앞에 윈도우 실행 파일이 붙은 자동 압축 파일(한글 패치가 `.exe` 로 오는 경우)에서 zip 부분만 떼어 낸다.
///
/// **빙수는 어떤 파일도 실행하지 않는다.** 여기서 하는 일은 파일 뒤쪽 바이트를 그대로 복사하는 것뿐이고,
/// 떼어 낸 zip 은 평소와 같이 `SafeUnzip` 의 검사(경로 탈출·심볼릭 링크·크기·CRC)를 거친다.
///
/// 원리: zip 은 파일 끝의 EOCD(끝 표시)에 "중앙 디렉터리가 몇 바이트째에서 시작하는지"를 적어 둔다.
/// 앞에 실행 파일을 붙이면 그 숫자가 붙은 만큼 어긋나는데(ZIPFoundation 은 이 어긋남을 보정하지 않아 항목이 0개로 읽힌다),
/// 실제 위치와 적힌 위치의 **차이가 곧 앞에 붙은 크기**다. 그만큼 잘라 내면 평범한 zip 이 된다.
///
/// 되는 것: 뒤에 zip 이 붙은 자동 압축(7-Zip 의 zip SFX, 직접 만든 복사기 — 실측: Xenoverse 한글 패치).
/// 안 되는 것: 7z·rar 가 붙은 자동 압축, NSIS·Inno Setup 설치 프로그램 (압축 방식이 달라 해독기가 따로 필요하다).
/// 이때는 무엇인지 알려 주고 멈춘다 — 조용히 실패하지 않는 것이 이 코드의 절반이다.
///
/// 임시 기능(2026-11-29, 사용자 지시). 영구 기능으로 둘지는 저장·번역 빌드에서 정한다.
enum SelfExtracting {
    enum Kind {
        /// 앞 `prefix` 바이트가 실행 파일이고 그 뒤는 평범한 zip
        case zipTail(prefix: UInt64)
        /// 우리가 풀 수 없는 설치 프로그램·압축 방식 (사람이 읽을 이름)
        case installer(String)
        /// 손댈 것 없음 (평범한 zip 이거나 실행 파일이 아니다)
        case plain
    }

    /// EOCD 를 찾을 때 읽는 꼬리 크기 (zip 주석은 65535 바이트까지)
    private static let tailWindow: UInt64 = 66_000
    /// 설치 프로그램 지문을 찾을 때 훑는 앞부분 (설치 프로그램 껍데기는 이보다 크지 않다)
    private static let sniffWindow: UInt64 = 8 << 20
    private static let chunk = 4 << 20

    private static let zipLocal: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    private static let zipEmpty: [UInt8] = [0x50, 0x4B, 0x05, 0x06]
    private static let zipCentral: [UInt8] = [0x50, 0x4B, 0x01, 0x02]

    /// 파일이 zip 으로 시작하는가 (여기서 참이면 자동 압축을 볼 필요가 없다)
    static func startsAsZip(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        let head = Array((try? fh.read(upToCount: 4)) ?? Data())
        return head == zipLocal || head == zipEmpty
    }

    /// 무엇인지 본다. 파일을 고치지 않고 읽기만 한다
    static func peek(_ url: URL) -> Kind {
        guard let size = fileSize(url), size > 22, let fh = try? FileHandle(forReadingFrom: url) else { return .plain }
        defer { try? fh.close() }

        let isExe = (try? fh.read(upToCount: 2)).map { Array($0) == [0x4D, 0x5A] } ?? false   // "MZ"

        // 1) 꼬리에서 마지막 EOCD 찾기
        let tailLen = Int(min(size, tailWindow))
        guard let tail = read(fh, at: size - UInt64(tailLen), count: tailLen), tail.count == tailLen,
              let eocd = lastIndex(of: zipEmpty, in: tail) else { return sniff(fh, size: size, isExe: isExe) }

        // 2) EOCD 에 적힌 중앙 디렉터리 크기·위치
        let declaredSize = UInt64(u32(tail, eocd + 12))
        let declaredOffset = UInt64(u32(tail, eocd + 16))
        // zip64 (0xFFFFFFFF 로 적고 따로 기록) 는 다루지 않는다
        guard declaredSize != 0xFFFF_FFFF, declaredOffset != 0xFFFF_FFFF else { return sniff(fh, size: size, isExe: isExe) }

        // 3) 중앙 디렉터리의 실제 위치는 EOCD 바로 앞이다. 적힌 위치와의 차이가 앞에 붙은 크기
        let eocdAt = size - UInt64(tailLen) + UInt64(eocd)
        guard eocdAt >= declaredSize else { return sniff(fh, size: size, isExe: isExe) }
        let centralAt = eocdAt - declaredSize
        guard centralAt >= declaredOffset else { return sniff(fh, size: size, isExe: isExe) }
        let prefix = centralAt - declaredOffset
        guard prefix > 0 else { return .plain }   // 평범한 zip

        // 4) 정말 그 자리에서 zip 이 시작하는지 두 군데로 확인
        let atPrefix = Array(read(fh, at: prefix, count: 4) ?? Data())
        let atCentral = Array(read(fh, at: centralAt, count: 4) ?? Data())
        guard atPrefix == zipLocal || atPrefix == zipEmpty, atCentral == zipCentral else {
            return sniff(fh, size: size, isExe: isExe)
        }
        return .zipTail(prefix: prefix)
    }

    /// zip 부분만 `dir` 에 새 파일로 떼어 낸다. 원본은 건드리지 않는다
    static func unwrap(_ url: URL, prefix: UInt64, into dir: URL, isCancelled: () -> Bool = { false }) throws -> URL {
        let fm = FileManager.default
        guard let size = fileSize(url), prefix < size else { throw CocoaError(.fileReadCorruptFile) }
        let name = url.deletingPathExtension().lastPathComponent
        let out = dir.appendingPathComponent("\(name.isEmpty ? "patch" : name)-unwrapped.zip")
        try? fm.removeItem(at: out)
        guard fm.createFile(atPath: out.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: out)
        defer { try? output.close() }
        try input.seek(toOffset: prefix)
        var written: UInt64 = 0
        let total = size - prefix
        while written < total {
            if isCancelled() { try? fm.removeItem(at: out); throw CocoaError(.userCancelled) }
            // 읽은 덩어리(autorelease 된 Data)를 바로 비운다 — 안 그러면 파일 크기만큼 메모리에 쌓인다
            let n: Int = try autoreleasepool {
                guard let part = try input.read(upToCount: chunk), !part.isEmpty else { return 0 }
                try output.write(contentsOf: part)
                return part.count
            }
            if n == 0 { break }
            written += UInt64(n)
        }
        guard written == total else { try? fm.removeItem(at: out); throw CocoaError(.fileReadCorruptFile) }
        NSLog("[SelfExtracting] \(url.lastPathComponent): 앞 \(prefix) 바이트를 떼고 zip \(written) 바이트를 꺼냈어요")
        return out
    }

    // MARK: - 안쪽

    /// 뒤에 zip 이 없을 때, 무엇인지 지문으로 알아본다
    private static func sniff(_ fh: FileHandle, size: UInt64, isExe: Bool) -> Kind {
        let marks: [(bytes: [UInt8], name: String)] = [
            ([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C], "7-Zip 자동 압축 파일"),          // "7z¼¯'\u{1C}"
            (Array("Rar!\u{1A}\u{07}".utf8), "WinRAR 자동 압축 파일"),
            (Array("NullsoftInst".utf8), "NSIS 설치 프로그램"),
            (Array("Inno Setup".utf8), "Inno Setup 설치 프로그램"),
        ]
        let window = Int(min(size, sniffWindow))
        var at: UInt64 = 0
        var carry = Data()
        while at < UInt64(window) {
            let want = Int(min(UInt64(chunk), UInt64(window) - at))
            guard let part = read(fh, at: at, count: want), !part.isEmpty else { break }
            let hay = carry + part
            for mark in marks where hay.range(of: Data(mark.bytes)) != nil {
                return .installer(mark.name)
            }
            carry = Data(hay.suffix(32))   // 토막 경계에 걸친 지문
            at += UInt64(part.count)
        }
        return isExe ? .installer("윈도우 설치 프로그램") : .plain
    }

    private static func fileSize(_ url: URL) -> UInt64? {
        guard let n = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64 else { return nil }
        return n
    }

    private static func read(_ fh: FileHandle, at offset: UInt64, count: Int) -> Data? {
        guard count > 0, (try? fh.seek(toOffset: offset)) != nil else { return nil }
        return try? fh.read(upToCount: count)
    }

    private static func u32(_ d: Data, _ i: Int) -> UInt32 {
        let b = d.startIndex + i
        guard b + 3 < d.endIndex else { return 0 }
        return UInt32(d[b]) | UInt32(d[b + 1]) << 8 | UInt32(d[b + 2]) << 16 | UInt32(d[b + 3]) << 24
    }

    /// 뒤에서부터 찾는다 (zip 끝 표시는 파일 끝에 가까운 것이 맞는 것이다)
    private static func lastIndex(of needle: [UInt8], in hay: Data) -> Int? {
        guard hay.count >= needle.count else { return nil }
        let bytes = [UInt8](hay)
        var i = bytes.count - needle.count
        while i >= 0 {
            var same = true
            for k in 0..<needle.count where bytes[i + k] != needle[k] { same = false; break }
            if same { return i }
            i -= 1
        }
        return nil
    }
}
