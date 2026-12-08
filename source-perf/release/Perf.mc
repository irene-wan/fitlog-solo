// source-perf/release/Perf.mc — 출시 빌드: 빈 스텁 (호출부는 동일, 계측 비용 0에 가깝게).
import Toybox.Lang;

module Perf {
    const ENABLED = false;
    const BUILD = "release";

    function boot() as Void {}

    function event(code as Number, detail as Number) as Void {}

    function inputBegin(early as Boolean) as Void {
    }

    function inputEnd() as Void {
    }

    function inputCancel() as Void {
    }

    function inputAction(code as Number) as Void {
    }

    function frameBegin() as Void {
    }

    function frameMid() as Void {
    }

    function frameEnd() as Void {
    }

    function ioBegin() as Void {
    }

    function ioEnd(write as Boolean, key as Number, bytes as Number, checksum as Number) as Void {
    }

    function mem(tag as Number) as Void {
    }

    function wake() as Void {
    }

    function invariant(ok as Boolean, code as Number) as Void {
    }

    function drain() as Void {
    }
}
