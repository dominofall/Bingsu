import Foundation

/// Essentials 게임에 **번역 파일을 읽히기** (docs/translate/patch-plan.md 3.3).
///
/// Essentials 는 `Settings::LANGUAGES` 가 비어 있으면 번역 파일을 아예 읽지 않는다
/// (Xenoverse eX 가 그렇다 — 목록이 주석 처리되어 있다). 게임 스크립트를 고치지 않기로 했으므로
/// preload 조각이 **한 번 불러 준다.** 그게 전부다 — 게임 메서드를 하나도 감싸지 않으므로
/// 빌드 54·56 에서 난 `prepend`·`alias` 무한 재귀가 생길 자리가 없다.
///
/// 번역 파일 자체는 `JamMessages.install` 이 게임을 켜기 직전에 쓴다.
enum JamLoader {

    static let scriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-jam-load.rb")

    // MARK: - 켜는 중 표시
    //
    // 번역 파일을 읽힌 판이 **켜다가 죽으면** 다음 판은 번역 없이 켠다. 게임을 못 켜게 만드는 것보다
    // 한글이 안 나오는 것이 낫다. 켜기 전에 표시를 남기고, Ruby 가 "돌고 있음" 을 넘기면 지운다

    private static func key(_ id: String) -> String { "bingsu.jamBooting." + id }

    /// 지난 판이 번역을 읽히다 끝까지 못 켜졌나. 물으면 표시는 지워진다 (한 판만 건너뛴다)
    static func tripped(_ id: String) -> Bool {
        let d = UserDefaults.standard
        guard d.bool(forKey: key(id)) else { return false }
        d.removeObject(forKey: key(id))
        return true
    }

    static func arm(_ id: String) { UserDefaults.standard.set(true, forKey: key(id)) }
    static func disarm(_ id: String) { UserDefaults.standard.removeObject(forKey: key(id)) }

    /// Ruby 가 넘긴 기록 한 줄이 "잘 돌고 있다"는 신호인가
    ///
    /// **"읽음" 만 넘어와도 된 것으로 본다.** 지키려는 것은 "번역 파일을 읽히는 일이 게임을 못 켜게 하는 경우" 이고,
    /// 읽음이 찍혔다면 그 부름은 탈 없이 돌아온 것이다. 처음에는 그 뒤 180프레임을 더 기다린 "돌고 있음" 만 봤는데,
    /// 켠 지 8초 안에 게임을 닫으면 표시가 남아 다음 판이 번역 없이 켜졌다 (2026-12-03 기기)
    static func isAlive(_ line: String) -> Bool { line.hasPrefix("돌고 있음") || line.hasPrefix("번역 파일 읽음") }

    // MARK: - Ruby 스크립트

    static let script = #"""
    # 빙수: Essentials 번역 파일을 한 번 읽힌다 (BrassBowlJam.swift · docs/translate/patch-plan.md 3.3).
    # **게임 메서드를 감싸지 않는다.** 게임이 원래 갖고 있는 번역 계층에 파일 이름만 알려 준다.
    #
    # 이 스크립트는 preload 라 게임 스크립트보다 먼저 돈다 — 그때는 `MessageTypes` 가 아직 없다.
    # 그래서 화면이 돌기 시작하면 6프레임마다 보다가, 생기면 부르고 그만둔다
    module BingsuJamLoad
      @n = 0
      @step = 0
      @at = 0
      class << self
        def note(msg)
          path = ENV["BINGSU_JAM_LOG"]
          return unless path
          File.open(path, "ab") { |f| f.write(msg.to_s + "\n") }
        rescue StandardError
        end

        # 읽혔는지 들여다본다 (기록용). 못 보면 `?`
        def state
          m = MessageTypes.class_variable_get(:@@messages)
          c = m.instance_variable_get(:@core_messages)
          g = m.instance_variable_get(:@game_messages)
          "core=#{c.is_a?(Array) ? c.length : 'x'} game=#{g.is_a?(Array) ? g.length : 'x'}"
        rescue Exception
          "?"
        end

