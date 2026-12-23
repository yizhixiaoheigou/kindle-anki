// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;

/**
 * AnkiDroid through the interface it offers to other apps
 * (FlashCardsContract). Needs a version with the "cards" address.
 */
final class AnkiDroid implements Anki {
    static final String PACKAGE = "com.ichi2.anki";
    static final String PERMISSION = PACKAGE + ".permission.READ_WRITE_DATABASE";
    private static final String BIDI_MARKS = "[\u2066-\u2069\u200e\u200f]";
    private static final Uri ROOT = Uri.parse("content://" + PACKAGE + ".flashcards");
    private static final String[] CARD_COLUMNS = {
            "_id", "note_id", "ord", "deck_id", "original_deck_id", "type", "queue", "due", "left", "reps",
            "question", "answer",
    };

    private interface Reader<T> {
        T read(Cursor cursor) throws JSONException;
    }

    private final Context context;
    private final ContentResolver resolver;

    AnkiDroid(Context context) {
        this.context = context.getApplicationContext();
        resolver = context.getContentResolver();
    }

    static boolean installed(Context context) {
        try {
            context.getPackageManager().getPackageInfo(PACKAGE, 0);
            return true;
        } catch (PackageManager.NameNotFoundException missing) {
            return false;
        }
    }

    static boolean permitted(Context context) {
        return context.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED;
    }

