import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class FitApp extends Application.AppBase {
    function initialize() { AppBase.initialize(); }
    function onStart(state as Dictionary?) as Void {}
    (:device)
    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        FitSink.loadSetting();
        return [new MainView(), new InputAdapter()];
    }
    // The unit runner drives the same controllers with fake clocks and storage.
    (:testSupport)
    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        return [new WatchUi.View()];
    }
    (:device)
    function onStop(state as Dictionary?) as Void { Dispatcher.stop(); }
}