        def load(tag)
          MessageTypes.load_message_files(ENV["BINGSU_JAM_FRAGMENT"] || "bingsu")
          note("번역 파일 읽음 #{tag} #{state}")
          true
        rescue Exception => e
          note("번역 파일 읽기 실패 #{tag} #{e.class}")
          @step = 9
          false
        end

        def tick
          return if @step >= 3
          @n += 1
          return unless @n % 6 == 0
          if @step == 0
            return unless defined?(MessageTypes) && MessageTypes.respond_to?(:load_message_files)
            if load("1차")
              @step = 1
              @at = @n
            end
          elsif @step == 1
            # `LANGUAGES` 가 있는 게임은 켤 때 자기 언어 파일을 읽어 우리 것을 덮는다.
            # 그 일은 `$PokemonSystem` 이 생긴 직후에 일어나므로, 그 뒤에 한 번 더 부른다.
            # 끝내 안 생기는 게임이면 기다리다 넘어간다
            ready = $PokemonSystem ? true : false
            return unless (ready && @n - @at >= 30) || @n - @at >= 600
            @at = @n
            @step = 2 if load("2차")
          elsif @step == 2
            return unless @n - @at >= 180
            note("돌고 있음")
            @step = 3
          end
        rescue Exception
          @step = 9
        end
      end
    end