    /** Opens AnkiDroid and has it sync, as its own sync button does. */
    static Intent syncIntent() {
        return new Intent(PACKAGE + ".DO_SYNC").setPackage(PACKAGE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    }

    /** Null when cards can be read, otherwise why not. */
    String problem() {
        try {
            find("cid:1");
            return null;
        } catch (Refusal refusal) {
            return refusal.getMessage();
        }
    }

    private <T> List<T> read(String path, String[] columns, String selection, String[] values, Reader<T> reader)
            throws Refusal {
        if (!installed(context) || !permitted(context)) {
            throw notReady("AnkiDroid is not installed or not allowed", null);
        }
        List<T> result = new ArrayList<>();
        try (Cursor cursor = resolver.query(Uri.withAppendedPath(ROOT, path), columns, selection, values, null)) {
            if (cursor == null) {
                // A search for notes that finds none answers with nothing too.
                if (path.equals("notes")) {
                    return result;
                }
                throw notReady("AnkiDroid did not answer", null);
            }
            while (cursor.moveToNext()) {
                result.add(reader.read(cursor));
            }
        } catch (RuntimeException | JSONException error) {
            throw notReady("AnkiDroid: " + error.getMessage(), error);
        }
        return result;
    }

    private static Refusal notReady(String message, Exception cause) {
        Refusal refusal = new Refusal(503, "phone_not_ready", message);
        if (cause != null) {
            refusal.initCause(cause);
        }
        return refusal;
    }

    @Override
    public List<Deck> decks() throws Refusal {
        String[] columns = {"deck_id", "deck_name", "deck_count", "deck_dyn", "options"};
        return read("decks", columns, null, null, cursor -> {
            Deck deck = new Deck();
            deck.id = cursor.getLong(0);
            deck.name = cursor.getString(1);
            JSONArray counts = new JSONArray(cursor.getString(2));
            deck.learnCount = counts.optInt(0);
            deck.reviewCount = counts.optInt(1);
            deck.newCount = counts.optInt(2);
            String dynamic = cursor.getString(3);
            deck.filtered = "1".equals(dynamic) || "true".equals(dynamic);
            String options = cursor.getString(4);
            if (!deck.filtered && options != null && options.startsWith("{")) {
                deck.options = new JSONObject(options);
            }
            return deck;
        });
    }

    @Override
    public List<Queued> queue(long deck, int limit) throws Refusal {
        String[] columns = {"note_id", "ord", "next_review_times"};
        String[] values = {Integer.toString(limit), Long.toString(deck)};
        return read("schedule", columns, "limit=?,deckID=?", values, cursor -> {
            Queued item = new Queued();
            item.note = cursor.getLong(0);
            item.ord = cursor.getInt(1);
            JSONArray labels = new JSONArray(cursor.getString(2));
            for (int index = 0; index < 4; index++) {
                item.labels[index] = labels.optString(index).replaceAll(BIDI_MARKS, "");
            }
            return item;
        });
    }

    @Override
    public void dropQueue() throws Refusal {
        // Looking into another deck than the selected one does it: AnkiDroid
        // selects that deck and then the old one again.
        String[] columns = {"deck_id"};
        List<Long> selected = read("selected_deck", columns, null, null, cursor -> cursor.getLong(0));
        for (Long deck : read("decks", columns, null, null, cursor -> cursor.getLong(0))) {
            if (!selected.contains(deck)) {
                queue(deck, 1);
                return;
            }
        }
    }

    @Override
    public long[] find(String search) throws Refusal {
        List<Long> ids = read("cards", new String[]{"_id"}, search, null, cursor -> cursor.getLong(0));
        long[] result = new long[ids.size()];
        for (int index = 0; index < result.length; index++) {
            result[index] = ids.get(index);
        }
        return result;
    }

    @Override
    public List<Card> cards(String search) throws Refusal {
        return read("cards", CARD_COLUMNS, search, null, cursor -> {
            Card card = new Card();
            card.id = cursor.getLong(0);
            card.note = cursor.getLong(1);
            card.ord = cursor.getInt(2);
            card.deck = cursor.getLong(3);
            card.homeDeck = cursor.getLong(4);
            card.type = cursor.getInt(5);
            card.queue = cursor.getInt(6);
            card.due = cursor.getLong(7);
            card.left = cursor.getInt(8);
            card.reps = cursor.getInt(9);
            card.question = text(cursor, 10);
            card.answer = text(cursor, 11);
            return card;
        });
    }

    @Override
    public List<Note> notes(Collection<Long> ids) throws Refusal {
        if (ids.isEmpty()) {
            return new ArrayList<>();
        }
        return read("notes", new String[]{"_id", "mid", "flds"}, "nid:" + Sync.joined(ids), null, cursor -> {
            Note note = new Note();
            note.id = cursor.getLong(0);
            note.model = cursor.getLong(1);
            note.fields = text(cursor, 2);
            return note;
        });
    }

    @Override
    public JSONObject models(Collection<Long> ids) throws Refusal {
        JSONObject result = new JSONObject();
        read("models", new String[]{"_id", "name", "field_names", "type"}, null, null, cursor -> {
            long id = cursor.getLong(0);
            if (!ids.contains(id)) {
                return null;
            }
            JSONArray fields = new JSONArray();
            for (String name : text(cursor, 2).split("\u001f", -1)) {
                fields.put(new JSONObject().put("name", name));
            }
            return result.put(Long.toString(id), new JSONObject()
                    .put("id", id).put("name", text(cursor, 1)).put("type", cursor.getInt(3)).put("flds", fields));
        });
        String[] columns = {"ord", "question_format", "answer_format"};
        for (Long id : ids) {
            JSONObject model = result.optJSONObject(Long.toString(id));
            if (model == null) {
                continue;
            }
            JSONArray templates = new JSONArray();
            read("models/" + id + "/templates", columns, null, null, cursor -> templates.put(new JSONObject()
                    .put("ord", cursor.getInt(0)).put("qfmt", text(cursor, 1)).put("afmt", text(cursor, 2))));
            try {
                model.put("tmpls", templates);
            } catch (JSONException impossible) {
                throw new IllegalStateException(impossible);
            }
        }
        return result;
    }

    @Override
    public void answer(long note, int ord, int rating, long tookMs) throws Refusal {
        ContentValues values = new ContentValues();
        values.put("note_id", note);
        values.put("ord", ord);
        values.put("answer_ease", rating);
        values.put("time_taken", tookMs);
        try {
            resolver.update(Uri.withAppendedPath(ROOT, "schedule"), values, null, null);
        } catch (RuntimeException error) {
            throw notReady("AnkiDroid: " + error.getMessage(), error);
        }
    }

    private static String text(Cursor cursor, int column) {
        String value = cursor.getString(column);
        return value == null ? "" : value;
    }
}
