// ui/screens/Wireframe.mc — docs/15 v3 무충돌 레이아웃 렌더러. ViewModel 필드를 그리기만 한다 (할당·포맷·측정 0, dc.clear 는 MainView 1회).
// FR55 64MHz 소프트웨어 래스터: 빈 문자열 drawText 0회, 둥근 사각형·작은 원 대신 사각형, BufferedBitmap 0개 (docs/12 §1).
// W2D: FR55 VM 함수 호출 1회 ≈ 0.25ms → 보조 함수 없이 dc 네이티브 호출만 인라인 (호출 깊이 1).
// 예산 (docs/15 §1-4, MainView 2회 포함): 활성 Dc <= 24 · drawText <= 7 · fillRectangle <= 3 · arc/circle <= 1,
// 목록 Dc <= 18 · drawText <= 6 · fillRectangle <= 2 · arc 0. 세트 진행·단위 단계는 문자열/필 색으로만 (루프 0).
import Toybox.Graphics;
import Toybox.Lang;

module ViewModel {
    (:device)
    function render(dc as Graphics.Dc) as Void {
        var T = Graphics.COLOR_TRANSPARENT;
        var X = Graphics.FONT_XTINY;
        var C = Graphics.TEXT_JUSTIFY_CENTER;
        var CV = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var s = title;
        var c;
        if (list) {
            // 6텍스트 목록: L1 제목 · L-Div · L2/L5 이웃 행(흰색) · L-Bar + L3 선택 행(TINY) · L4 상세 · L6 인덱스.
            dc.setColor(titleColor, T);
            dc.drawText(104, 16, X, s, C);
            dc.setColor(divColor, T);
            dc.fillRectangle(46, 38, 116, 2);
            dc.setColor(PAL_TEXT, T);
            _text(dc, 46, X, rows[0]);
            _text(dc, 130, X, rows[2]);
            dc.setColor(color, T);
            dc.fillRectangle(18, 74, 4, 46);
            dc.drawText(104, 75, Graphics.FONT_TINY, rows[1], C);
            c = detailColor;
            dc.setColor(c, T);
            _text(dc, 99, X, detail);
            // L6 인덱스: 폐기 선택(L4 빨강)이면 빨강, 아니면 초록.
            dc.setColor(c == PAL_DANGER ? c : PAL_GO, T);
            dc.drawText(104, 168, X, footer, C);
            return;
        }
        // B0 외곽 3px 아크/링 (r=101).
        var degrees = arc;
        if (degrees > 0) {
            dc.setColor(arcColor, T);
            dc.setPenWidth(3);
            if (degrees >= 360) {
                dc.drawCircle(104, 104, 101);
            } else {
                dc.drawArc(104, 104, 101, Graphics.ARC_CLOCKWISE, 90, 90 - degrees);
            }
        }
        // B1 상단 상태 필 (y=17..37) · B6 추천/감량 필 (144..163) · B7 하단 BACK 필 (169..188): 같은 본문 루프.
        // 필 = 채움 사각형 + 중앙(VCENTER) 라벨, 필 폭 0 = 글자만. 필 글자: 빨강·파랑·검정 필은 흰색, 밝은 필은 검정.
        // c = 현재 dc 전경색: 같은 색 연속이면 setColor 생략 (B0+B1 배치 등).
        c = degrees > 0 ? arcColor : -1;
        for (var k = 0; k < 3; k++) {
            var top = k == 0;
            var ps = top ? header : (k == 1 ? line2 : badge);
            if (ps.length() != 0) {
                var pill = top ? headerPill : (k == 1 ? line2Pill : badgePill);
                var pc = pill & PILL_COLOR_MASK;
                var w = (pill >> PILL_WIDTH_SHIFT) & 0xFF;
                var y = top ? 17 : (k == 1 ? 144 : 169);
                var h = top ? 20 : 19;
                if (pc != c) { dc.setColor(pc, T); }
                if (w != 0) {
                    dc.fillRectangle(104 - w / 2, y, w, h);
                    pc = pc == PAL_DANGER || pc == PAL_ARC || pc == PAL_BG ? PAL_TEXT : PAL_BG;
                    dc.setColor(pc, T);
                }
                c = pc;
                // B1 은 FONT_TINY (짧은 상태 필 · 휴식 타이머). 경고 필(고심박 68 · 초과 72 · 절전 78px)과
                // TINY <= 1/프레임 규칙상 주인공이 TINY(미설정 등)일 때는 XTINY.
                dc.drawText(104, y + h / 2, top && numeric && (w == 0 || w > 80) ? Graphics.FONT_TINY : X, ps, CV);
            }
        }
        // B2 종목명 (y=41) → B5 직전 기록 (y=121) → 단위 → 주인공: 같은 색 연속이면 setColor 1회.
        if (s.length() != 0) {
            c = titleColor;
            dc.setColor(c, T);
            dc.drawText(104, 41, X, s, C);
        }
        s = line1;
        if (s.length() != 0) {
            if (line1Color != c) {
                c = line1Color;
                dc.setColor(c, T);
            }
            dc.drawText(104, 121, X, s, C);
        }
        // B4 주인공 (cy=92, 잉크 70..114) + 단위 (splitX + 3, y=95): splitX 분할로 숫자·단위 3px 간격 보장.
        var u = unit;
        var split = u.length() != 0;
        if (split) {
            var uc = bg == PAL_TEXT ? color : PAL_TEXT;   // WORK: 주인공과 같은 색, 다크: 흰색
            if (uc != c) {
                c = uc;
                dc.setColor(c, T);
            }
            dc.drawText(unitX + 3, 95, X, u, Graphics.TEXT_JUSTIFY_LEFT);
        }
        s = value;
        if (s.length() != 0) {
            if (color != c) { dc.setColor(color, T); }
            dc.drawText(split ? unitX : 104, 92, numeric ? Graphics.FONT_NUMBER_MEDIUM : Graphics.FONT_TINY, s,
                split ? Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER : CV);
        }
    }

    // 목록 전용 (운동 핫 프레임은 인라인). 빈 문자열이면 드로우 호출 자체를 건너뛴다.
    (:device)
    function _text(dc as Graphics.Dc, y as Number, font as Graphics.FontDefinition, s as String) as Void {
        if (s.length() != 0) {
            dc.drawText(104, y, font, s, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }
}
