#!/usr/bin/env ruby
# frozen_string_literal: true

# 빙수 Ruby 훅(BingsuSpriteGuard·BingsuScoop·BingsuCard) 무한 재귀 방지 단위 테스트.
# BrassBowlEngine.swift 안의 실제 Ruby 스크립트를 꺼내 6가지 순서(prepend/alias/상속/복합)를 검증한다.
# 실행: ruby tools/rgss-check/hook-test.rb

require "open3"
require "rbconfig"

ROOT = File.expand_path("../..", __dir__)
ENGINE = File.join(ROOT, "BingsuApp/Bingsu/BrassBowl/BrassBowlEngine.swift")
SRC = File.read(ENGINE, encoding: "UTF-8")

def extract_raw_script(name)
  m = SRC.match(/#{Regexp.escape(name)}\s*=\s*#"""\n(.*?)\n\s*"""#/m)
  raise "#{name} 추출 실패" unless m
  m[1]
end

SPRITE_GUARD = extract_raw_script("spriteGuardScript")
SCOOP = extract_raw_script("scoopScript")
CARD = extract_raw_script("cardScript")

$failures = 0
$passed = 0

def run_case(title, code)
  stdout, stderr, status = Open3.capture3(RbConfig.ruby, stdin_data: code)
  if status.success? && stdout.include?("PASS")
    $passed += 1
    puts "  [OK] #{title}"
  else
    $failures += 1
    puts "  [FAIL] #{title}"
    puts "    stdout: #{stdout.strip}" unless stdout.strip.empty?
    puts "    stderr: #{stderr.strip}" unless stderr.strip.empty?
  end
end

puts "[hook-test] BrassBowlEngine.swift 훅 검증 시작 (Ruby #{RUBY_VERSION})"

# 0. 정적 검사: Scene_Map / Sprite_Character 에 무조건 prepend 분기가 남아 있지 않은지
if SRC.match?(/if\s+(Scene_Map|Sprite_Character)\.respond_to\?\(:prepend/)
  $failures += 1
  puts "  [FAIL] 정적 검사: Scene_Map 또는 Sprite_Character 에 무조건 respond_to?(:prepend) 분기가 남아 있음"
else
  $passed += 1
  puts "  [OK] 정적 검사: Scene_Map·Sprite_Character 모두 prepended? 판별 사용"
end

STUB_GRAPHICS = <<~RUBY
  module Graphics
    def self.update; end
  end
  module System
    def self.puts(_s); end
  end
RUBY

# 1. SpriteGuard: 게임 prepend → 빙수 훅 (포켓몬 파티! 043 시나리오)
run_case("SpriteGuard: 게임 prepend → 빙수 훅 + RangeError 방어", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SPRITE_GUARD}

  $log = []
  class Sprite_Character
    attr_accessor :x, :y
    def update
      $log << :orig
      raise RangeError, "bignum too big" if @boom
    end
    attr_writer :boom
  end
  module GamePrepend
    def update
      $log << :game_prepend
      super
    end
  end
  Sprite_Character.prepend(GamePrepend)

  Graphics.update # BingsuSpriteGuard.install 실행
  s = Sprite_Character.new
  s.update
  raise "order mismatch: \#{$log}" unless $log == [:game_prepend, :orig]
  s.boom = true
  s.update
  raise "guard failed: x=\#{s.x} y=\#{s.y}" unless s.x == -4096 && s.y == -4096
  puts "PASS"
RUBY

# 2. SpriteGuard: 빙수 훅 → 게임 alias (포켓몬 Z 한글패치 새 게임 시나리오)
run_case("SpriteGuard: 빙수 훅 → 게임 alias (포켓몬 Z 한글패치 재현)", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SPRITE_GUARD}

  $log = []
  class Sprite_Character
    attr_accessor :x, :y
    def update
      $log << :orig
      raise RangeError, "bignum too big" if @boom
    end
    attr_writer :boom
  end

  Graphics.update # 부팅/언어 선택 등에서 먼저 호출 → BingsuSpriteGuard.install 실행

  # 뒤늦게 실행되는 게임/한글패치 스크립트의 alias
  class Sprite_Character
    alias z_old_update update
    def update
      $log << :game_alias
      z_old_update
    end
  end

  s = Sprite_Character.new
  s.update
  raise "order mismatch: \#{$log}" unless $log == [:game_alias, :orig]
  s.boom = true
  s.update
  raise "guard failed: x=\#{s.x} y=\#{s.y}" unless s.x == -4096 && s.y == -4096
  puts "PASS"
RUBY

# 3. SpriteGuard: 빙수 훅 → 게임 prepend
run_case("SpriteGuard: 빙수 훅 → 게임 prepend", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SPRITE_GUARD}

  $log = []
  class Sprite_Character
    attr_accessor :x, :y
    def update
      $log << :orig
    end
  end

  Graphics.update

  module LaterGamePrepend
    def update
      $log << :later_prepend
      super
    end
  end
  Sprite_Character.prepend(LaterGamePrepend)

  Sprite_Character.new.update
  raise "order mismatch: \#{$log}" unless $log == [:later_prepend, :orig]
  puts "PASS"
RUBY

# 4. SpriteGuard: 게임 alias → 빙수 훅 → 게임 alias (다중 패치)
run_case("SpriteGuard: 게임 alias → 빙수 훅 → 게임 alias", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SPRITE_GUARD}

  $log = []
  class Sprite_Character
    attr_accessor :x, :y
    def update; $log << :orig; end
    alias patch1_update update
    def update; $log << :patch1; patch1_update; end
  end

  Graphics.update

  class Sprite_Character
    alias patch2_update update
    def update; $log << :patch2; patch2_update; end
  end

  Sprite_Character.new.update
  raise "order mismatch: \#{$log}" unless $log == [:patch2, :patch1, :orig]
  puts "PASS"
RUBY

# 5. SpriteGuard: 부모 클래스에서 update 상속 → 빙수 훅 → 게임 alias
run_case("SpriteGuard: 부모 클래스 상속 update → 빙수 훅 → 게임 alias", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SPRITE_GUARD}

  $log = []
  class BaseSprite
    attr_accessor :x, :y
    def update; $log << :base; end
  end
  class Sprite_Character < BaseSprite
  end

  Graphics.update

  class Sprite_Character
    alias child_old_update update
    def update; $log << :child_alias; child_old_update; end
  end

  Sprite_Character.new.update
  raise "order mismatch: \#{$log}" unless $log == [:child_alias, :base]
  puts "PASS"
RUBY

# 6. Scene_Map 복합(Scoop + Card): 게임 prepend → 둘 다 훅
run_case("Scene_Map(Scoop+Card): 게임 prepend → 빙수 둘 다 훅 (포켓몬 파티!)", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SCOOP}
  #{CARD}

  $log = []
  class Scene_Map
    def update; $log << :orig; end
  end
  module PartyMapPrepend
    def update; $log << :party_prepend; super; end
  end
  Scene_Map.prepend(PartyMapPrepend)

  Graphics.update
  Scene_Map.new.update
  raise "order mismatch: \#{$log}" unless $log == [:party_prepend, :orig]
  puts "PASS"
RUBY

# 7. Scene_Map 복합(Scoop + Card): 빙수 둘 다 훅 → 게임 alias
run_case("Scene_Map(Scoop+Card): 빙수 둘 다 훅 → 게임 alias", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SCOOP}
  #{CARD}

  $log = []
  class Scene_Map
    def update; $log << :orig; end
  end

  Graphics.update

  class Scene_Map
    alias late_map_update update
    def update; $log << :late_alias; late_map_update; end
  end

  Scene_Map.new.update
  raise "order mismatch: \#{$log}" unless $log == [:late_alias, :orig]
  puts "PASS"
RUBY

# 8. Scene_Map 복합(Scoop + Card): 빙수 둘 다 훅 → 게임 prepend
run_case("Scene_Map(Scoop+Card): 빙수 둘 다 훅 → 게임 prepend", <<~RUBY)
  #{STUB_GRAPHICS}
  #{SCOOP}
  #{CARD}

  $log = []
  class Scene_Map
    def update; $log << :orig; end
  end

  Graphics.update

  module LateMapPrepend
    def update; $log << :late_prepend; super; end
  end
  Scene_Map.prepend(LateMapPrepend)

  Scene_Map.new.update
  raise "order mismatch: \#{$log}" unless $log == [:late_prepend, :orig]
  puts "PASS"
RUBY

puts "[hook-test] 완료: #{$passed} 통과, #{$failures} 실패"
exit($failures == 0 ? 0 : 1)
