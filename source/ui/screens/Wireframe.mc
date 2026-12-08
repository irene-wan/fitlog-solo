// ui/screens/Wireframe.mc — ViewModel 필드를 그리기만 한다 (할당·포맷·측정 0, dc.clear 는 MainView 1회).
// 운동 3세션(work) 레이아웃은 docs/07 §4-1 좌표의 와이어프레임 (Phase 3 폴리싱 전).
// FR55 64MHz 소프트웨어 래스터: 빈 문자열 drawText 0회, 둥근 사각형·작은 원 대신 사각형 (docs/12 §1).
// W2D: FR55 VM 함수 호출 1회 ≈ 0.25ms → 운동 화면은 보조 함수(_text/_pill/_dot) 없이 dc 네이티브 호출만 인라인.
import Toybox.Graphics;
import Toybox.Lang;

module Wireframe {
    function render(dc as Graphics.Dc) as Void {
        if (ViewModel.work) {
            _work(dc);
        } else {
            _classic(dc);
        }
        var st = ViewModel.status;
        if (st.length() != 0) {
            dc.setColor(Pal.DANGER, Graphics.COLOR_TRANSPARENT);
            dc.drawText(104, 2, Graphics.FONT_XTINY, st, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    // 목록·오버레이 화면 전용 (운동 핫 프레임은 인라인). 빈 문자열이면 드로우 호출 자체를 건너뛴다.
    function _text(dc as Graphics.Dc, y as Number, font as Graphics.FontDefinition, s as String) as Void {
        if (s.length() != 0) {
            dc.drawText(104, y, font, s, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    function _work(dc as Graphics.Dc) as Void {
        var fg = ViewModel.fg;
        var C = Graphics.TEXT_JUSTIFY_CENTER;
        var T = Graphics.COLOR_TRANSPARENT;
        var arc = ViewModel.arc;
        if (arc > 0) {
            dc.setColor(ViewModel.arcColor, T);
            dc.setPenWidth(3);
            if (arc >= 360) {
                dc.drawCircle(104, 104, 101);
            } else {
                dc.drawArc(104, 104, 101, Graphics.ARC_CLOCKWISE, 90, 90 - arc);
            }
        }
        // 상단 헤더 (y=10~30, 현 폭 ~89px): 필 = 반전 사각형 + XTINY 한글 라벨, 아니면 글자색만 + TINY (기록·진행·타이머).
        // FR55 kor 실측: FONT_SMALL 한글은 원형 베젤과 겹친다. 필 글자는 bg 색 (다크 화면 전용).
        var s = ViewModel.header;
        if (s.length() != 0) {
            dc.setColor(ViewModel.headerColor, T);
            if (ViewModel.headerPill) {
                dc.fillRectangle(56, 10, 96, 20);
                dc.setColor(ViewModel.bg, T);
                dc.drawText(104, 10, Graphics.FONT_XTINY, s, C);
            } else {
                dc.drawText(104, 10, Graphics.FONT_TINY, s, C);
            }
        }
        // 종목명 + 세트 도트 (5×5 사각형: 채움 = 완료·현재). 도트 중심 y=56: 큰 숫자를 4px 올린 만큼 2px 따라 올려
        // 제목(XTINY y=34, 잉크 ≤ ~51)과 숫자 잉크 사이 간격을 양쪽으로 나눈다.
        dc.setColor(fg, T);
        s = ViewModel.title;
        if (s.length() != 0) {
            dc.drawText(104, 34, Graphics.FONT_XTINY, s, C);
        }
        var n = ViewModel.dotsN;
        if (n > 0) {
            var sp = n > 12 ? 8 : 11;
            var x = 102 - (n - 1) * sp / 2;
            var cur = ViewModel.dotsCur;
            var done = ViewModel.dotsDone;
            for (var k = 0; k < n; k++) {
                if (k == cur) {
                    dc.setColor(Pal.GO, T);
                    dc.fillRectangle(x, 54, 5, 5);
                    dc.setColor(fg, T);
                } else if ((done & (1 << k)) != 0) {
                    dc.fillRectangle(x, 54, 5, 5);
                } else {
                    dc.drawRectangle(x, 54, 5, 5);
                }
                x += sp;
            }
        }
        // 중앙 주인공 + 단위: FONT_NUMBER_MEDIUM 잉크는 그리기 y + ~54 까지 내려온다 (시뮬레이터 실측: y=62 → ~116).
        // y=58 → 하단 ~112. 단위(FONT_SMALL)는 같은 4px 를 따라 y=82.
        dc.setColor(ViewModel.color, T);
        s = ViewModel.value;
        if (ViewModel.numeric) {
            var unit = ViewModel.unit;
            if (unit.length() == 0) {
                dc.drawText(104, 58, Graphics.FONT_NUMBER_MEDIUM, s, C);
            } else {
                dc.drawText(96, 58, Graphics.FONT_NUMBER_MEDIUM, s, C);
                dc.drawText(ViewModel.unitX, 82, Graphics.FONT_SMALL, unit, Graphics.TEXT_JUSTIFY_LEFT);
            }
        } else if (s.length() != 0) {
            dc.drawText(104, 74, Graphics.FONT_MEDIUM, s, C);
        }
        // 보조 필드 (기록 화면 전용): 숫자 잉크 하단(~112) 아래 y=114. 있을 때만 하단 2줄을 132/150 으로 내린다
        // (준비·휴식은 aux 가 없어 128/147 유지 → 4시 배지·3점과의 간격 불변).
        var y1 = 128;
        var y2 = 147;
        var ph = 18;
        s = ViewModel.aux;
        if (s.length() != 0) {
            dc.setColor(Pal.ARC, T);
            dc.drawText(104, 114, Graphics.FONT_XTINY, s, C);
            y1 = 132;
            y2 = 150;
            ph = 17;   // 필 150~166: 4시 배지 필(167~)과 1px 도 겹치지 않게
        }
        // 하단 2줄
        dc.setColor(fg, T);
        s = ViewModel.line1;
        if (s.length() != 0) {
            dc.drawText(104, y1, Graphics.FONT_XTINY, s, C);
        }
        s = ViewModel.line2;
        if (s.length() != 0) {
            dc.setColor(ViewModel.line2Color, T);
            if (ViewModel.line2Pill) {
                dc.fillRectangle(44, y2, 120, ph);
                dc.setColor(Pal.BG, T);
            }
            dc.drawText(104, y2, Graphics.FONT_XTINY, s, C);
        }
        // 4시 BACK 어포던스: 단위 + 3점 ■□□ / 무게 · ↕회
        s = ViewModel.badge;
        if (s.length() != 0) {
            dc.setColor(ViewModel.badgeColor, T);
            if (ViewModel.badgePill) {
                dc.fillRectangle(136, 167, 40, 18);
                dc.setColor(Pal.BG, T);
            }
            dc.drawText(156, 167, Graphics.FONT_XTINY, s, C);
        }
        // 3점: 원형 베젤(r=104)에 3번째 점이 잘리지 않게 안쪽으로 (중심 x=136+9j, y=186 → 3번째 점 바깥 모서리 (156,188) 반경 ≈ 99 < 104).
        var step = ViewModel.stepDot;
        if (step >= 0) {
            dc.setColor(fg, T);
            for (var j = 0; j < 3; j++) {
                if (j == step) {
                    dc.fillRectangle(134 + j * 9, 184, 5, 5);
                } else {
                    dc.drawRectangle(134 + j * 9, 184, 5, 5);
                }
            }
        }
    }

    function _classic(dc as Graphics.Dc) as Void {
        dc.setColor(Pal.TEXT, Graphics.COLOR_TRANSPARENT);
        // 폰트·y 는 ViewModel 의 TextCache.fit 과 일치 (FR55 kor: FONT_SMALL 한글 11자 = 210px).
        _text(dc, 34, Graphics.FONT_XTINY, ViewModel.title);
        if (ViewModel.list) {
            _text(dc, 61, Graphics.FONT_XTINY, ViewModel.rowUp);
            _text(dc, 128, Graphics.FONT_XTINY, ViewModel.rowDown);
            dc.setColor(Pal.FOCUS, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(13, 93, 3, 21);
            _text(dc, 91, Graphics.FONT_TINY, ViewModel.rowMid);
        } else {
            _text(dc, 58, Graphics.FONT_XTINY, ViewModel.subtitle);
            dc.setColor(ViewModel.color, Graphics.COLOR_TRANSPARENT);
            _text(dc, ViewModel.numeric ? 76 : 82, ViewModel.numeric ? Graphics.FONT_NUMBER_MEDIUM : Graphics.FONT_MEDIUM,
                ViewModel.value);
            _text(dc, 121, Graphics.FONT_XTINY, ViewModel.hint);
        }
        dc.setColor(Pal.TEXT, Graphics.COLOR_TRANSPARENT);
        _text(dc, 149, Graphics.FONT_XTINY, ViewModel.detail);
        dc.setColor(Pal.GO, Graphics.COLOR_TRANSPARENT);
        _text(dc, 170, Graphics.FONT_XTINY, ViewModel.footer);
    }
}
