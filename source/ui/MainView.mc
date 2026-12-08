import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

(:device)
class MainView extends WatchUi.View {
    function initialize() { View.initialize(); }
    function onShow() as Void { Dispatcher.show(); }
    function onHide() as Void { Dispatcher.hide(); }

    // 연타가 몇 번 쌓였든 화면 모델 갱신은 여기서 1회 (Dispatcher.prepareFrame).
    // Perf: frameBegin→frameMid = t_vm (ViewModel), frameMid→frameEnd = t_dc (clear + Wireframe.render).
    function onUpdate(dc as Graphics.Dc) as Void {
        Perf.frameBegin();
        Dispatcher.prepareFrame();
        Perf.frameMid();
        dc.setColor(ViewModel.bg, ViewModel.bg);   // WORK = 화이트 반전, 그 외 검정 (전경색은 렌더러가 매번 지정)
        dc.clear();
        ViewModel.render(dc);
        Perf.frameEnd();
        Dispatcher.frameDrawn();
    }
}
