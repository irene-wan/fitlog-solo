import Toybox.Lang;
import Toybox.Test;

module BytesTest {
    (:test, :suiteA)
    function crcVector(logger as Test.Logger) as Boolean {
        var b = [0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39]b;
        var a = [0, 0, 0]b;
        var swapped = [255, 0, 0]b;
        return Bytes.crcRange(b, 0, 9) == 0x29B1
            && Bytes.crcRange(a, 0, 3) != Bytes.crcRange(swapped, 0, 3)
            && Bytes.crc16(a, 0, 3, 0, 1) == Bytes.crc16(swapped, 0, 3, 0, 1);
    }

    (:test, :suiteA)
    function integerPatterns(logger as Test.Logger) as Boolean {
        var b = [0, 0x7F, 0x80, 0xFF]b;
        if (Bytes.u32(b, 0) != 0xFF807F00 || Bytes.u16(b, 2) != 0xFF80) { return false; }
        var signed = [-32768, -25, 32767];
        for (var i = 0; i < signed.size(); i++) {
            Bytes.put16(b, 0, signed[i]);
            if (Bytes.s16(b, 0) != signed[i]) { return false; }
        }
        var patterns = [0x7FFFFFFF, 0x80000000, 0xFFFFFFFF];
        for (var j = 0; j < patterns.size(); j++) {
            Bytes.put32(b, 0, patterns[j]);
            if (Bytes.u32(b, 0) != patterns[j]) { return false; }
        }
        return Bytes.genNewer(0, 0xFFFFFFFF) && Bytes.genNewer(0x80000000, 0x7FFFFFFF)
            && !Bytes.genNewer(0xFFFFFFFF, 0);
    }
}
