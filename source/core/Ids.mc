// core/Ids.mc — 전역 상수 (컴파일 타임 치환, 런타임 비용 0).
// 액션 코드·Phase·ChangeMask·센티널·한도는 docs/10 v2.4 계약을 그대로 옮긴다.
import Toybox.Lang;

// ---- 센티널 · 한도 ------------------------------------------------------------------
const KG_UNSET = 0xFFFF;          // 명시적 미설정 중량 (실제 맨몸 0과 엄격 분리)
const PREV_NONE = 0xFFFF;         // SetPrevReps: 직전 동일 세트 기록 없음
const NO_IDX = 0xFF;              // 없음(슬롯/세트/핀)
const MAX_SLOTS = 16;
const MAX_SETS = 60;
const MAX_MAIN_PER_SLOT = 20;
const REPS_MAX = 99;              // 횟수 0..99
const SEC_MIN = 5;                // 시간 목표 5..3600초
const SEC_MAX = 3600;             // 시간 기록 0..3600초
const PIN_MIN_SEC = 15;
const PIN_MAX_SEC = 300;
const PIN_STEP_SEC = 15;
const W1_REST_SEC = 60;           // 웜업 휴식 60초 고정
const OVERTIME_SLEEP_MS = 900000; // +15분 미조작 → REST_OVERTIME_SLEEP (0Hz)
const TIMED_FIX_SEC = 5;          // 시간 일시정지·완료 보정 단위 (±5초 고정)
const EPLEY_MIN = 1;              // Epley 추천 횟수 하한
const EPLEY_MAX = 18;             // Epley 추천 횟수 상한
const RESUME_GATE_SEC = 1800;     // 30분 이어하기 게이트
const UNDO_BOOST_MS = 10000;      // 설정 #1 Undo 부스팅 기준(잠금 조건 아님)
const RTC_MIN_EPOCH = 1704067200; // 2024-01-01T00:00:00Z — 이보다 작으면 RTC 무효
const DAY0_EPOCH = 1704067200;

// ---- 기구 (카탈로그 equip 3비트) ------------------------------------------------------
const EQ_BARBELL = 0;
const EQ_PIN = 1;
const EQ_DUMBBELL = 2;
const EQ_ASSISTED = 3;
const EQ_BODYWEIGHT = 4;
const EQ_TIMED = 5;
const EQ_PLATE_HEAVY = 6;

// ---- 세트 레코드 flags ----------------------------------------------------------------
const SET_ST_MASK = 0x03;
const ST_PENDING = 0;
const ST_DONE = 1;
const ST_SKIPPED = 2;
const SET_KIND_SHIFT = 2;
const SET_KIND_MASK = 0x0C;
const KIND_MAIN = 0;
const KIND_WARMUP = 1;
const KIND_DROP = 2;
const SF_MANUAL_KG = 0x10;
const SF_MANUAL_REPS = 0x20;

// ---- Slot flags (bit0-1 배지 종류) -----------------------------------------------------
const BADGE_NEW = 0;
const BADGE_KG = 1;
const BADGE_REPS = 2;
const BADGE_HOLD = 3;
const SLF_FROM_HIST = 0x04;
const SLF_EXCLUDED = 0x08;

// ---- 세션 kind / 헤더 플래그 --------------------------------------------------------------
const SK_EMPTY = 0;
const SK_STRENGTH = 1;
const SFL_UNDO = 0x01;            // 직전 완료 세트 Undo 가능
const SFL_MODIFIED = 0x02;        // 오늘 구성 변경(순서/W1/건너뛰기)
const SFL_FINISHING = 0x04;
const SFL_ROUTINE_EDIT = 0x08;
const SFL_PIN_BY_EX = 0x10;       // Active image stores an exercise ID in H_PIN_OWNER.
const UIF_WEIGHT = 0x01;          // uiInputFlags bit0: SCR_WORK 무게 수정 포커스
const UIF_STEP_SHIFT = 1;         // uiInputFlags bit1-2: 3단 단위 순환 stepIdx (0..2)
const UIF_STEP_MASK = 0x06;

// ---- 도메인 Phase (v2.4 3세션 상태 머신) -----------------------------------------------
const PH_IDLE = 0;
const PH_PREPARING = 1;
const PH_PREP = 2;                // ① 운동 전 무게 준비 (다크, 0Hz)
const PH_IN_SET = 3;              // ② 세트 기록 (화이트 반전, 0Hz)
const PH_TIMED_PREP = 4;
const PH_TIMED_RUNNING = 5;
const PH_TIMED_PAUSED = 6;
const PH_TIMED_DONE = 7;
const PH_REST_RUNNING = 8;        // ③ 휴식 카운트다운 (1Hz)
const PH_REST_OVERTIME = 9;       // ③ 0초 이후 +초과 카운트업 (1Hz)
const PH_REST_OVERTIME_SLEEP = 10;// ③ +15분 이후 정지 (0Hz)
const PH_ALL_DONE = 11;
const PH_FINISHING = 12;
const PH_FINISHED = 13;