    class << Graphics
      alias_method :bingsu_jamload_update, :update
      def update(*a)
        BingsuJamLoad.tick
        bingsu_jamload_update(*a)
      end
    end
    """#
}

/// RGSS 번역한 글 보여 주기 — Ruby 가로채기 (docs/translate/PLAN.md 5장).
///
/// **번역은 여기서 하지 않는다.** 미리 번역(`JamPrep`)이 만들어 둔 사전을 게임에 떨어뜨리고
/// Ruby 가 그리는 자리에서 바꿔 주기만 한다. 하면서 번역하던 고리는 걷어냈다(2026-12-01) —
/// 처음 만나는 대사가 늘 원문이라 "굉장히 불편하다"는 것이 실기기에서 드러났다.
///
/// **그리는 단계에서만 바꾼다.** 게임이 쓰는 원래 문자열(선택지 분기·아이템 이름 비교·세이브)은 건드리지 않는다.
///
/// 가로채기는 넓은 것부터 세 층이고, 없으면 그 층을 건너뛴다.
/// 1. **Essentials `_INTL`** — Essentials 는 표시 문자열을 모두 `_INTL` 로 감싸는 **자체 번역 계층**을 갖고 있다.
///    실제 한글 패치가 쓰는 자리가 거기다(`docs/patch/exe.md`). 가장 넓고 안전하다
/// 2. **메시지창** — VX·VXAce 는 `Window_Message#convert_escape_characters`,
///    XP 는 `Window_Message#refresh` 앞의 `$game_temp.message_text`
/// 3. **최후 그물 `Bitmap#draw_text`** — **사전에 정확히 있는 글만** 바꾼다.
///    메시지를 한 글자씩 그리는 세대에서는 조각이 사전에 없어 그대로 지나가므로 안전하다
///
/// 주고받기는 **임시 폴더 파일**로 한다(울타리를 고치지 않는다 — 임시 폴더는 이미 쓰기 허용):
/// - `bingsu-jam-dict.txt` — 앱이 떨어뜨리는 사전. Ruby 가 켤 때 한 번 읽는다
/// - `bingsu-jam-log.txt` — Ruby 가 남기는 기록. 어느 층이 걸렸는지 앱이 로그로 옮긴다
///
/// 줄 꼴은 `원문<탭>번역` 이고 `\`·줄바꿈·탭을 `\\`·`\n`·`\t` 로 적는다.
enum JamBridge {

    static let dictFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-jam-dict.txt")
    /// Ruby 가 남기는 한 줄 기록. **어느 층이 걸렸는지**를 여기로 받는다
    static let logFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-jam-log.txt")
    static let scriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-jam.rb")

    // MARK: - 줄 꼴

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    static func unescape(_ s: String) -> String {
        var out = "", i = s.startIndex
        while i < s.endIndex {
            if s[i] == "\\", s.index(after: i) < s.endIndex {
                let n = s[s.index(after: i)]
                out.append(n == "n" ? "\n" : n == "t" ? "\t" : n)
                i = s.index(i, offsetBy: 2)
            } else {
                out.append(s[i])
                i = s.index(after: i)
            }
        }
        return out
    }

    /// 사전 한 줄. 번역이 비어 있으면 nil (Ruby 가 지나치게 한다)
    static func row(_ source: String, _ translated: String) -> String? {
        guard !source.isEmpty, !translated.isEmpty else { return nil }
        return escape(source) + "\t" + escape(translated)
    }

    /// `원문<탭>번역` 줄들을 가른다. 망가진 줄은 버린다
    static func parse(_ text: String) -> [(String, String)] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let k = unescape(String(parts[0])), v = unescape(String(parts[1]))
            return k.isEmpty || v.isEmpty ? nil : (k, v)
        }
    }

    // MARK: - 앱 → Ruby

    /// 지금까지 모은 번역을 통째로 떨어뜨린다 (게임을 켤 때 한 번)
    @discardableResult
    static func writeDict(_ id: String) -> Int {
        let d = JamShelf.load(id)
        var rows: [String] = []
        for (k, v) in d.lines { if let r = row(k, v.t) { rows.append(r) } }
        for (k, v) in d.chunks { if let r = row(k, v.t.joined(separator: "\n")) { rows.append(r) } }
        let text = rows.joined(separator: "\n") + (rows.isEmpty ? "" : "\n")
        try? text.write(to: dictFile, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: logFile)
        return rows.count
    }

    // MARK: - Ruby → 앱

    /// Ruby 가 남긴 기록을 비우며 가져온다. **어느 층이 걸렸는지**가 이리로 온다
    static func drainLog() -> [String] {
        guard let text = try? String(contentsOf: logFile, encoding: .utf8), !text.isEmpty else { return [] }
        try? Data().write(to: logFile)
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    // MARK: - Ruby 스크립트

    static let script = #"""
    # 빙수: 번역한 글 보여 주기 (BrassBowlJam.swift · docs/translate/PLAN.md 5장).
    # **그리는 단계에서만** 바꾼다. 게임이 쓰는 원래 문자열은 건드리지 않는다.
    #
    # 번역은 여기서 하지 않는다. 미리 번역(`JamPrep`)이 만들어 둔 사전을 **읽어 바꾸기만** 한다 —
    # 하면서 번역하던 고리는 걷어냈다(2026-12-01). 처음 만나는 대사가 늘 원문이라 쓸 수가 없었다
    module BingsuJam
      DICT = ENV["BINGSU_JAM_DICT"]
      @map = {}
      @tick = 0
      class << self
        def unescape(s)
          # **`+""` 를 쓰지 않는다** — Ruby 2.3 부터라 `ruby=19` 프로필에서는 NoMethodError 가 나고
          # `take` 의 rescue 가 그걸 삼켜 **사전이 조용히 비어 있었다**(실제 게임에서 걸렸다).
          # `String.new` 은 ASCII-8BIT 라 또 다른 문제를 낳으므로 `""` 에 인코딩을 못 박는다
          out = ""
          out.force_encoding("UTF-8")
          i = 0
          while i < s.length
            c = s[i]
            if c == "\\" && i + 1 < s.length
              n = s[i + 1]
              out << (n == "n" ? "\n" : (n == "t" ? "\t" : n))
              i += 2
            else
              out << c
              i += 1
            end
          end
          out
        end

        # **블록 꼴로 바꾼다.** `gsub("\\", "\\\\")` 는 Ruby 가 바꿀 글에서 `\\` 를 다시 풀어
        # 역슬래시가 하나도 늘지 않는다 — RPG Maker 글은 `\c[1]`·`\n`·`\PN` 투성이라 그대로면 다 깨진다
        def escape(s)
          s.to_s.gsub("\\") { "\\\\" }.gsub("\n") { "\\n" }.gsub("\t") { "\\t" }
        end

