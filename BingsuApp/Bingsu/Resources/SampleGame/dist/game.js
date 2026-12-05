/* 빙수 기본 게임 "Bingsu" — 게임 한 벌 (캔버스에 픽셀을 직접 찍는다).
   소개 사이트(bingsu.domino.kim)의 미니게임과 **같은 화면**이다. 원본은 사이트 저장소의
   `drafts/landing/game.js` 이고 규칙은 그 옆 `BRIEF.md` 3절에 적혀 있다.
   앱 사본에서 뺀 것: 순위표(서버가 없고 앱은 외부 요청을 하지 않는다)와 거기에 딸린 꾸밈.
   앱 사본에 더한 것: `onFeel` 하나 — 진동과 효과음을 붙일 자리 (index.html 이 받는다).
   사이트 쪽을 고치면 이 파일도 같이 보십시오. */
window.Bingsu = (function () {
  'use strict';
  const px = (g, c, x, y, w, h) => { g.fillStyle = c; g.fillRect(x, y, w || 1, h || 1); };
  const sprite = (g, rows, pal, ox, oy) => rows.forEach((row, y) => [...row].forEach((ch, x) => { if (pal[ch]) px(g, pal[ch], ox + x, oy + y); }));
  const C = {
    k: '#17323f', w: '#ffffff', i: '#e2f2f6', a: '#7cc4e0', s: '#a9bfc8', d: '#6f8995', r: '#c8323c',
    b: '#d6a446', B: '#9c6f22', l: '#f3d58c', line: '#b4d0d7',
    /* inj(인절미)는 2026-11-27 에 #d8b55f 에서 진하게 바꿨습니다 — 연유(milk)와 너무 비슷해
       화살표가 구분되지 않았습니다. 재어 봄: 연유와의 색 거리(ΔE) 21.8 → 37.8. */
    pat: '#6b2a26', berry: '#e2475b', milk: '#f0d9a2', inj: '#c4912c',
    zone: '#2b9aa6', good: '#2f9e6a', sky: '#d9eef2', counter: '#b9d3da', paper: '#fbfdfd', cheek: '#f4a6b4',
  };

  /* ───────── 작은 픽셀 글자와 글리프 ───────── */
  const FONT = {
    0: '111101101101111', 1: '010010010010010', 2: '111001111100111', 3: '111001111001111',
    4: '101101111001001', 5: '111100111001111', 6: '111100111101111', 7: '111001001001001',
    8: '111101111101111', 9: '111101111001111',
    x: '000101010101000', '+': '000010111010000', A: '010101111101101', B: '110101110101110',
    L: '100100100100111', R: '110101110101101', X: '101101010101101', Y: '101101010010010',
  };
  const text = (gg, str, x, y, c, s) => {
    let X = x;
    for (const ch of String(str)) {
      const f = FONT[ch];
      if (f) for (let i = 0; i < 15; i++) if (f[i] === '1') px(gg, c, X + (i % 3) * s, y + ((i / 3) | 0) * s, s, s);
      X += 4 * s;
    }
  };
  const tw = (str, s) => String(str).length * 4 * s - s;
  /* 두 색을 섞는다 (#rrggbb). 시간이 임박했을 때 바탕만 붉히는 데 쓴다 */
  const mix = (a, b, t) => {
    const p1 = parseInt(a.slice(1), 16), p2 = parseInt(b.slice(1), 16);
    const f = (sh) => Math.round(((p1 >> sh) & 255) + (((p2 >> sh) & 255) - ((p1 >> sh) & 255)) * t);
    return 'rgb(' + f(16) + ',' + f(8) + ',' + f(0) + ')';
  };
  /* 바탕 판 없이 띄우는 글자. 1픽셀 테를 둘러 어떤 바탕에서도 읽힌다 */
  const otext = (gg, str, x, y, ink, edge, s) => {
    for (const [dx, dy] of [[-1, 0], [1, 0], [0, -1], [0, 1], [-1, -1], [1, -1], [-1, 1], [1, 1]]) text(gg, str, x + dx, y + dy, edge, s);
    text(gg, str, x, y, ink, s);
  };
  const arrow = (gg, dir, x, y, c) => {                      // 7×7 세모 (▲ ▼ ◀ ▶)
    for (let i = 0; i < 7; i++) {
      const w = (i >> 1) * 2 + 1, o = (7 - w) >> 1;
      if (dir === 'up') px(gg, c, x + o, y + i, w, 1);
      else if (dir === 'down') px(gg, c, x + o, y + 6 - i, w, 1);
      else if (dir === 'left') px(gg, c, x + i, y + o, 1, w);
      else px(gg, c, x + 6 - i, y + o, 1, w);
    }
  };
  /* 큰 세모 (지금 올릴 토핑). 작은 것과 같은 모양을 두 배로 */
  const arrowBig = (gg, dir, x, y, c, k) => {
    for (let i = 0; i < 7; i++) {
      const w = (i >> 1) * 2 + 1, o = (7 - w) >> 1;
      if (dir === 'up') px(gg, c, x + o * k, y + i * k, w * k, k);
      else if (dir === 'down') px(gg, c, x + o * k, y + (6 - i) * k, w * k, k);
      else if (dir === 'left') px(gg, c, x + i * k, y + o * k, k, w * k);
      else px(gg, c, x + (6 - i) * k, y + o * k, k, w * k);
    }
  };
  const box = (gg, x, y, w, h, f, e) => {                    // 모서리를 깎은 네모
    px(gg, f, x + 1, y, w - 2, h); px(gg, f, x, y + 1, w, h - 2);
    if (e) {
      px(gg, e, x + 1, y, w - 2, 1); px(gg, e, x + 1, y + h - 1, w - 2, 1);
      px(gg, e, x, y + 1, 1, h - 2); px(gg, e, x + w - 1, y + 1, 1, h - 2);
    }
  };
  const tick = (gg, x, y, c) => [[0, 3], [1, 4], [2, 5], [3, 4], [4, 3], [5, 2], [6, 1]].forEach(([a, b]) => px(gg, c, x + a, y + b, 1, 2));

  /* 손님(북극곰). 글자 하나가 픽셀 하나, f 는 목도리 색 */
  const BEAR = [
    '................', '..kk........kk..', '.kwwk......kwwk.', '.kwwwkkkkkkwwwk.',
    '..kwwwwwwwwwwk..', '..kwwwwwwwwwwk..', '.kwwkwwwwwwkwwk.', '.kwwwwwkkwwwwwk.',
    '.kwnwwwkkwwwnwk.', '.kwwwwkwwkwwwwk.', '..kwwwwwwwwwwk..', '...kkffffffkk...',
    '..kffffffffffk..', '.kwwwwwwwwwwwwk.', '.kwwwwwwwwwwwwk.', '.kwwwwwwwwwwwwk.',
  ];
  const patch = (rows, p) => rows.map((r, i) => p[i] ?? r);
  const HAPPY = patch(BEAR, { 5: '..kwkwwwwwwkwk..', 6: '.kwkwkwwwwkwkwk.', 9: '.kwwwwkrrkwwwwk.' });
  const BF = [
    BEAR,
    ['................', ...BEAR.slice(0, -1)],
    patch(BEAR, { 6: '.kwwdwwwwwwdwwk.' }),
    HAPPY,
    [...HAPPY.slice(1), HAPPY[15]],
    patch(BEAR, { 4: '..kwwwwwwwwwwk.a', 5: '..kwwwwwwwwwwk.a', 9: '.kwwwwwkkwwwwwk.' }),
  ];
  const HEART = ['.e.e.', 'eeeee', '.eee.', '..e..'];
  const SCARF = ['#c8323c', '#2b9aa6', '#d8b55f'];

  /* ── 화면 자리: 배치 두 벌 ────────────────────────────────────────────
     **세로(TALL)** — 사이트 폰 화면(108 × 196~235) 그대로. 위 띠 32, 가게를 길게 세워 그린다.
     **가로(FLAT)** — 가로로 돌렸을 때(2026-11-30 사용자 "가로 화면은 새로 디자인해줘").
       세로로 쓸 수 있는 칸이 얼마 없으므로 **위 띠를 14 로 얇게**(점수·시계·막대를 한 줄에 눕힘),
       빙수기를 천장 가까이 올리고 계산대를 끌어올려 **가게 한 벌이 118칸** 안에 들어간다.
       같은 화면에서 한 칸이 커지므로(162 → 118) 가게가 1.4배로 보인다.
     두 배치는 **같은 그림**을 그린다 — draw() 는 자리값(S.*)만 보고, 위 띠와 결과 카드만 갈래가 다르다.
     가로 칸 수는 창에 맞춰 늘어나고(가게는 가운데 108칸 그대로, 남는 폭은 벽·계산대),
     어느 배치를 쓸지는 캔버스 비율이 정한다(가로가 더 길면 FLAT). */
  const W = 108, H = 235;
  const TALL = {
    wide: false,
    barH: 32,                                                // 위 띠: 점수와 남은 시간
    shopY: 36, cx: 38, mX: 23, mY: 56, mW: 30, mH: 22, outletY: 81,
    topY: 85, rimY: 131, bowlW: 46, bowlH: 9, hw: 21,
    /* 레시피는 2026-11-27 부터 **그릇 바로 위**에 화살표로 그립니다 (빙수기 옆 여섯 칸은 없앴습니다) */
    recY: 116,
    counterY: 142, padY: 156,
    sign: { x: 80, y: 37, w: 24, h: 48 },
    bear: 44,                                                // 손님이 서는 자리 (가게 가운데에서 오른쪽으로)
    cardY: 66,                                               // 결과 점수판
    /* HTML 로 겹쳐 쓰는 한글 글자 자리 (칸 단위) — index.html 이 가져다 쓴다 */
    hintY: 74, bangY: 90, sayY: 117, statY: 132, btnY: 148,
  };
  const FLAT = {
    wide: true,
    barH: 14,
    shopY: 16, cx: 38, mX: 23, mY: 22, mW: 30, mH: 22, outletY: 47,
    topY: 51, rimY: 94, bowlW: 46, bowlH: 9, hw: 21,
    recY: 79,
    counterY: 105, padY: 118,
    sign: { x: 80, y: 18, w: 24, h: 48 },
    bear: 44,
    cardY: 26,
    hintY: 60, bangY: 62, sayY: 80, statY: 94, btnY: 108,
  };
  /* 캔버스 비율로 배치를 고른다. 가로가 세로보다 길면 납작한 배치 */
  const layoutFor = (w, h) => (w >= h ? FLAT : TALL);
  const S = TALL;                                            // 밖으로 내보내는 기준값(사이트 화면)
  const TOP = { up: C.pat, right: C.berry, down: C.milk, left: C.inj };
  const DIRS = ['up', 'right', 'down', 'left'];

  /* ── 벽에 걸리는 작은 레시피 판 ─────────────────────────────────────
     상하좌우가 어느 토핑인지 그림으로만 알려 줍니다
     (2026-11-27 사용자 "상하좌우 토핑이 뭔지 설명하는 레시피 창").
     이 글꼴(FONT)에는 한글이 없어 글씨를 쓸 수 없으므로, 가운데 십자(패드) 둘레에
     토핑 그림을 놓아 "이 방향 = 이 토핑" 만 보이게 했습니다.
     색은 반드시 TOP 에서 가져옵니다 — 그릇 위 화살표와 고명과 같은 색이어야 뜻이 통합니다.
     자리: 위 띠(점수·시간)에서 여섯 칸 아래, 빙수기·그릇·손님이 닿지 않는 오른쪽 빈 벽.
     폰 테에 잘리지 않게 오른쪽으로 두 칸을 비워 둡니다(x 끝 105, 화면 폭 108). */
  /* 한 줄 = 방향 화살표 + 토핑 그림. 그릇 위 주문 화살표와 **같은 모양(arrow)·같은 색(TOP)** 을 써서
     주문을 보고 이 판에서 바로 짝을 찾을 수 있습니다. 그림 하나는 9×9.
     모양과 TOP 의 방향 짝은 **같이** 고쳐야 합니다. */
  const ICON = {
    up: (gg, x, y) => {                                      // 팥: 알 세 개
      const c = TOP.up, hi = '#9c463d';
      [[0, 1], [5, 3], [2, 6]].forEach(([dx, dy]) => {
        px(gg, c, x + dx, y + dy, 4, 3); px(gg, hi, x + dx, y + dy, 2, 1);
      });
    },
    right: (gg, x, y) => {                                   // 딸기: 꼭지와 씨
      const c = TOP.right;
      px(gg, C.good, x + 3, y, 3, 1); px(gg, C.good, x + 4, y + 1, 1, 1);
      px(gg, c, x + 1, y + 1, 7, 3); px(gg, c, x + 2, y + 4, 5, 2);
      px(gg, c, x + 3, y + 6, 3, 1); px(gg, c, x + 4, y + 7, 1, 1);
      px(gg, C.w, x + 2, y + 2, 1, 1); px(gg, C.w, x + 5, y + 3, 1, 1); px(gg, C.w, x + 3, y + 5, 1, 1);
    },
    down: (gg, x, y) => {                                    // 연유: 한 방울
      const c = TOP.down;
      px(gg, c, x + 4, y, 1, 1);
      px(gg, c, x + 3, y + 1, 3, 2);
      px(gg, c, x + 2, y + 3, 5, 1);
      px(gg, c, x + 1, y + 4, 7, 3);
      px(gg, c, x + 2, y + 7, 5, 1);
      px(gg, c, x + 3, y + 8, 3, 1);
      px(gg, C.w, x + 2, y + 5, 1, 2);                       // 빛
      px(gg, C.B, x + 3, y + 8, 3, 1);                       // 그늘
    },
    left: (gg, x, y) => {                                    // 인절미: 콩가루 묻은 떡 두 조각
      const c = TOP.left;
      px(gg, c, x, y + 4, 5, 5); px(gg, C.milk, x, y + 4, 5, 1); px(gg, C.B, x, y + 8, 5, 1);
      px(gg, c, x + 4, y, 5, 5); px(gg, C.milk, x + 4, y, 5, 1); px(gg, C.B, x + 4, y + 4, 5, 1);
    },
  };
  const SIGN_ROWS = ['up', 'right', 'down', 'left'];
  /* 점수 효과 글의 크기·자리와 레시피 판은 **화면 폭에 따라 옮겨지므로 create() 안**에 있습니다
     (`fxSize`·`fxX`·`recipeSign`). 지우지 마십시오 — draw 안 두 곳에서 부릅니다. */
  const DOTS = [C.pat, C.berry, C.milk, C.inj];

  /* 규칙 (2026-11-26 사용자 결정) — 타임어택, 기준선 정밀도, 끝없는 콤보.
     자세한 것은 drafts/landing/BRIEF.md 3절. */
  const T0 = 18, TCAP = 22;
  const RISE = .09;           // A 한 번에 차는 얼음. "정확한!" 띠의 높이도 이만큼이다
  const TOP_MAX = 6;          // 레시피 칸 수 (한 그릇 최대 토핑)
  const ICE_MIN = 4;          // 손님이 주문하는 얼음 수(= A 를 눌러야 하는 횟수)의 아래쪽
  const SPILL_AT = 2.8;       // 이만큼 넘치면 화면 밖으로 쏟아지고 그릇 콤보가 끊긴다
  /* 시간 보너스 (2026-11-27 사용자 "정확한 일때 시간이 넉넉히 늘어나는 것에 동의해").
     전에는 "그릇 콤보면 +2" 였는데, 그러면 **빠르기만 해도** 끝없이 갑니다.
     이제는 **맞춰야** 벌립니다 — 보통 +1초, 정확한! 이면 +2초. */
  const T_OK = 1, T_EXACT = 2;
  /* 그릇 배수: 실수 없이 연달아 낸 그릇마다 오릅니다. 세 그릇마다 +1, 상한 없음 */
  const MULT_EVERY = 3;
  const multOf = (c) => 1 + Math.floor(c / MULT_EVERY);
  /* 그릇을 낸 뒤 다음 주문이 열리기까지 (2026-11-26 사용자 "다음 빙수가 생기는데 좀 시간이 걸리는거 같아").
     0.45초였는데 타임어택에서 그대로 손해로 느껴졌습니다. 완성 효과는 빙수기 위에서 마저 흘러가고,
     그 사이에 다음 그릇과 주문은 이미 열려 입력을 받습니다. */
  const SERVE_WAIT = .12;
  const BEAR_OUT = 420;       // 낸 뒤 손님이 나가는 속도 (들어올 때는 BEAR_IN)
  const BEAR_IN = 150;
  const CD_N = 3;             // A 를 누르면 3·2·1 을 세고 시작한다
  const CD_S = .66;           // 한 칸에 머무는 시간 (전체 약 2초)

  /* ───────── 점수 등급 (2026-11-26 사용자 "점수 나타내는 거 점수마다 평가해주자") ─────────
     **그릇 배수가 생긴 뒤(2026-11-27) 다시 재어 잡았습니다** — 점수가 한 자리 수 넘게 커졌습니다:
     처음 80 · 두세 판 373 · 잘하는 1,112 · 실수 없는(초당 4번) 3,218 · 빠른(초당 7번) 111,586.
     점수에 상한이 없으니 맨 위는 열어 둡니다.
     경계를 고치려면 이 표의 at 만 손대면 됩니다. 높은 쪽이 위로 오게 둡니다. */
  /* 한마디는 2026-11-26 사용자가 직접 쓴 일곱 줄입니다. 손대지 마십시오 —
     다듬거나 합니다체로 바꾸지 않습니다. 첫 줄 끝의 ";" 를 빼고, 사용자가 "맞춤법만 수정하자" 라고 해
     띄어쓰기만 고쳤습니다(본적이→본 적이 · 씹어먹겠어요→씹어 먹겠어요 · 이정도면→이 정도면 ·
     한그릇→한 그릇 · 포장 되나요→포장되나요). 낱말과 어미는 그대로입니다. */
  const GRADES = [
    { at: 40000, name: '빙수 장인',           note: '북극의 얼음이 부족한 이유가 당신이었군요' },
    { at: 8000,  name: '가게 사장',           note: '여기 빙수 100그릇 포장되나요?' },
    { at: 2000,  name: '단골 가게',           note: '자네 정직원이 될 생각은 없나?' },
    { at: 700,   name: '빙수 담당',           note: '여기 빙수 한 그릇 추가요~' },
    { at: 200,   name: '견습',                note: '이 정도면 알바 취업은 되겠네요' },
    { at: 50,    name: '첫 출근',             note: '차라리 얼음을 씹어 먹겠어요' },
    { at: 0,     name: '얼음만 갈다 끝났어요', note: '빙수를 만들어 본 적이 있나요?' },
  ];
  const grade = (n) => GRADES.find((g) => n >= g.at) || GRADES[GRADES.length - 1];
  /* 바로 위 단계 (결과 화면의 "다음 한마디까지 N점"). 맨 위면 null */
  const nextGrade = (n) => { const up = GRADES.filter((x) => x.at > n); return up.length ? up[up.length - 1] : null; };

  /* ───────── 숨은 커맨드 (어디에도 알리지 않는다. BRIEF 3절에만 적어 둔다) ─────────
     u·d·l·r = 십자키, a·b = A·B. B 는 게임에서 쓰이지 않으니 평소 입력에 우연히 섞이지 않는다.
     옛 게임기에서 널리 쓰이던 입력을 빌렸을 뿐, 게임 이름·인물·문구는 쓰지 않는다. */
  const EGGS = [
    { id: 'blue',   keys: 'ababab',     kind: 'tint',  v: ['#9ec9f7', '#5e9ae8'], msg: '파란 시럽 빙수' },
    { id: 'berry',  keys: 'bababa',     kind: 'tint',  v: ['#ffd3de', '#f08aa6'], msg: '딸기 빙수' },
    { id: 'matcha', keys: 'aabbaabb',   kind: 'tint',  v: ['#d8edc9', '#8cc98f'], msg: '말차 빙수' },
    { id: 'mango',  keys: 'bbaabbaa',   kind: 'tint',  v: ['#ffeeb8', '#f2cc63'], msg: '망고 빙수' },
    { id: 'night',  keys: 'abba',       kind: 'night', msg: '야간 영업' },
    { id: 'launch', keys: 'drb',        kind: 'launch', msg: '얼음 발사' },
    { id: 'crowd',  keys: 'lrlrb',      kind: 'crowd', msg: '구경 왔습니다' },
  ].sort((x, y) => y.keys.length - x.keys.length);
  const EGG_CH = { up: 'u', down: 'd', left: 'l', right: 'r', a: 'a', b: 'b' };
  /* 개인 최고 기록 (2026-11-27 사용자 "개인 최고기록을 보여주는 것도 좋아").
     조작 구분별로 브라우저에만 남깁니다. 저장이 막혀 있으면 0 으로 보고 게임은 그대로 돕니다. */
  const BEST_KEY = 'bingsu.best';
  /* 저장된 값이 객체가 아니면(지워졌거나 남의 값이거나) 빈 것으로 봅니다 —
     아니면 기록을 올릴 때 터집니다. 실제로 하네스에서 걸렸습니다. */
  const bestAll = () => {
    try {
      const v = JSON.parse(localStorage.getItem(BEST_KEY) || '{}');
      return v && typeof v === 'object' && !Array.isArray(v) ? v : {};
    } catch (e) { return {}; }
  };
  const bestOf = (mode) => { const v = bestAll()[mode === 'key' ? 'key' : 'touch']; return typeof v === 'number' ? v : 0; };
  const bestBump = (mode, n) => {
    const k = mode === 'key' ? 'key' : 'touch';
    const all = bestAll();
    if (!(n > (all[k] || 0))) return false;
    all[k] = n;
    try { localStorage.setItem(BEST_KEY, JSON.stringify(all)); } catch (e) {}
    return true;
  };
  /* 모아 둔 입력의 뒤쪽이, 어떤 커맨드의 "아직 안 끝난 앞부분"과 — 그것도 len 글자보다 길게 — 맞는가.
     맞으면 짧은 커맨드를 아직 터뜨리지 않고 기다린다. 이게 없으면 짧은 쪽이 긴 쪽을 잡아먹는다:
     lrlrb 가 uuddlrlrba 를, abba 가 aabbaabb·bbaabbaa 를 먹어 셋이 아예 안 터지고 있었다. */
  const longerPending = (b, len) => EGGS.some((f) => {
    for (let n = f.keys.length - 1; n > len; n--) if (b.endsWith(f.keys.slice(0, n))) return true;
    return false;
  });
  /* ───────── 한 벌 만들기 ─────────
     canvas  : 게임 화면 (108 × 235)
     spill   : 폰 틀 밖으로 넘친 얼음을 그릴 캔버스 (108 × 60, 없어도 된다)
     reduce  : 움직임 줄이기
     onChange: 상태가 바뀔 때 (mode, score)
     onCue   : 안내가 바뀔 때 (강조할 키, 글, 작은 글)
     onBang  : 짧게 띄울 말 ("딱!")
     visible : 폰이 화면에 보이는지. 안 보이면 시계가 멈춘다 */
  function create(opts) {
    const cv = opts.canvas, g = cv.getContext('2d');
    const sp = opts.spill || null, sg = sp ? sp.getContext('2d') : null;
    const SPILL_H = sp ? sp.height : 0;
    const reduce = !!opts.reduce;
    const onChange = opts.onChange || function () {};
    const onBang = opts.onBang || function () {};
    /* 앱 사본에만 있는 자리입니다 — 그림은 그대로 두고 **진동과 효과음**만 붙입니다.
       kind: start · shave · spill · top · wrong · serve · exact · over */
    const feel = opts.onFeel || function () {};
    const visible = opts.visible || (() => true);
    /* `quiet()` 가 참이면 **큰 점수 글자(×N · +N!)를 띄우지 않습니다.**
       랜딩 폰 화면에 제목이 얹혀 있는 동안 그 글자가 제목에 붙어 보여서 넣었습니다(2026-11-27).
       주지 않으면 늘 거짓이라 index.html·play.html 의 모습은 그대로입니다. */
    const quiet = opts.quiet || (() => false);
    /* 위 띠(점수·시계)를 좌우로 들여 쓰는 칸 수. 폰 틀의 둥근 모서리와, 앱 가로 화면에서는
       화면 양옆의 안전 영역(노치·섬)에 글자가 가리지 않게 하는 값이다.
       숫자 대신 **함수**를 줘도 된다 — 창이 바뀔 때마다 다시 물어본다(앱이 그렇게 쓴다). */
    const insetOpt = opts.inset == null ? 12 : opts.inset;
    const safeIn = () => {
      const v = typeof insetOpt === 'function' ? insetOpt() : insetOpt;
      return Number.isFinite(v) ? Math.max(2, v) : 12;
    };
    const padBand = opts.padBand !== false;                  // false 면 검은 패드 자리 없이 계산대로 채운다
    let bottom = cv.height;

    /* ── 창에 맞춘 배치 ───────────────────────────────────────────────
       캔버스 크기는 창이 정한다. **세로로 길면 사이트와 같은 배치(TALL)**, **가로로 길면 납작한 배치(FLAT)** 를
       고르고, 어느 쪽이든 **가게는 늘 가운데 108칸 그대로** 둔 채 남는 폭을 벽과 계산대가 채운다
       (`off` 만큼 옮긴 사본 S·SIGN). 창이 바뀌면(돌리기 등) 다시 잡고,
       이미 걸어가던 손님과 날아가던 얼음 덩어리도 같은 만큼 옮겨 준다. */
    let W = 0, S = TALL, SIGN = TALL.sign, off = 0;
    function relayout() {
      bottom = cv.height;
      const w = Math.max(108, Math.round(cv.width) || 108);
      const lay = layoutFor(w, bottom);
      if (w === W && lay === base) return;
      const d = ((w - 108) >> 1) - off;
      W = w; off += d; base = lay;
      S = Object.assign({}, lay, { cx: lay.cx + off, mX: lay.mX + off });
      SIGN = Object.assign({}, lay.sign, { x: lay.sign.x + off });
      bearX += d; bearTo += d;
      chunks.forEach((c) => { c.x += d; });
      crowd.forEach((c) => { c.x += d; });
    }
    let base = TALL;
    /* 그릇에 쌓인 얼음의 겉면·꼭대기 (배치마다 그릇 자리가 다르므로 여기서 잰다) */
    const surf = (u, apex) => Math.round(S.rimY + (1 - u * u) * (apex - S.rimY));
    const apexOf = (lv) => Math.round(S.rimY - lv * (S.rimY - S.topY));
    /* 넓은 방에서도 손님이 들어오고 나가는 **시간**은 같게 (걷는 거리에 맞춰 빠르기를 키운다) */
    const walkScale = () => (W + 40) / 148;

    /* 점수 효과 글의 크기와 자리. 판이 비킬지 판단하는 데도 같은 계산을 씁니다.
       **지우지 마십시오** — draw 안 두 곳에서 부릅니다(효과를 그릴 때와 판을 비킬지 볼 때). */
    const FXMAX = 98;
    const fxSize = (kind, str) => {
      let sc = kind === 'total' ? 3 : 2, w = tw(str, sc) + 2;
      while (sc > 1 && w > FXMAX) { sc--; w = tw(str, sc) + 2; }
      return { sc, w };
    };
    const fxX = (w) => Math.max(off + 3, Math.min(SIGN.x - 2 - w, S.cx - (w >> 1)));
    /* 벽에 걸린 레시피 판 (어느 토핑이 어느 방향인지). 가게와 같이 옮겨 다닌다 */
    const recipeSign = (gg) => {
      const { x, y, w, h } = SIGN;
      box(gg, x, y, w, h, C.paper, C.line);
      SIGN_ROWS.forEach((d, i) => {
        const ry = y + 3 + i * 11;                           // 한 줄 9, 사이 2
        /* 판에서는 화살표가 홀로 놓이므로 **테를 네 방향으로** 두릅니다.
           주문 줄처럼 한쪽(왼위)에만 두면 ▼·◀ 가 한쪽만 두꺼워 다른 모양처럼 보입니다. */
        [[-1, 0], [1, 0], [0, -1], [0, 1]].forEach(([dx, dy]) => arrow(gg, d, x + 3 + dx, ry + 1 + dy, C.k));
        arrow(gg, d, x + 3, ry + 1, TOP[d]);
        ICON[d](gg, x + 13, ry);
      });
    };

    let mode = 'demo';                                       // demo 시연 · play 게임 · over 결과
    let left = T0, score = 0, served = 0, combo = 0, elapsed = 0;
    let exacts = 0;                                          // 정확한! 로 낸 그릇 수 (결과 화면에 보여 줍니다)
    /* 그릇 콤보의 "분위기" (2026-11-27 사용자 "숫자로 보여 주지 않고 분위기로").
       연달아 낼수록 1 에 가까워지고, 실수하면 한순간에 식습니다. draw() 안의 `heat`(붉은 임박)와는 다른 것입니다. */
    let warm = 0;
    let bestHit = false;                                     // 최고 기록을 넘어선 순간 한 번만 알립니다
    /* 이번 판을 시작할 때의 최고 기록. 조작 구분은 **끝나야** 정해지므로 둘 다 적어 두고 나중에 고릅니다 */
    let bestStart = { key: 0, touch: 0 };
    let level = 0, iceReq = 6, wantIce = .54, want = [], at = 0, tops = [];
    let topCombo = 0, exact = false;                         // 토핑 콤보(틀린 뒤부터) · 기준선 띠 안에서 담았는지
    let phase = 'make', pt = 0, wrong = 0, shaveT = 0, crank = 0;
    let flakes = [], fx = [], tpops = [], sparks = [], hearts = [];
    /* 화면에 뜨는 네 가지 효과: ice [+1] · mult [×N] · total [+N!] 셋은 캔버스, [정확한! ×2] 는 HTML 띠(onBang) */
    const LIFE = { ice: .4, mult: .28, total: .7 };
    const puff = (kind, s2, delay) => {
      if (kind === 'ice') fx = fx.filter((f) => f.kind !== 'ice');   // 연타해도 겹쳐 쌓이지 않는다
      if (reduce) { fx = [{ kind, s: s2, t: LIFE[kind] * .4 }]; return; }
      fx.push({ kind, s: s2, t: -(delay || 0) });
    };
    let bearX = 82, bearTo = 82, scarf = SCARF[0];       // 가게 기준(가운데 108칸), relayout 이 옮긴다
    let qA = 0;               // 손님이 바뀌는 사이에 눌린 A. 버리지 않고 새 그릇에 넣는다 (많아야 둘)
    let auto = true, autoAt = 0, last = 0, tnow = 0, ticker = 0;
    let coach = '', coachT = 0, brief = false;
    /* 3·2·1: cdN 이 0 보다 크면 세는 중이고, 그동안 시계도 입력도 멈춰 있다 */
    let cdN = 0, cdT = 0;
    /* 조작 구분: 한 번이라도 키보드·물리 버튼을 쓰면 키보드 순위표로 간다 */
    let usedKey = false;
    /* 숨은 커맨드 */
    let buf = '', bufAt = 0, iceTint = null, nightT = 0, chunks = [], crowd = [];
    const onCue = opts.onCue || function () {};
    const COACHED = 'bingsu.coached';
    const seen = () => { try { return !!localStorage.getItem(COACHED); } catch (e) { return false; } };
    const mark = () => { try { localStorage.setItem(COACHED, '1'); } catch (e) {} };
    function cue() {
      /* 시연 중에는 글을 띄우지 않습니다 (2026-11-26 사용자 "눌러서 시작 팝업은 지우고").
         대신 A 단추만 은은히 강조해 말 없이 알립니다 */
      if (mode === 'demo') return onCue('a', '', '');
      /* 3·2·1 을 세는 동안에는 글을 띄우지 않습니다 — 숫자가 화면 한가운데에 크게 오면서
         알약과 정면으로 겹쳤습니다(43판). 다 세자마자 바로 뜹니다. */
      if (mode === 'play' && cdN > 0) return onCue('', '', '');
      if (mode === 'play' && coach === 'shave') return onCue('a', usedKey ? 'J 를 눌러서 쌓고!' : 'A 를 눌러서 쌓고!', brief ? '' : '가는 선을 딱 넘기면 바로 토핑!');
      if (mode === 'play' && coach === 'top') return onCue('dirs', usedKey ? 'WASD 로 토핑을 올리자!' : '화살표로 토핑을 올리자!', brief ? '' : '그릇 위 화살표대로요');
      onCue('', '', '');
    }

    const ready = () => level >= wantIce;
    const inBand = () => level >= wantIce && level < wantIce + RISE;   // "정확한!" 띠
    const frozen = () => at > 0;                              // 첫 토핑이 올라가면 얼음은 멈춘다
    const meltRate = () => (level > 1 ? .5 : .015 + Math.min(.02, served * .0025));
    const orderLen = () => Math.min(TOP_MAX, 2 + Math.floor(served / 3));

    function newOrder() {
      const n = orderLen();
      want = [];
      for (let i = 0; i < n; i++) {
        let k = DIRS[Math.random() * 4 | 0];
        while (k === want[i - 1]) k = DIRS[Math.random() * 4 | 0];
        want.push(k);
      }
      // 손님이 주문하는 얼음 수. A 를 그만큼 누르면 기준선을 넘는다. 진행할수록 큰 주문이 섞인다
      const maxIce = Math.min(10, 6 + Math.floor(served / 2));
      iceReq = ICE_MIN + Math.floor(Math.random() * (maxIce - ICE_MIN + 1));
      wantIce = iceReq * RISE;
      at = 0; tops = []; level = 0; topCombo = 0; exact = false; phase = 'make'; pt = 0;
      scarf = SCARF[served % SCARF.length];
      bearX = W + 20; bearTo = S.cx + S.bear;                                    // 다음 손님이 오른쪽에서 들어온다
    }
    /* byKey: 이 판을 키보드로 시작했는지. 사용자가 "키보드로 입력을 한번이라도 받으면
       키보드 리더보드로" 라고 한 대로(2026-11-27), 시작 입력도 한 번으로 셉니다. */
    function startGame(byKey) {
      mode = 'play'; auto = false;
      left = T0; score = 0; served = 0; combo = 0; elapsed = 0;
      exacts = 0; warm = 0; bestHit = false;
      bestStart = { key: bestOf('key'), touch: bestOf('touch') };
      flakes = []; fx = []; tpops = []; sparks = []; hearts = [];
      brief = seen(); coach = 'shave'; coachT = 0;
      cdN = CD_N; cdT = 0;                                    // 3·2·1 을 세고 나서 시계가 간다
      usedKey = !!byKey; chunks = []; crowd = []; qA = 0;
      newOrder(); bearX = S.cx + S.bear; startTicker(); onChange(mode, score); cue(); draw(); feel('start');
    }
    function endGame() {
      mode = 'over'; left = 0; coach = ''; clearInterval(ticker); feel('over');
      bestBump(usedKey ? 'key' : 'touch', score);
      onChange(mode, score); cue(); draw();
    }

    function shave() {
      if (mode === 'over') return;
      if (phase !== 'make') { if (qA < 2) qA++; return; }     // 넘어가는 사이라면 적어 두고 새 그릇에 넣는다
      if (frozen()) return;                                   // 토핑을 올리는 동안에는 안 는다
      // 기준선까지는 한 번에 RISE 만큼. 그릇이 찬 뒤로는 더 빨리 솟아 화면 밖으로 넘친다
      const counted = level < wantIce;                        // 주문한 얼음 수까지만 센다
      level = Math.min(3.4, level + (level < 1 ? RISE : .26));
      if (counted) puff('ice', '+1');
      if (level > SPILL_AT) combo = 0;                       // 화면 밖으로 쏟으면 그릇 콤보가 끊긴다
      feel(level > SPILL_AT ? 'spill' : 'shave');
      shaveT = .4;
      if (!reduce) for (let n = 0; n < 3; n++)
        flakes.push({ x: (Math.random() * 7 | 0) - 3, y: 0, vy: 34 + Math.random() * 24, vx: (Math.random() - .5) * 7 });
    }
    function topping(k) {
      if (mode === 'over' || phase !== 'make') return;
      if (!ready()) { wrong = .3; return; }                   // 아직 기준선 아래 (실수로 치지 않는다)
      if (want[at] !== k) {                                   // 레시피와 다르면 올라가지 않고 토핑 콤보가 끊긴다
        wrong = .45; topCombo = 0; combo = 0; feel('wrong'); return;
      }
      if (at === 0) {                                         // 첫 토핑을 올리는 순간 얼음이 고정된다
        exact = inBand();                                     // 기준선 바로 위 띠 안이면 두 배
        // 판정만 해 두고, 보여 주는 것은 다 쌓인 뒤다
      }
      tops.push({ u: (at - (want.length - 1) / 2) * .52 + (Math.random() - .5) * .2, c: TOP[k], t: reduce ? 1 : 0 });
      at++; topCombo++; feel('top');
      if (at >= want.length) serveBowl();
    }
    function serveBowl() {
      served++; combo++;
      if (exact) exacts++;
      /* 그릇 점수 = 주문한 얼음 수 × 토핑 콤보 × (정확한! 이면 2) × **그릇 배수**
         (2026-11-27 사용자 "그릇 콤보가 점수에 곱해집니다"). 배수는 숫자로 띄우지 않고
         분위기(금빛 가루·달아오른 빙수기)로 보여 주며, 그릇이 나갈 때 점수 옆에만 붙습니다. */
      const mult = multOf(combo);
      const bonus = iceReq * topCombo * (exact ? 2 : 1) * mult;
      score += bonus;
      // 마지막 토핑과 **같은 순간**에 xN 과 "정확한! ×2" 가 함께 뜨고, 이어서 총점.
      // 기다림 없이 0초에 보이고 전체가 1초 안에 끝난다
      fx = fx.filter((f) => f.kind !== 'ice');     // 남아 있던 [+1] 은 거둔다 — 한 번에 글자 둘까지
      puff('mult', 'x' + topCombo, 0);
      if (exact) onBang('정확한! ×2');
      puff('total', mult > 1 ? '+' + bonus + '! x' + mult : '+' + bonus + '!', .28);
      feel(exact ? 'exact' : 'serve');
      phase = 'serve'; pt = 0; bearTo = W + 20;               // 손님이 나간다
      if (mode === 'play') {
        const b = exact ? T_EXACT : T_OK;                     // 맞춰야 시간이 더 는다
        left = Math.min(TCAP, left + b);
        if (!reduce) tpops.push({ s: '+' + b, t: 0 });
      }
      if (!reduce) {                                         // 점수 글자와 겹치지 않게 양을 줄이고 늦춘다
        for (let i = 0; i < 7; i++) sparks.push({ x: S.cx + (Math.random() - .5) * 36, y: S.rimY - Math.random() * 18, t: -.2 - Math.random() * .2, v: 10 + Math.random() * 14 });
        const n = Math.min(3, 1 + (combo >> 2));
        for (let i = 0; i < n; i++) hearts.push({ x: S.cx + 52 + (i - n / 2) * 6, t: -.35 - i * .14 });
      }
    }

    /* 움직임을 끈 자리에서는 1초마다 시계만 움직인다 */
    function startTicker() {
      clearInterval(ticker);
      if (!reduce) return;
      ticker = setInterval(() => {
        if (mode !== 'play' || !visible()) return;
        if (cdN > 0) { cdN--; if (cdN === 0) cue(); draw(); return; }   // 움직임 줄이기에서는 1초에 한 칸
        left -= 1; elapsed += 1;
        if (phase === 'make' && !frozen()) level = Math.max(0, level - meltRate());
        if (left <= 0) { left = 0; endGame(); return; }
        draw();
      }, 1000);
    }

    /* 폰이 화면에서 나가면 패드는 반응을 보이지 않습니다 — 아래로 내려간 패드는 단락 넘기기용이고,
       보이지도 않는 게임이 A 를 연타하는 것처럼 보이면 안 되기 때문입니다
       (2026-11-27 사용자 "하단에 가상 패드가 위치하면 … 그거도 이제 안눌리게").
       아래 자리에서 패드를 눌렀을 때의 눌림 표시는 페이지 쪽이 따로 켭니다. */
    const flashKey = (k) => {
      if (!visible()) return;
      const b = document.querySelector('[data-k="' + k + '"]');
      if (b) { b.classList.add('hit'); setTimeout(() => b.classList.remove('hit'), 110); }
    };
    /* 숨은 커맨드 모으기. 하나가 터지면 true 를 돌려준다 —
       결과 화면에서 A 로 끝나는 커맨드(bababa·bbaabbaa·uuddlrlrba)가 "다시 하기"로 먹히지 않게 하려고. */
    function egg(k) {
      const ch = EGG_CH[k];
      if (!ch) return false;
      const now = Date.now(), gap = now - bufAt;
      buf = (gap > 60 && gap < 1200 ? buf : '') + ch;         // 너무 빠르거나 느리면 끊는다
      if (buf.length > 14) buf = buf.slice(-14);
      bufAt = now;
      for (const e of EGGS) {
        if (!buf.endsWith(e.keys)) continue;
        if (longerPending(buf, e.keys.length)) continue;       // 더 긴 커맨드가 아직 들어오는 중이다
        buf = '';
        if (e.kind === 'tint') iceTint = e.v;
        else if (e.kind === 'night') nightT = 22;
        else if (e.kind === 'launch') for (let i = 0; i < 9; i++) chunks.push({ x: S.cx, y: S.outletY + i, vx: 70 + i * 6, vy: -24 - i * 3, t: 0 });
        else if (e.kind === 'crowd') for (let i = 0; i < 4; i++) crowd.push({ x: W + 14 + i * 22, s: SCARF[i % SCARF.length] });
        onBang(e.msg);
        if (!reduce) for (let i = 0; i < 9; i++) sparks.push({ x: S.cx + (Math.random() - .5) * 46, y: S.rimY - Math.random() * 26, t: 0, v: 12 + Math.random() * 16 });
        return true;
      }
      return false;
    }

    /* 실제로 가게를 움직이는 부분. 시연의 자동 조작도 이걸 씁니다 — act() 를 거치면
       시연의 A 가 게임을 시작시켜 버리므로 반드시 나누어 두어야 합니다. */
    function drive(k) {
      if (k === 'a') shave();
      else if (k !== 'b') topping(k);           // B 는 빈 버튼: 게임에는 아무 일도 없다
      if (reduce) { tops.forEach((o) => { o.t = 1; }); if (phase === 'serve') newOrder(); draw(); }
    }
    /* 사람이 누른 것. 돌려주는 값은 페이지가 할 일입니다:
       'again' 이면 다시 하기(랜딩은 전용 페이지로 넘어갑니다) */
    function act(k, fromKey) {
      if (fromKey) usedKey = true;
      flashKey(k);
      if (mode === 'demo') {                                  // 시연에서는 A 만 시작 단추다
        if (k !== 'a') return '';
        startGame(fromKey);
        return 'started';
      }
      if (mode === 'over') {                                  // 커맨드가 터지면 다시 하지 않는다
        if (egg(k)) return 'egg';
        return k === 'a' ? 'again' : '';
      }
      if (cdN > 0) return '';                                 // 세는 동안은 받지 않는다 (첫 그릇을 망치지 않게)
      egg(k);
      drive(k);
      return '';
    }

    function step(dt, t) {
      relayout();
      tnow = t;
      if (shaveT > 0) { shaveT -= dt; crank += dt * 9; } else crank += dt * 1.1;
      if (wrong > 0) wrong -= dt;
      pt += dt;

      if (cdN > 0) { cdT += dt; while (cdT >= CD_S && cdN > 0) { cdT -= CD_S; cdN--; } if (cdN === 0) cue(); }
      if (mode === 'play' && !bestHit && score > 0) {         // 최고 기록을 넘는 순간 한 번만
        const b = bestOf(usedKey ? 'key' : 'touch');
        if (b > 0 && score > b) { bestHit = true; onBang('최고 기록!'); }
      }
      warm += ((combo >= 2 ? Math.min(1, combo / 9) : 0) - warm) * Math.min(1, dt * (combo ? 2.2 : 9));
      if (mode === 'play' && visible() && cdN === 0) {
        left -= dt; elapsed += dt;
        if (left <= 0) { left = 0; endGame(); }
      }
      if (mode !== 'over') {
        if (phase === 'make') { if (!frozen()) level = Math.max(0, level - dt * meltRate()); }
        else if (pt > SERVE_WAIT) {                           // 효과가 끝나기를 기다리지 않는다
          newOrder();
          while (qA > 0) { qA--; shave(); }                    // 넘어가는 사이에 눌린 A 를 되살린다
        }
      }
      if (mode === 'play' && coach && cdN === 0) {             // 세는 동안 안내가 혼자 넘어가지 않게
        coachT += dt;
        if (coach === 'shave' && (ready() || (brief && coachT > 1.8))) { coach = 'top'; coachT = 0; cue(); }
        else if (coach === 'top' && (at > 0 || (brief && coachT > 1.8))) { coach = ''; mark(); cue(); }
      }
      // 낸 뒤에는 빠르게 빠져 다음 주문이 열리기 전에 화면 밖으로 나간다 (손님이 튀어 보이지 않게)
      const bspd = (phase === 'serve' ? BEAR_OUT : BEAR_IN) * walkScale();
      bearX += Math.sign(bearTo - bearX) * Math.min(Math.abs(bearTo - bearX), bspd * dt);
      if (nightT > 0) nightT -= dt;
      chunks = chunks.filter((c) => { c.t += dt; c.x += c.vx * dt; c.y += (c.vy + c.t * 90) * dt; return c.t < 2 && c.x < W + 40; });
      crowd = crowd.filter((c) => { c.x -= 46 * dt; return c.x > -18; });

      const apex = apexOf(level);
      flakes = flakes.filter((f) => { f.y += f.vy * dt; f.x += f.vx * dt; return S.outletY + f.y < surf(0, apex) - 1; });
      tops.forEach((o) => { o.t = Math.min(1, o.t + dt * 4); });
      fx = fx.filter((p) => { p.t += dt; return p.t < LIFE[p.kind]; });
      tpops = tpops.filter((p) => { p.t += dt; return p.t < 1.1; });
      sparks = sparks.filter((s) => { s.t += dt; if (s.t > 0) s.y -= s.v * dt; return s.t < .6; });
      hearts = hearts.filter((h) => { h.t += dt; return h.t < 1.1; });

      // 시연도 폰이 보일 때만 움직입니다 — 안 보이는 가게가 혼자 돌아가지 않게
      if (mode === 'demo' && auto && visible() && t > autoAt) { // 시연은 기준선에서 멈춘다 (넘치지 않는다)
        if (phase !== 'make') autoAt = t + .2;
        else if (!ready()) { flashKey('a'); drive('a'); autoAt = t + .16; }
        else { flashKey(want[at]); drive(want[at]); autoAt = t + .4; }
      }
    }

    /* 쌓인 얼음 한 겹. 폰 화면용(yOff 0)과 틀 밖 넘침용(yOff SPILL_H)에 같은 그림을 그린다 */
    function mound(ctx, yOff, apex) {
      const lit = iceTint ? iceTint[0] : C.w, shade = iceTint ? iceTint[1] : C.i;
      for (let x = -S.hw; x <= S.hw; x++) {
        const u = x / S.hw, top = surf(u, apex);
        if (top >= S.rimY) continue;
        px(ctx, u > .45 ? shade : lit, S.cx + x, top + yOff, 1, S.rimY - top);
        px(ctx, C.line, S.cx + x, top - 1 + yOff, 1, 1);
      }
    }

    function draw() {
      relayout();
      g.clearRect(0, 0, W, Math.max(H, bottom));
      if (sg) sg.clearRect(0, 0, W, SPILL_H);
      const apex = apexOf(level), ok = ready();
      const danger = mode === 'play' && left > 0 && left <= 5;
      const urge = danger ? (reduce ? .55 : Math.max(0, (left % 1 - .62) / .38)) : 0;

      /* 벽과 계산대 */
      const night = nightT > 0;                               // 숨은 커맨드: 야간 영업
      /* 시간이 얼마 없으면 **빙수와 빙수기 뒤 바탕만** 붉게 맥박친다(1초에 한 번).
         앞의 것들(빙수기·그릇·얼음·토핑·손님·레시피·글자)은 평소 색 그대로 그 위에 그려진다. */
      const heat = danger ? .18 + urge * .5 : 0;
      const red = night ? '#6b2c33' : '#f0998d';
      let wall = night ? '#2b3b52' : C.sky, grout = night ? '#38506b' : '#cde5ec';
      let lip = night ? '#3d5574' : '#e8f6f9';
      if (heat) { wall = mix(wall, red, heat); grout = mix(grout, red, heat * .8); lip = mix(lip, red, heat); }
      px(g, wall, 0, S.barH, W, S.counterY - S.barH);
      px(g, lip, 0, S.barH, W, 2);
      for (let y = S.barH + 4, n = 0; y < S.counterY - 1; y += 10, n++) {
        px(g, grout, 0, y, W, 1);
        for (let x = (n % 2 ? 0 : 11); x < W; x += 22) px(g, grout, x, y + 1, 1, 9);
      }
      px(g, heat ? mix('#c8e1e9', red, heat * .8) : '#c8e1e9', 0, S.counterY - 12, W, 1);

      /* 레시피 판은 벽에 걸린 것이므로 여기서(빙수기·그릇·손님보다 뒤에) 그립니다.
         끝난 화면에서는 어두워진 위에 점수판이 같은 자리를 쓰므로 그리지 않습니다. */
      if (mode !== 'over') {
        /* 배수가 붙은 "+N! xN" 은 글이 넓어 판 앞까지 옵니다. 글자를 줄이는 대신
           그 0.7초 동안만 판을 옅게 비켜 줍니다 — 점수가 읽히는 쪽이 먼저입니다. */
        const busy = fx.some((p) => {
          if (p.t < 0 || p.kind === 'ice') return false;
          const w = fxSize(p.kind, p.s).w;
          return fxX(w) + w > SIGN.x - 1;
        });
        g.globalAlpha = busy ? .28 : 1;
        recipeSign(g);
        g.globalAlpha = 1;
      }
      const padTop = padBand ? S.padY : bottom;
      px(g, C.counter, 0, S.counterY, W, padTop - S.counterY);
      px(g, '#eef9fc', 0, S.counterY, W, 1);
      px(g, C.b, 0, S.counterY + 2, W, 1); px(g, C.B, 0, S.counterY + 3, W, 1);
      px(g, '#a8c4ce', 0, S.counterY + 5, W, padTop - S.counterY - 5);
      for (let x = 9; x < W; x += 18) px(g, '#95b2bd', x, S.counterY + 5, 1, padTop - S.counterY - 5);

      /* ── 시간: 그릇 **바로 아래** 계산대에 줄어드는 가는 막대 (2026-11-27 사용자 "시간은 그릇 아래 막대 좋고").
         그릇을 보는 동안 곁눈으로 들어오게 한 것입니다. 위 띠의 숫자는 거드는 역할로 작게만 남겼습니다. */
      {
        const bx0 = S.cx - 28, bw0 = 88, by0 = S.counterY + 6;
        const u = Math.max(0, Math.min(1, left / TCAP));
        px(g, '#17323f', bx0 - 1, by0 - 1, bw0 + 2, 6);          // 바탕 홈
        px(g, '#6e94a0', bx0, by0, bw0, 4);
        const fill = danger ? (urge > .45 ? '#ff6b5e' : C.r) : (warm > .02 ? mix(C.a, C.l, warm * .6) : C.a);
        px(g, fill, bx0, by0, Math.round(bw0 * u), 4);
        px(g, danger ? '#ffd9d2' : '#e3f4fa', bx0, by0, Math.round(bw0 * u), 1);
      }

      /* 빙수기 */
      px(g, C.k, S.mX + 4, S.shopY, 2, S.mY - S.shopY);
      px(g, C.k, S.mX + S.mW - 6, S.shopY, 2, S.mY - S.shopY);
      px(g, C.k, S.mX - 1, S.mY - 1, S.mW + 2, S.mH + 2);
      px(g, warm > .02 ? mix(C.s, C.l, warm * .55) : C.s, S.mX, S.mY, S.mW, S.mH);
      px(g, warm > .02 ? mix(C.w, C.l, warm * .7) : C.w, S.mX + 1, S.mY + 1, S.mW - 2, 2);
      px(g, C.d, S.mX, S.mY + S.mH - 2, S.mW, 2);
      px(g, C.r, S.mX + 3, S.mY + 9, S.mW - 6, 7);
      for (let i = 0; i < 3; i++) px(g, C.w, S.mX + 9 + i * 6, S.mY + 11, 2, 2);
      px(g, C.k, S.cx - 3, S.mY + S.mH, 6, 2); px(g, C.k, S.cx - 2, S.mY + S.mH + 2, 4, 1);
      const kx = S.mX - 3, ky = S.mY + 11, kr = 8;
      g.strokeStyle = C.k; g.lineWidth = 1;
      g.beginPath(); g.arc(kx + .5, ky + .5, kr, 0, Math.PI * 2); g.stroke();
      for (let i = 0; i < 3; i++) {
        const an = crank + i * Math.PI * 2 / 3;
        g.beginPath(); g.moveTo(kx + .5, ky + .5); g.lineTo(kx + .5 + Math.cos(an) * kr, ky + .5 + Math.sin(an) * kr); g.stroke();
      }
      px(g, C.r, Math.round(kx + Math.cos(crank) * kr) - 1, Math.round(ky + Math.sin(crank) * kr) - 1, 3, 3);

      /* 쌓인 얼음 — 넘치면 폰 틀 밖으로도 삐져나온다 */
      if (level > .012) {
        mound(g, 0, apex);
        if (sg && apex < 0) mound(sg, SPILL_H, apex);           // 폰 틀 위로 삐져나온 부분
      }
      tops.forEach((o) => {
        const x = S.cx + Math.round(o.u * S.hw * .78), y = surf(o.u * .78, apex) + 1 - Math.round((1 - o.t) * 12);
        px(g, o.c, x - 1, y - 1, 3, 2); px(g, o.c, x, y - 2, 1, 1);
      });
      if (phase === 'serve') {
        const y = surf(0, apex);
        px(g, '#ee6a50', S.cx - 2, y - 5, 5, 4); px(g, '#ee6a50', S.cx - 1, y - 6, 3, 1);
        px(g, '#ffb4a0', S.cx - 1, y - 4, 1, 1); px(g, C.good, S.cx, y - 7, 1, 2);
      }
      /* 놋그릇 */
      for (let y = 0; y < S.bowlH; y++) {
        const t = y / S.bowlH, half = Math.round(S.bowlW / 2 * (1 - .42 * t * t)), Y = S.rimY + y;
        px(g, C.B, S.cx - half, Y, half * 2 + 1, 1);
        px(g, C.b, S.cx - half + 1, Y, half * 2 - 1, 1);
        px(g, C.l, S.cx - half + 2, Y, Math.max(1, Math.round(half * .45)), 1);
        px(g, C.B, S.cx + half - 2, Y, 2, 1);
      }
      const rimL = S.cx - (S.bowlW >> 1) - 1;
      px(g, C.l, rimL, S.rimY - 1, S.bowlW + 3, 2);
      px(g, C.B, rimL, S.rimY + 1, S.bowlW + 3, 1);
      px(g, C.B, S.cx - 8, S.rimY + S.bowlH, 17, 2);

      /* 기준선: 손님이 원하는 얼음 양. 딱 넘겨서 담아야 점수가 크다.
         **얼음은 가는 선의 위치로 읽습니다** — "띠 안이면 그릇이 빛난다"는 안은 2026-11-27 사용자가 거절했습니다.
         단계에 따라 하나만 밝힙니다: 얼음 단계에는 또렷이, 첫 토핑이 올라가면(얼음 고정) 물러납니다. */
      if (mode !== 'over' && phase === 'make') {
        const yg = apexOf(wantIce), yb = apexOf(wantIce + RISE);     // 기준선과 그 바로 위 "정확한!" 띠
        const band = inBand(), c = band ? C.good : ok ? C.b : C.zone;
        const dim = frozen() ? .34 : 1;                              // 토핑 단계에서는 뒤로 물러난다
        g.globalAlpha = (exact && at > 0 ? .55 : band ? .4 : .22) * dim;
        px(g, band ? C.good : C.zone, S.cx - 24, yb, 47, Math.max(1, yg - yb));
        g.globalAlpha = dim;
        for (let x = -24; x <= 22; x += 3) px(g, c, S.cx + x, yg, 2, 1);
        for (let x = -24; x <= 22; x += 6) px(g, c, S.cx + x, yb, 2, 1);
        arrow(g, 'right', S.cx - 33, yg - 3, c);
        g.globalAlpha = 1;
      }

      /* 손님. 그릇이 나가면 화면 밖으로 걸어 나가고 다음 손님이 들어온다 */
      if (bearX < W + 19) {
        let fr = 0;
        if (level > 1.15) fr = 5;                              // 넘치면 놀란다
        else if (wrong > 0) fr = 5;
        else if (phase === 'serve') fr = (tnow * 7 | 0) % 2 ? 4 : 3;
        else if (tnow % 3.4 < .14) fr = 2;
        else fr = (tnow * 1.9 | 0) % 2 ? 1 : 0;
        const bx = Math.round(bearX);
        sprite(g, BF[fr], { k: C.k, w: C.w, d: C.d, r: C.r, a: C.a, n: C.cheek, f: scarf }, bx, S.counterY - 16);
        if (night) px(g, C.k, bx + 3, S.counterY - 10, 10, 2);     // 밤에는 선글라스
      }
      crowd.forEach((c) => sprite(g, BF[0], { k: C.k, w: C.w, d: C.d, r: C.r, a: C.a, n: C.cheek, f: c.s }, Math.round(c.x), S.counterY - 16));
      chunks.forEach((c) => {                                  // 옆으로 날아간 얼음 덩어리
        const cx2 = Math.round(c.x), cy2 = Math.round(c.y);
        px(g, iceTint ? iceTint[0] : C.w, cx2, cy2, 3, 3);
        if (sg && cy2 < 0) px(sg, iceTint ? iceTint[0] : C.w, cx2, cy2 + SPILL_H, 3, 3);
      });
      hearts.forEach((h) => {
        if (h.t <= 0) return;
        g.globalAlpha = Math.max(0, Math.min(1, (1.1 - h.t) * 2));
        sprite(g, HEART, { e: C.berry }, Math.round(h.x), Math.round(S.counterY - 22 - h.t * 16));
        g.globalAlpha = 1;
      });
      sparks.forEach((s) => {
        if (s.t < 0) return;
        g.globalAlpha = Math.max(0, 1 - s.t / .6);
        px(g, C.a, Math.round(s.x), Math.round(s.y), 1, 1); g.globalAlpha = 1;
      });
      /* 그릇 콤보가 쌓일수록 떨어지는 가루가 금빛으로 물듭니다 (숫자 대신 분위기) */
      const flakeW = warm > .02 ? mix(C.w, C.l, warm) : C.w, flakeA = warm > .02 ? mix(C.a, C.b, warm) : C.a;
      flakes.forEach((f) => px(g, f.vx > 0 ? flakeW : flakeA, S.cx + Math.round(f.x), S.outletY + Math.round(f.y), 1, 1));
      /* 지금까지 센 얼음 수 (주문 값까지) */
      if (mode !== 'over' && phase === 'make') {
        const n = Math.min(iceReq, Math.round(level / RISE)), done = n >= iceReq;
        otext(g, String(n), S.cx - 34, S.rimY - 4, done ? '#a6f0cf' : C.w, C.k, 1);
      }

      /* ── 레시피: **그릇 바로 위**에, 지금 올릴 것 하나만 크게 (2026-11-27 사용자 결정)
         "하나의 게임 안에서 봐야할게 너무 많아" → 눈이 그릇 한 곳에 머물게 옮겼습니다.
         토핑 그림이 아니라 **방향 화살표**로 그리고, 어떤 토핑인지는 화살표 **색**으로만 남깁니다.
         빙수기 옆 레시피 여섯 칸과 주문 얼음 수 숫자는 **없앴습니다** — 얼음은 기준선 위치로 읽습니다. */
      {
        const ice = !frozen();                               // 얼음 단계인가 (단계마다 하나만 밝힙니다)
        const shake = wrong > 0 && !reduce ? (wrong * 40 | 0) % 2 ? 1 : -1 : 0;
        /* 자리: **기준선보다 아래, 그릇 테두리 바로 위**(y 116~130).
           기준선은 주문량에 따라 y 90~114 사이를 오가므로, 그 아래에 두어야 선을 가리지 않습니다. */
        const ry = S.recY, cxr = S.cx + shake;
        /* 화살표가 놓이는 자리는 빙수가 쌓이면 **하얀 얼음 위**입니다. 그대로 두면 묻히므로
           옅은 어두운 띠를 한 겹 깔아 어디서나 읽히게 합니다 (글자 상자가 아니라 띠 하나뿐입니다). */
        if (mode !== 'over' && at < want.length) {
          g.globalAlpha = ice ? .05 : .12;                   // 띠는 그림자처럼 아주 옅게만 (판으로 보이면 안 됩니다)
          px(g, '#0b1620', S.cx - 22, ry, 76, 15);              // 가장 낮은 기준선보다 아래에서 시작합니다
          px(g, '#0b1620', S.cx - 26, ry + 2, 84, 11);
          g.globalAlpha = 1;
        }
        /* **차례는 투명도가 아니라 크기와 자리로 나타냅니다** (2026-11-27 사용자
           "다음에 입력할 방향키가 흐려지면 색이 같은 애들이 있어서 구분이 잘 안되는").
           토핑은 색으로만 구분하는데, 옅어지면 네 색이 뒤(흰 얼음·벽)와 섞여 서로 비슷해집니다.
           재어 봄: 가장 가까운 짝(연유·인절미)의 색 거리 ΔE 가 또렷할 때 21.8, 투명도 .46 에서 9.8.
           그래서 ① 다음 것들도 **색은 흐리지 않고**, ② 작은 화살표에도 **어두운 테**를 두르고,
           ③ 얼음 단계의 흐림을 .46 → .75 로 올렸습니다(차례가 아님은 남기되 색은 살립니다). */
        g.globalAlpha = ice ? .75 : 1;                       // 얼음 단계에는 조금 가라앉히고, 토핑 단계에는 또렷이
        if (at < want.length) {
          const k = 2, bw = 14;                              // 지금 올릴 것: 두 배 크기
          arrowBig(g, want[at], cxr - (bw >> 1), ry, C.k, k); // 테
          arrowBig(g, want[at], cxr - (bw >> 1) + 1, ry + 1, TOP[want[at]], k);
          // 다음 것들: 오른쪽에 작게 줄지어 (리듬 게임의 다음 음표처럼). 크기로만 차례를 말합니다.
          for (let i = at + 1, n = 0; i < want.length && n < 4; i++, n++) {
            const nx = cxr + 11 + n * 10, ny = ry + 4;       // 테가 한 칸 삐져나오므로 사이를 9 → 10 으로
            arrow(g, want[i], nx - 1, ny - 1, C.k);          // 테 — 흰 얼음 위에서도 모양과 색이 살게
            arrow(g, want[i], nx, ny, TOP[want[i]]);
          }
          // 이미 올린 것: 왼쪽에 아주 작게 흐린 점으로만 (이건 고를 거리가 아니라 지나온 자취입니다)
          const keep = g.globalAlpha;
          for (let i = 0; i < at && i < 6; i++) {
            g.globalAlpha = keep * .5;
            px(g, i < at - topCombo ? C.d : TOP[want[i]], cxr - 13 - i * 4, ry + 6, 3, 3);
          }
          g.globalAlpha = keep;
        }
        g.globalAlpha = 1;
      }

      /* 점수 효과. 완성 묶음(xN · x2 · +N!)은 빙수기 위에 겹쳐 띄운다 —
         레시피 칸을 가리지 않고, 레시피 칸에 가리지도 않게 맨 앞에서 그린다. */
      const hush = quiet();
      fx.forEach((p) => {
        if (p.t < 0) return;                                 // 아직 차례가 아니다
        if (hush && p.kind !== 'ice') return;                // 제목이 얹혀 있는 동안은 큰 글자를 쉰다
        const life = LIFE[p.kind], u = Math.min(1, p.t / life), rise = reduce ? 0 : u;
        g.globalAlpha = Math.max(0, Math.min(1, (1 - u) * 3));
        if (p.kind === 'ice') {                              // 얼음 +1 은 그릇 왼쪽에 작게
          otext(g, p.s, S.cx - 34, S.rimY - 15 - Math.round(rise * 10), C.w, C.k, 1);
          g.globalAlpha = 1;
          return;
        }
        const { sc, w } = fxSize(p.kind, p.s);           // 오른쪽 끝은 되도록 레시피 판 앞까지만
        const x = fxX(w);
        const y = S.mY + 11 - ((sc * 5) >> 1) - Math.round(rise * 8);
        const ink = p.kind === 'mult' ? C.l : C.w;
        otext(g, p.s, x + 1, y, ink, C.k, sc);               // 판 없이 글자만, 테두리로 읽힌다
        g.globalAlpha = 1;
      });

      /* ── 위 띠 ──────────────────────────────────────────────
         점수와 시간은 모양부터 다르게 둔다(색만으로는 구분이 안 되니):
         · 점수 — 왼쪽, 눈송이 + 큰 숫자, 판 없음
         · 시간 — 오른쪽, 시계 + 작은 숫자를 '판' 위에, 판 안쪽 아래에 줄어드는 막대
         붉은 임박 효과는 시간 판에만 걸리고 점수는 물들지 않는다. */
      const safe = safeIn();
      px(g, C.k, 0, 0, W, S.barH);
      px(g, '#24505f', 0, S.barH - 1, W, 1);
      /* 점수는 게임 중에 **작게**만 둡니다 (2026-11-27). 주된 표시는 그릇이 나갈 때 빙수기 위에 뜨는 점수입니다.
         그릇 콤보 배지("x6")는 뺐습니다 — 배수는 숫자 대신 분위기로, 그리고 나갈 때 점수 옆에만 붙습니다. */
      const sStr = String(score);
      const ts = String(Math.max(0, Math.ceil(left)));
      const tws = tw(ts, 1);
      const tfill = danger ? (urge > .45 ? '#ff6b5e' : C.r) : C.a;
      const tu = Math.max(0, Math.min(1, left / TCAP));
      const flake = (x, y) => {                                  // 점수 옆 눈송이
        px(g, C.a, x, y, 5, 1); px(g, C.a, x + 2, y - 2, 1, 5);
        [[-1, -1], [1, 1], [1, -1], [-1, 1], [-2, -2], [2, 2], [2, -2], [-2, 2]]
          .forEach(([dx, dy]) => px(g, C.a, x + 2 + dx, y + dy, 1, 1));
      };
      const clock = (x, y, c) => {
        [[-2, -3], [-1, -3], [0, -3], [1, -3], [2, -3], [-3, -2], [3, -2], [-4, -1], [4, -1], [-4, 0], [4, 0],
         [-4, 1], [4, 1], [-3, 2], [3, 2], [-2, 3], [-1, 3], [0, 3], [1, 3], [2, 3]]
          .forEach(([dx, dy]) => px(g, c, x + dx, y + dy, 1, 1));
        px(g, c, x, y - 2, 1, 3); px(g, c, x, y, 3, 1);
      };
      let sc = 2;
      while (sc > 1 && tw(sStr, sc) > 40) sc--;
      if (!S.wide) {
        // 세로 배치: 점수는 왼쪽 큰 숫자, 시간은 오른쪽에 시계+숫자 **위아래로** 쌓고 그 아래 막대
        flake(safe, 15);
        otext(g, sStr, safe + 8, 11, C.w, C.k, sc);
        const pw2 = 11 + 3 + tws + 5, pxx = W - safe - pw2;
        // 판은 평소에 없앴다. 임박할 때만 붉은 판이 뜬다(그때는 경보니까)
        if (danger) box(g, pxx, 5, pw2, 23, '#c8323c', urge > .45 ? '#ffe1da' : '#8f2129');
        clock(pxx + 6, 12, danger ? C.w : C.a);
        otext(g, ts, pxx + 14, 10, C.w, C.k, 1);
        px(g, '#0b2630', pxx + 3, 19, pw2 - 6, 4);               // 줄어드는 막대 (시간 쪽에만 — 모양으로 구분된다)
        px(g, tfill, pxx + 4, 20, Math.round((pw2 - 8) * tu), 2);
      } else {
        /* 가로 배치: 띠가 14칸뿐이라 시계·숫자·막대를 **한 줄로 눕힌다**.
           점수와 시간을 가르는 것(자리·기호·형태)은 그대로다 — 왼쪽 눈송이+맨 숫자, 오른쪽 시계+막대 */
        flake(safe, 7);
        otext(g, sStr, safe + 8, 2, C.w, C.k, sc);
        const barw = 26, pw2 = 11 + tws + 4 + barw, pxx = W - safe - pw2;
        if (danger) box(g, pxx - 2, 1, pw2 + 4, 12, '#c8323c', urge > .45 ? '#ffe1da' : '#8f2129');
        clock(pxx + 4, 7, danger ? C.w : C.a);
        otext(g, ts, pxx + 11, 4, C.w, C.k, 1);
        const bx1 = pxx + 14 + tws;
        px(g, '#0b2630', bx1, 4, barw, 6);
        px(g, tfill, bx1 + 1, 5, Math.round((barw - 2) * tu), 4);
      }
      tpops.forEach((p) => {                                     // "+1·+2" 는 그릇 아래 막대 쪽에서 뜬다
        const y = S.counterY - 9 - Math.round(p.t * 9);
        g.globalAlpha = Math.max(0, Math.min(1, (1.1 - p.t) * 2.2));
        otext(g, p.s, W - safe - tw(p.s, 1) - 1, y, '#a6f0cf', C.k, 1);
        g.globalAlpha = 1;
      });

      /* ── 3·2·1 ──────────────────────────────────────────────
         글 팝업 대신 숫자만 크게 띄운다. 가게·손님·주문·기준선은 가리지 않아
         세는 동안 다음에 할 일을 미리 볼 수 있다 (판도 바탕도 깔지 않는다). */
      if (cdN > 0) {
        const u = Math.min(1, cdT / CD_S);                      // 이 칸에서 지난 정도
        const sc2 = !reduce && u < .12 ? 9 : 7;                 // 뜰 때만 한 번 커졌다 가라앉는다
        /* **게임 화면의 한가운데**에 뜹니다 (2026-11-27 사용자 "3 2 1 이거 화면 가운데서 시작했으면").
           가운데의 기준은 폰 화면 전체가 아니라 **그림이 그려지는 영역**(검은 패드 띠를 뺀 padTop)입니다.
           띠까지 넣어 재면 숫자가 계산대·패드 경계에 걸립니다. 랜딩은 y 0~156, 전용 페이지는 y 0~196 기준. */
        const ds = String(cdN), dw = tw(ds, sc2), dh = sc2 * 5;
        otext(g, ds, (W - dw) >> 1, (padTop - dh) >> 1, C.w, C.k, sc2);
      }

      /* ── 끝났을 때: 점수 ── */
      if (mode === 'over') {
        /* 앱 사본: 패드 띠가 없으면(padBand false) 화면 끝까지 어둡게 덮습니다 —
           사이트는 결과 판이 화면을 덮어 가려졌던 자리입니다. */
        g.globalAlpha = .74; px(g, '#0b1620', 0, S.barH, W, padTop - S.barH); g.globalAlpha = 1;
        const bw = 86, bh = 46, bx = (W - bw) >> 1, by = S.cardY;
        box(g, bx, by, bw, bh, C.milk, C.B);
        px(g, C.l, bx + 2, by + 1, bw - 4, 1);
        let rs = 4;
        while (rs > 1 && tw(sStr, rs) > bw - 10) rs--;
        text(g, sStr, bx + ((bw - tw(sStr, rs)) >> 1), by + 10, C.k, rs);
        const n2 = Math.min(12, served), dw = n2 * 6 - 2;
        for (let i = 0; i < n2; i++) px(g, DOTS[i % 4], bx + ((bw - dw) >> 1) + i * 6, by + 34, 4, 4);
        for (let x = bx + 3; x < bx + bw - 4; x += 4) px(g, C.B, x, by + bh - 2, 2, 1);
      }

      /* ── 아래: 패드가 앉는 검은 자리 (버튼은 HTML 이다) ── */
      if (padBand) { px(g, '#05070a', 0, S.padY, W, H - S.padY); px(g, '#161b21', 0, S.padY, W, 1); }

    }

    relayout();
    newOrder();
    bearX = S.cx + S.bear;
    cue();
    return {
      act, step, draw, start: startGame,
      get mode() { return mode; },
      get score() { return score; },
      get left() { return left; },
      get secs() { return Math.round(elapsed); },
      get bowls() { return served; },
      get src() { return usedKey ? 'key' : 'touch'; },
      get exacts() { return exacts; },
      get best() { return bestStart[usedKey ? 'key' : 'touch']; },
      get counting() { return cdN; },
      /* 지금 배치에서 HTML 글자를 놓을 자리 (칸 단위) — index.html 이 캔버스 칸에 맞춰 겹쳐 둔다 */
      get ui() { return { hint: S.hintY, bang: S.bangY, say: S.sayY, stat: S.statY, btn: S.btnY, wide: !!S.wide }; },
      stop() { clearInterval(ticker); },
    };
  }

  /* 순위표(서버 `/api/score`)는 **앱 사본에 없습니다** — 앱은 번들 안에서 외부 요청 없이 돕니다.
     닉네임 적어 올리기·공유도 그래서 없습니다. 개인 최고 기록(localStorage)은 그대로 있습니다. */
  return { create, grade, nextGrade, GRADES, best: { of: bestOf, bump: bestBump }, px, sprite, C, W, H, S, TOP, DIRS };
})();
