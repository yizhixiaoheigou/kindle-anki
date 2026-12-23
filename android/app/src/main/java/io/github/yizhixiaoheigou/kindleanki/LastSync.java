// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.Iterator;

/** What the last sync did, for the screen. */
final class LastSync {
    long at;
    int entered;
    int cards;
    int skipped;
    int pictures;

    static LastSync of(JSONObject reply) {
        LastSync last = new LastSync();
        last.at = System.currentTimeMillis();
        JSONArray results = reply.optJSONArray("results");
        for (int index = 0; results != null && index < results.length(); index++) {
            if ("applied".equals(results.optJSONObject(index).optString("result"))) {
                last.entered += 1;
            }
        }
        JSONArray decks = reply.optJSONArray("decks");
        for (int index = 0; decks != null && index < decks.length(); index++) {
            JSONObject deck = decks.optJSONObject(index);
            last.cards += deck.optJSONArray("cards").length();
            JSONObject skipped = deck.optJSONObject("skipped");
            for (Iterator<String> reasons = skipped.keys(); reasons.hasNext(); ) {
                String reason = reasons.next();
                if (reason.equals("images_not_readable")) {
                    last.pictures += skipped.optInt(reason);
                } else {
                    last.skipped += skipped.optInt(reason);
                }
            }
        }
        return last;
    }

    void save(Context context) {
        App.settings(context).edit()
                .putLong("last_at", at).putInt("last_entered", entered).putInt("last_cards", cards)
                .putInt("last_skipped", skipped).putInt("last_pictures", pictures).apply();
    }

    static LastSync load(Context context) {
        SharedPreferences settings = App.settings(context);
        LastSync last = new LastSync();
        last.at = settings.getLong("last_at", 0);
        last.entered = settings.getInt("last_entered", 0);
        last.cards = settings.getInt("last_cards", 0);
        last.skipped = settings.getInt("last_skipped", 0);
        last.pictures = settings.getInt("last_pictures", 0);
        return last;
    }
}