        def take(text)
          # **글자 인코딩을 못 박는다.** 엔진의 기본 외부 인코딩이 UTF-8 이 아니면
          # 아래 `<<` 가 Encoding::CompatibilityError 로 터지고 rescue 가 삼켜 **사전이 조용히 비어 있었다**
          text = text.to_s.dup.force_encoding("UTF-8")
          text.each_line do |line|
            line = line.chomp
            next if line.empty?
            k, v = line.split("\t", 2)
            next unless k && v && !k.empty? && !v.empty?
            @map[unescape(k)] = unescape(v)
          end
        rescue StandardError
        end

        # 켤 때 한 번: 앱이 떨어뜨린 사전을 통째로 읽는다
        def boot
          take(File.binread(DICT)) if DICT && File.exist?(DICT)
        rescue StandardError
        end

        # 글 하나를 바꾼다. 사전에 없으면 원문 그대로
        def t(s)
          return s unless s.is_a?(String) && !s.empty?
          @map[s] || s
        end

        # 사전에 **정확히** 있을 때만 바꾼다 (3층 최후 그물용).
        # 한두 글자는 건드리지 않는다 — 조각으로 그리는 게임에서 엉뚱한 것이 바뀐다
        def exact(s)
          return nil unless s.is_a?(String) && s.length > 2
          @map[s]
        end

        def tick
          @tick += 1
          return unless @tick % 6 == 0
          hook_late      # 게임 스크립트가 다 올라온 뒤에야 걸리는 층이 있다
        rescue StandardError
        end

        # 빙수 쪽 로그로 한 줄 넘긴다. **Ruby 가 조용하면 무엇이 걸렸는지 알 수가 없다** —
        # 1·2층이 통째로 안 걸린 것을 실기기에서야 알았다
        def note(msg)
          path = ENV["BINGSU_JAM_LOG"]
          return unless path
          File.open(path, "ab") { |f| f.write(msg.to_s + "\n") }
        rescue StandardError
        end

        def has(c, m)
          c.method_defined?(m) || c.private_method_defined?(m)
        end

        # 빌드 54·56 에서 무한 재귀가 났던 자리 — 게임이 이미 prepend 했으면 우리도 prepend,
        # 아니면 alias (alias 뒤의 alias·prepend 는 둘 다 안전)
        def prepended?(klass, meth)
          return false unless klass.respond_to?(:prepend, true)
          owner = klass.instance_method(meth).owner
          a = klass.ancestors
          oi = a.index(owner)
          ki = a.index(klass)
          oi && ki && oi < ki
        rescue Exception
          false
        end
      end
    end
    BingsuJam.boot

    # ── 1·2층은 **나중에 건다** ────────────────────────────────────────
    #
    # 이 스크립트는 preload 라 **게임 스크립트보다 먼저** 돈다. 그 시점에는
    # `_INTL` 도 `Window_Message` 도 아직 없다. 처음엔 여기서 바로 걸었는데,
    # 실기기에서 보니 두 층이 통째로 안 걸리고 **3층만 걸려 짧은 이름만 번역됐다**.
    # 그래서 모듈만 미리 만들어 두고, 거는 것은 `tick` 이 될 때까지 다시 해 본다.
    #
    # 모듈은 메서드 안에서 만들 수 없으므로(`module` 은 메서드 본문에서 못 쓴다) 여기서 만든다

    module BingsuJamINTL
      def _INTL(str, *args)
        super(BingsuJam.t(str), *args)
      end
    end

    module BingsuJamMsg
      def convert_escape_characters(text)
        super(BingsuJam.t(text))
      end
    end

    module BingsuJamMsgXP
      def refresh(*a)
        if $game_temp && $game_temp.message_text.is_a?(String)
          $game_temp.message_text = BingsuJam.t($game_temp.message_text)
        end
        super
      end
    end

