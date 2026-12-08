import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class FitApp extends Application.AppBase {
    function initialize() { AppBase.initialize(); }
    function onStart(state as Dictionary?) as Void {}
    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        return [new MainView(), new InputAdapter()];
    }
    function onStop(state as Dictionary?) as Void { Dispatcher.stop(); }
}
