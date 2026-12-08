import Toybox.Lang;
import Toybox.Test;

module CardioTest {
    (:test, :suiteC)
    function cardioDeadlineKeyKeepsSummary(logger as Test.Logger) as Boolean {
        for (var mode = 0; mode < 2; mode++) {
            Fixture.reset();
            Persistence.loaded = true;
            CardioEngine.open(mode);
            CardioEngine.key(ViewModel.START);
            CardioEngine.recovery = mode == 0;
            CardioEngine.round = CardioEngine.rounds;
            Fixture.at(CardioEngine.due + mode);
            var key = mode == 0 ? ViewModel.BACK : ViewModel.START;
            Dispatcher.key(key);
            if (CardioEngine.state != CardioEngine.SUMMARY) { return false; }
            Dispatcher.key(key);
            if (CardioEngine.state != 0) { return false; }
        }
        return true;
    }

    (:test, :suiteD)
    function cardioIntervals(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var c = CardioEngine;
        c.open(0);
        c.key(ViewModel.DOWN);
        if (c.run != 30 || c.rest != 90 || c.rounds != 10) { return false; }
        c.key(ViewModel.DOWN);
        c.key(ViewModel.DOWN);
        c.key(ViewModel.START);
        c.key(ViewModel.UP);
        c.key(ViewModel.START);
        c.key(ViewModel.DOWN);
        c.key(ViewModel.START);
        c.key(ViewModel.UP);
        c.key(ViewModel.START);
        if (c.run != 65 || c.rest != 55 || c.rounds != 9 || c.seconds() != 65
            || Feedback.remaining() != 1 || Feedback.onMs() != 80) { return false; }
        Fixture.at(62000);
        c.tick();
        if (Feedback.remaining() != 1 || Feedback.onMs() != 60 || c.warning != 3) { return false; }
        Fixture.at(65000);
        c.tick();
        if (!c.recovery || c.round != 1 || c.seconds() != 55 || Feedback.remaining() != 2
            || Feedback.onMs() != 140 || Feedback.periodMs() != 360) { return false; }
        Fixture.at(120000);
        c.tick();
        return c.round == 2 && !c.recovery && c.elapsedSec() == 120 && c.seconds() == 65;
    }

    (:test, :suiteD)
    function cardioWalking(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var c = CardioEngine;
        c.open(1);
        c.key(ViewModel.DOWN);
        c.key(ViewModel.START);
        Fixture.at(10000);
        c.key(ViewModel.UP);
        if (!c.visibleHr() || c.seconds() != 1490 || c.elapsedSec() != 10) { return false; }
        c.key(ViewModel.START);
        Fixture.at(60000);
        if (c.state != CardioEngine.PAUSED || c.seconds() != 1490 || c.elapsedSec() != 10) { return false; }
        c.key(ViewModel.START);
        Fixture.at(65000);
        c.key(ViewModel.START);
        c.key(ViewModel.BACK);
        if (c.state != CardioEngine.SUMMARY || c.elapsedSec() != 15) { return false; }
        c.key(ViewModel.START);
        return c.state == 0;
    }
}
