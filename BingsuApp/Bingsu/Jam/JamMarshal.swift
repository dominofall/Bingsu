import Foundation

/// Ruby `Marshal` 값 하나. **게임 파일에서 글을 긁어오기 위한 것**이라
/// 되살리기(원래 객체로 복원)는 하지 않는다 — 걸어 다니며 문자열을 줍기만 한다
indirect enum RubyValue {
    case none                       // nil·true·false·Float·Bignum 등 글이 없는 것
    case int(Int)
    case string(String)
    case symbol(String)
    case array([RubyValue])
    case hash([(key: RubyValue, value: RubyValue)])
    /// `o` 객체. 이름은 `RPG::EventCommand` 처럼 클래스 이름, 키는 `@` 를 뗀 변수 이름
    case object(name: String, ivars: [String: RubyValue])
}

extension RubyValue {
    var asInt: Int? { if case .int(let n) = self { return n }; return nil }
    var asString: String? { if case .string(let s) = self { return s }; return nil }
    var asArray: [RubyValue]? { if case .array(let a) = self { return a }; return nil }

    subscript(_ key: String) -> RubyValue? {
        if case .object(_, let ivars) = self { return ivars[key] }
        if case .hash(let pairs) = self {
            return pairs.first { if case .symbol(let s) = $0.key { return s == key }; return false }?.value
        }
        return nil
    }
}

/// Ruby `Marshal` 읽기 — 해시·객체까지.
///
/// `RGSSProbe.MarshalReader` 는 **문자열·정수·배열까지만** 읽는다. 스크립트 파일
/// (`Scripts.rxdata`, 배열 안의 배열)을 꺼내는 데는 그걸로 충분했지만,
/// **대사는 전부 맵 파일 안에 있고** 맵은 객체(`o`)와 해시(`{`) 로 되어 있어 열리지 않았다.
/// 돌아가는 코드를 건드리지 않으려고 따로 둔다.
///
/// ## 꼭 맞춰야 하는 것 — 이어 가리킴(link)
///
/// Marshal 은 같은 객체가 두 번 나오면 두 번째는 **번호로만** 적는다(`@`). 심볼도 마찬가지(`;`).
/// 번호를 안 세면 그 자리의 글이 통째로 사라진다. 그래서 만드는 **차례대로** 자리를 잡아 두고
/// (아직 다 읽지 않았어도) 나중에 채운다. 자기 자신을 품는 모양은 `.none` 으로 둔다 —
/// 그런 자리에 대사가 들어 있지는 않다.
struct JamMarshal {
    struct Bad: Error {}

    private let b: [UInt8]
    private var i = 0
    private var symbols: [String] = []
    private var links: [RubyValue] = []

    private init(_ bytes: [UInt8]) { b = bytes }

    /// 파일 하나를 읽는다. 읽다 깨지면 `nil` — **한 파일이 이상해도 나머지는 긁는다**
    static func read(_ data: Data) -> RubyValue? {
        var r = JamMarshal([UInt8](data))
        guard r.b.count > 2, r.b[0] == 0x04, r.b[1] == 0x08 else { return nil }
        r.i = 2
        return try? r.value()
    }

