// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;

/** The ledger in the app's own storage. */
final class SqliteLedger extends SQLiteOpenHelper implements Ledger {
    SqliteLedger(Context context) {
        super(context, "reviews.db", null, 1);
    }

    @Override
    public void onCreate(SQLiteDatabase db) {
        db.execSQL("create table reviews (uid text primary key, card integer, device text, base integer, "
                + "result text, reps integer, at integer)");
        db.execSQL("create index by_card on reviews (card)");
    }

    @Override
    public void onUpgrade(SQLiteDatabase db, int from, int to) {
        // Only one version so far.
    }

    @Override
    public Entry get(String uid) {
        try (Cursor row = getReadableDatabase().rawQuery(
                "select result, reps from reviews where uid = ?", new String[]{uid})) {
            return row.moveToFirst() ? new Entry(row.getString(0), row.getInt(1)) : null;
        }
    }

    @Override
    public int lastReps(long card, String device, long base) {
        try (Cursor row = getReadableDatabase().rawQuery(
                "select reps from reviews where card = ? and device = ? and base = ? and result = 'applied' "
                        + "order by rowid desc limit 1",
                new String[]{Long.toString(card), device, Long.toString(base)})) {
            return row.moveToFirst() ? row.getInt(0) : -1;
        }
    }

    @Override
    public void put(String uid, long card, String device, long base, String result, int reps) {
        ContentValues values = new ContentValues();
        values.put("uid", uid);
        values.put("card", card);
        values.put("device", device);
        values.put("base", base);
        values.put("result", result);
        values.put("reps", reps);
        values.put("at", System.currentTimeMillis() / 1000);
        getWritableDatabase().insertWithOnConflict("reviews", null, values, SQLiteDatabase.CONFLICT_REPLACE);
    }

    @Override
    public void remove(String uid) {
        getWritableDatabase().delete("reviews", "uid = ?", new String[]{uid});
    }
}
