// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

/**
 * What each device review turned into, so a resend is never entered twice and
 * our own entries are told apart from reviews done on other devices.
 */
interface Ledger {
    /** A review that is about to be entered. */
    String PENDING = "pending";

    final class Entry {
        final String result;
        final int reps;

        Entry(String result, int reps) {
            this.result = result;
            this.reps = reps;
        }
    }

    Entry get(String uid);

    /**
     * The card's answer count after the last review entered for this device
     * since the sync that gave it {@code base}, or -1.
     */
    int lastReps(long card, String device, long base);

    void put(String uid, long card, String device, long base, String result, int reps);

    void remove(String uid);
}