// ---- 도메인 Action (dispatch(code, arg)) ---------------------------------------------
const A_NONE = 0x00;
const A_ADJ_REPS = 0x01;          // ±n (시간 종목은 초)
const A_ADJ_WEIGHT = 0x02;        // ±(1 | stepIdx << ARG_STEP_SHIFT | ARG_MIN_STEP): 부호 = 방향
const A_ENTER_SET = 0x05;
const A_COMPLETE_SET = 0x06;
const A_UNDO_LAST = 0x07;
const A_TIMED_START = 0x0A;
const A_TIMED_PAUSE = 0x0B;       // RUNNING ↔ PAUSED 토글
const A_TIMED_FINISH = 0x0C;      // PAUSED 조기 확정
const A_MOVE_NEXT = 0x20;         // arg = slot
const A_INSERT_SET = 0x24;        // arg = kind (Phase 1: KIND_WARMUP)
const A_REST_PIN = 0x27;          // arg = (slot << 16) | sec
const A_END_EXERCISE = 0x28;      // 이 종목 건너뛰기
const A_PIN_WARMUP = 0x29;        // 현재 W1 → 프로필 warmupPins
const A_CANCEL_WARMUP = 0x2A;     // 현재 미완료 W1 제거
const A_START_SESSION = 0x40;     // arg = 루틴 인덱스
const A_RESUME_SESSION = 0x41;    // arg = RESUME_*
const A_FINISH_SESSION = 0x42;
const A_DISCARD_SESSION = 0x43;
const A_SET_SETTING = 0x45;       // arg = (key << 16) | value
const A_GO_HOME = 0x46;           // 요약(FINISHED) → 홈
const A_UI_BASE = 0x80;           // 0x80 이상 = UiState 전용

const ARG_STEP_SHIFT = 4;
const ARG_MIN_STEP = 0x100;       // SCR_WORK 무게 수정: 기구 최소 단위 강제

const RESUME_CONTINUE = 0;
const RESUME_SAVE_END = 1;
const RESUME_DISCARD = 2;
const SETTING_ANCHOR = 1;

// ---- ChangeMask ----------------------------------------------------------------------
const CM_DRAFT = 0x0001;
const CM_PHASE = 0x0002;
const CM_CURSOR = 0x0004;
const CM_TIMER = 0x0008;
const CM_UI = 0x0010;
const CM_ORDER = 0x0020;
const CM_PERSIST = 0x0040;        // 세션 버퍼 dirty
const CM_PROFILE = 0x0080;        // 프로필 dirty
const CM_TIMERS = 0x0100;         // Scheduler 틱 재동기화
const CM_EVENTS = 0x0200;         // EventBus 소비 필요
const CM_USER = 0x0400;           // 수락된 사용자 조작 → lastMutEpoch 갱신
const CM_CONSUMED = 0x0800;       // 입력 소비(변화 없음)
const CM_UIF = 0x1000;            // 세션 버퍼의 순수 UI 플래그(H_UIF)만 변경 → 즉시 저장 없음, 다음 저장·숨김에 동반
const CM_HR = 0x2000;
const CM_VISIBLE = 0x203F;
const CM_ALL = 0x003F;

// ---- Dual-Anchor ---------------------------------------------------------------------
const HINT_NONE = 0;
const HINT_LESS_WEIGHT = 1;       // 직전 N회 · 감량 권장
const HINT_MORE_ASSIST = 2;       // 직전 N회 · 보조 증가 권장 (보조 중량)
const ANCHOR_DUAL = 0;
const ANCHOR_CONSERVATIVE = 1;
const ANCHOR_OFF = 2;

// ---- 이벤트 ---------------------------------------------------------------------------
const EV_REST_DUE = 1;            // 여유 진동 5회 (600ms / 1100ms)
const EV_TIMED_DONE = 3;          // 차분 진동 2회 (500ms / 900ms)
const EV_SET_DONE = 4;            // 진동 없음 (마지막 세트 수동 완료 포함)
const EV_SET_UNDONE = 5;
const EV_ENTER_SET = 6;           // 남은 진동 취소
const EV_LEAVE = 7;               // 화면 이탈 → 진동 취소
