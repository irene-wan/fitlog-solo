import Toybox.Lang;
import Toybox.Sensor;

module HrSource {
    var hrAlert = false;
    var hrBpm = 0;
    var wanted = false;
    var enabled = false;

    function request(active as Boolean) as Void {
        if (wanted != active) {
            wanted = active;
            if (!active) { hrAlert = false; hrBpm = 0; }
            FitSink.wake(0);
        }
    }

    function sync() as Void {
        if (enabled != wanted) {
            enabled = wanted;
            sensors(enabled);

        }
    }

    function poll() as Number {
        return enabled && wanted ? sample(readBpm(), CardioEngine.visibleHr()) : 0;
    }

    function sample(bpm as Number, cardio as Boolean) as Number {
        if (bpm <= 0 || bpm == hrBpm) { return 0; }
        var prior = hrAlert;
        hrBpm = bpm;
        hrAlert = bpm >= (prior ? 161 : 165);
        return prior != hrAlert || hrAlert || cardio ? CM_HR : 0;
    }

    (:device)
    function sensors(on as Boolean) as Void {
        Sensor.setEnabledSensors(on ? [Sensor.SENSOR_HEARTRATE] : []);
    }

    (:device)
    function readBpm() as Number {
        var bpm = Sensor.getInfo().heartRate;
        return bpm == null ? 0 : bpm;
    }

    (:testSupport)
    function sensors(on as Boolean) as Void {}

    (:testSupport)
    var fakeBpm as Method? = null;

    (:testSupport)
    function readBpm() as Number {
        var read = fakeBpm;
        return read == null ? 0 : read.invoke() as Number;
    }
}
