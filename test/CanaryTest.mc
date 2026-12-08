import Toybox.Lang;
import Toybox.Test;

module CanaryTest {
    (:test, :canary)
    function intentionalCanaryFailure(logger as Test.Logger) as Boolean {
        return false;
    }
}