    module BingsuJam
      class << self
        # 1층: Essentials 의 번역 계층. 표시 문자열이 모두 여기를 지난다.
        # **치환하기 전 꼴**(`{1}` 이 남아 있는 틀)을 사전 키로 쓴다 —
        # 치환한 뒤를 키로 쓰면 이름마다 다른 키가 생겨 사전이 끝없이 불어난다
        def hook_intl
          return true if @intl
          return false unless Object.private_method_defined?(:_INTL) || Object.method_defined?(:_INTL)
          Object.send(:prepend, BingsuJamINTL)
          @intl = true
          note("1층 _INTL")
          true
        rescue Exception
          @intl = true   # 다시 해도 같은 결과다 — 매 프레임 터지게 두지 않는다
          false
        end

        # 2층: 메시지창.
        # **어느 층을 쓸지는 세대로 가른다.** `method_defined?` 만 보면 게임이 prepend 한 모듈에 속는다 —
        # XP 는 `Game_Temp#message_text` 가 있고 VX·VXAce 는 없다 (VX 는 `$game_message` 를 쓴다)
        def hook_msg
          return true if @msg
          return false unless defined?(Window_Message)
          xp = defined?(Game_Temp) && has(Game_Temp, :message_text)
          if !xp && has(Window_Message, :convert_escape_characters)
            if prepended?(Window_Message, :convert_escape_characters)
              Window_Message.send(:prepend, BingsuJamMsg) unless Window_Message.ancestors.include?(BingsuJamMsg)
            else
              Window_Message.class_eval do
                alias_method :bingsu_jam_convert, :convert_escape_characters
                def convert_escape_characters(text)
                  bingsu_jam_convert(BingsuJam.t(text))
                end
              end
            end
            @msg = true
            note("2층 메시지창(VX)")
          elsif has(Window_Message, :refresh)
            if prepended?(Window_Message, :refresh)
              Window_Message.send(:prepend, BingsuJamMsgXP) unless Window_Message.ancestors.include?(BingsuJamMsgXP)
            else
              Window_Message.class_eval do
                alias_method :bingsu_jam_refresh, :refresh
                def refresh(*a)
                  if $game_temp && $game_temp.message_text.is_a?(String)
                    $game_temp.message_text = BingsuJam.t($game_temp.message_text)
                  end
                  bingsu_jam_refresh(*a)
                end
              end
            end
            @msg = true
            note("2층 메시지창(XP)")
          else
            return false
          end
          true
        rescue Exception
          @msg = true
          false
        end

        # 아직 안 걸린 층을 다시 걸어 본다. 둘 다 걸리면 더 하지 않는다
        def hook_late
          return if @intl && @msg
          hook_intl
          hook_msg
        end
      end
    end

    # ── 3층: 최후 그물 `Bitmap#draw_text` ────────────────────────────────
    # **사전에 정확히 있는 글만** 바꾼다. 메시지를 한 글자씩 그리는 세대에서는
    # 조각이 사전에 없어 그대로 지나가므로 안전하다. 메뉴·이름·짧은 글이 여기서 거의 다 잡힌다
    if defined?(Bitmap) && BingsuJam.has(Bitmap, :draw_text)
      if BingsuJam.prepended?(Bitmap, :draw_text)
        module BingsuJamDraw
          def draw_text(*a)
            i = a.index { |x| x.is_a?(String) }
            if i
              v = BingsuJam.exact(a[i])
              a[i] = v if v
            end
            super(*a)
          end
        end
        Bitmap.send(:prepend, BingsuJamDraw) unless Bitmap.ancestors.include?(BingsuJamDraw)
      else
        Bitmap.class_eval do
          alias_method :bingsu_jam_draw_text, :draw_text
          def draw_text(*a)
            i = a.index { |x| x.is_a?(String) }
            if i
              v = BingsuJam.exact(a[i])
              a[i] = v if v
            end
            bingsu_jam_draw_text(*a)
          end
        end
      end
    end

    # 이미 올라와 있으면 지금 건다 (우리 스크립트가 게임 뒤에 도는 판·하네스).
    # 아직이면 `tick` 이 매 6프레임마다 다시 해 본다
    BingsuJam.hook_late

    # ── 틀 ──────────────────────────────────────────────────────────────
    class << Graphics
      alias_method :bingsu_jam_update, :update
      def update(*a)
        BingsuJam.tick
        bingsu_jam_update(*a)
      end
    end
    """#
}
