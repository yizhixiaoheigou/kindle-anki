// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.SocketException;
import java.util.Collections;

/** The address a Kindle on the same Wi-Fi, or on this phone's hotspot, can use. */
final class Lan {
    private Lan() {
    }

    static String address() {
        String best = null;
        int bestRank = Integer.MAX_VALUE;
        try {
            for (NetworkInterface network : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                int rank = rank(network.getName());
                if (rank >= bestRank || !network.isUp() || network.isLoopback()) {
                    continue;
                }
                for (InetAddress address : Collections.list(network.getInetAddresses())) {
                    if (address instanceof Inet4Address && address.isSiteLocalAddress()) {
                        best = address.getHostAddress();
                        bestRank = rank;
                    }
                }
            }
        } catch (SocketException | NullPointerException none) {
            return null;
        }
        return best;
    }

    /** Wi-Fi, then cable, then a hotspot. Mobile data and VPNs do not count. */
    static int rank(String name) {
        if (name.startsWith("wlan")) {
            return 0;
        }
        if (name.startsWith("eth")) {
            return 1;
        }
        if (name.startsWith("ap") || name.startsWith("swlan") || name.startsWith("softap")) {
            return 2;
        }
        return Integer.MAX_VALUE;
    }
}