    static func read(contentsOf url: URL) -> RubyValue? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return read(d)
    }

    // MARK: - 바이트

    private mutating func byte() throws -> UInt8 {
        guard i < b.count else { throw Bad() }
        defer { i += 1 }
        return b[i]
    }

    private mutating func take(_ n: Int) throws -> [UInt8] {
        guard n >= 0, i + n <= b.count else { throw Bad() }
        defer { i += n }
        return Array(b[i..<(i + n)])
    }

    /// Marshal 정수 (`w_long`)
    private mutating func int() throws -> Int {
        let c = Int(Int8(bitPattern: try byte()))
        if c == 0 { return 0 }
        if c > 4 { return c - 5 }
        if c < -4 { return c + 5 }
        let n = abs(c)
        var x = 0
        for k in 0..<n { x |= Int(try byte()) << (8 * k) }
        if c < 0 { x -= 1 << (8 * n) }
        return x
    }

    private mutating func text() throws -> String {
        let raw = try take(try int())
        // 게임 파일은 UTF-8 이 흔하지만 옛 일본 게임은 Shift-JIS, 한글판은 CP949 다
        return RGSSProbe.decodeText(Data(raw)) ?? ""
    }

    /// 심볼 — 처음 나오면 표에 넣고, `;` 는 그 번호를 가리킨다
    private mutating func symbol() throws -> String {
        switch try byte() {
        case 0x3A:                      // :
            let s = try text()
            symbols.append(s)
            return s
        case 0x3B:                      // ;
            let n = try int()
            guard n >= 0, n < symbols.count else { throw Bad() }
            return symbols[n]
        case 0x49:                      // I 로 감싼 심볼
            i -= 1
            _ = try byte()
            let s = try symbol()
            let n = try int()
            for _ in 0..<n { _ = try symbol(); _ = try value() }
            return s
        default: throw Bad()
        }
    }

    /// 자리를 먼저 잡고 번호를 돌려준다 (다 읽기 전에 자기를 가리킬 수 있다)
    private mutating func reserve() -> Int {
        links.append(.none)
        return links.count - 1
    }

    private mutating func fill(_ at: Int, _ v: RubyValue) -> RubyValue {
        links[at] = v
        return v
    }

    // MARK: - 값

    private mutating func value() throws -> RubyValue {
        switch try byte() {
        case 0x30: return .none                                   // 0  nil
        case 0x54: return .none                                   // T  true
        case 0x46: return .none                                   // F  false
        case 0x69: return .int(try int())                         // i

        case 0x3A, 0x3B:                                          // : ;  심볼
            i -= 1
            return .symbol(try symbol())

        case 0x22:                                                // "  문자열
            let at = reserve()
            return fill(at, .string(try text()))

        case 0x5B:                                                // [  배열
            let at = reserve()
            let n = try int()
            guard n >= 0, n < 1_000_000 else { throw Bad() }
            var a: [RubyValue] = []
            a.reserveCapacity(min(n, 4096))
            for _ in 0..<n { a.append(try value()) }
            return fill(at, .array(a))

        case 0x7B, 0x7D:                                          // { }  해시
            let withDefault = b[i - 1] == 0x7D
            let at = reserve()
            let n = try int()
            guard n >= 0, n < 1_000_000 else { throw Bad() }
            var pairs: [(key: RubyValue, value: RubyValue)] = []
            pairs.reserveCapacity(min(n, 4096))
            for _ in 0..<n {
                let k = try value()
                let v = try value()
                pairs.append((k, v))
            }
            if withDefault { _ = try value() }
            return fill(at, .hash(pairs))

        case 0x6F:                                                // o  객체
            let at = reserve()
            let name = try symbol()
            let n = try int()
            guard n >= 0, n < 10_000 else { throw Bad() }
            var ivars: [String: RubyValue] = [:]
            for _ in 0..<n {
                var key = try symbol()
                if key.hasPrefix("@") { key.removeFirst() }
                ivars[key] = try value()
            }
            return fill(at, .object(name: name, ivars: ivars))

        case 0x49:                                                // I  ivar 를 단 값 (주로 인코딩 붙은 문자열)
            let v = try value()
            let n = try int()
            for _ in 0..<n { _ = try symbol(); _ = try value() }
            return v

        case 0x40:                                                // @  이어 가리킴
            let n = try int()
            guard n >= 0, n < links.count else { throw Bad() }
            return links[n]

        case 0x75:                                                // u  _dump 로 적은 것 (Table·Color·Tone)
            let at = reserve()
            _ = try symbol()
            _ = try take(try int())
            return fill(at, .none)

        case 0x55:                                                // U  marshal_dump 로 적은 것
            let at = reserve()
            _ = try symbol()
            let v = try value()
            return fill(at, v)

        case 0x43:                                                // C  기본 클래스를 물려받은 것
            _ = try symbol()
            return try value()

        case 0x65:                                                // e  extend
            _ = try symbol()
            return try value()

        case 0x66:                                                // f  Float
            let at = reserve()
            _ = try take(try int())
            return fill(at, .none)

        case 0x6C:                                                // l  Bignum
            let at = reserve()
            _ = try byte()
            _ = try take(try int() * 2)
            return fill(at, .none)

        case 0x63, 0x6D:                                          // c Class · m Module
            let at = reserve()
            _ = try take(try int())
            return fill(at, .none)

        default: throw Bad()
        }
    }
}
