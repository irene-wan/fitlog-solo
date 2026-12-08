import Toybox.Lang;
import Toybox.Test;

module CardioTest {
    (:test, :suiteD)
    function cardioIntervals(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var c = CardioEngine;
        c.open(0);
        c.key(Keymap.DOWN);
        if (c.run != 30 || c.rest != 90 || c.rounds != 10) { return false; }
        c.key(Keymap.DOWN);
        c.key(Keymap.DOWN);
        c.key(Keymap.START);
        c.key(Keymap.UP);
        c.key(Keymap.START);
        c.key(Keymap.DOWN);
        c.key(Keymap.START);
        c.key(Keymap.UP);
        c.key(Keymap.START);
        if (c.run != 65 || c.rest != 55 || c.rounds != 9 || c.seconds() != 65
            || Feedback.onMs() != 120) { return false; }
        Fixture.at(62000);
        c.tick();
        if (Feedback.onMs() != 80 || c.warning != 3) { return false; }
        Fixture.at(65000);
        c.tick();
        if (!c.recovery || c.round != 1 || c.seconds() != 55 || Feedback.periodMs() != 430) { return false; }
        Fixture.at(120000);
        c.tick();
        return c.round == 2 && !c.recovery && c.elapsedSec() == 120 && c.seconds() == 65;
    }

    (:test, :suiteD)
    function cardioWalking(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var c = CardioEngine;
        c.open(1);
        c.key(Keymap.DOWN);
        c.key(Keymap.START);
        Fixture.at(10000);
        c.key(Keymap.UP);
        if (!c.visibleHr() || c.seconds() != 1490 || c.elapsedSec() != 10) { return false; }
        c.key(Keymap.START);
        Fixture.at(60000);
        if (c.state != CardioEngine.PAUSED || c.seconds() != 1490 || c.elapsedSec() != 10) { return false; }
        c.key(Keymap.START);
        Fixture.at(65000);
        c.key(Keymap.START);
        c.key(Keymap.BACK);
        if (c.state != CardioEngine.SUMMARY || c.elapsedSec() != 15) { return false; }
        c.key(Keymap.START);
        return c.state == 0;
    }
}
