// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Seconds until a card returns, for Again, Hard, Good and Easy. AnkiDroid only
 * gives the text on the buttons, in the phone's language, so the learning
 * steps are read from the deck's options. A card that comes back tomorrow or
 * later counts as one day: the device only needs to know whether the card
 * returns in the same session.
 */
final class Buttons {
    static final int DAY = 86400;

    private Buttons() {
    }

    static int[] seconds(Anki.Card card, JSONObject options) {
        int[] result = {DAY, DAY, DAY, DAY};
        boolean lapsed = card.type == Anki.TYPE_REVIEW || card.type == Anki.TYPE_RELEARNING;
        JSONObject section = options.optJSONObject(lapsed ? "lapse" : "new");
        JSONArray steps = section == null ? null : section.optJSONArray("delays");
        int count = steps == null ? 0 : steps.length();
        if (count == 0) {
            return result;
        }
        result[0] = step(steps, 0);
        if (card.type == Anki.TYPE_REVIEW) {
            return result;
        }
        int left = card.type == Anki.QUEUE_NEW ? count : Math.max(1, card.left % 1000);
        int index = Math.max(0, Math.min(count - 1, count - left));
        int current = step(steps, index);
        if (index > 0) {
            result[1] = current;
        } else if (count > 1) {
            result[1] = (current + step(steps, 1)) / 2;
        } else {
            result[1] = (int) Math.min(current * 3L / 2, (long) current + DAY);
        }
        if (index + 1 < count) {
            result[2] = step(steps, index + 1);
        }
        return result;
    }

    private static int step(JSONArray steps, int index) {
        double minutes = steps.optDouble(index, 0);
        return (int) Math.max(1, Math.min(Integer.MAX_VALUE, Math.round(minutes * 60)));
    }
}
