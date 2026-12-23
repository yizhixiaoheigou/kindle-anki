package io.github.yizhixiaoheigou.kindleanki;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class LanTest {
    @Test
    public void prefersWifiAndIgnoresMobileDataAndVpn() {
        assertTrue(Lan.rank("wlan0") < Lan.rank("eth0"));
        assertTrue(Lan.rank("eth0") < Lan.rank("ap0"));
        assertEquals(Integer.MAX_VALUE, Lan.rank("rmnet_data0"));
        assertEquals(Integer.MAX_VALUE, Lan.rank("tun0"));
    }
}
