// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * One sync: enter the device's reviews in AnkiDroid, then hand out fresh
 * cards. The counterpart of the desktop add-on's engine.py. AnkiDroid does all
 * scheduling; nothing here computes an interval.
 */
final class Sync implements SyncServer.Service {
    static final int MAX_CARDS_PER_DECK = 500;
    static final int MAX_AHEAD_DAYS = 7;
    static final int DEFAULT_AHEAD_DAYS = 2;
    // Anki's default. AnkiDroid does not tell other apps the owner's setting.
    private static final int DAY_STARTS_AT = 4;
    private static final int CHUNK = 100;
    // AnkiDroid shows an error window for every answer it refuses.
    private static final int ATTEMPTS = 3;
    private static final int MAX_FAILED = 2;
    private static final String AWAKE = " -is:suspended -is:buried";

    /** Turns rendered cards into pack cards (cards.js), in order. */
    interface Converter {
        /**
         * @param cards  {question, answer, ord, model, fields} per card
         * @param models note types by id
         * @return per card: an object of pack card fields, or the reason it
         *     is skipped as text
         */
        JSONArray convert(JSONArray cards, JSONObject models) throws Exception;

        byte[] media(String name) throws Exception;
    }

    interface Listener {
        void synced(JSONObject reply);
    }

    /** A card chosen for the device. */
    private static final class Planned {
        Anki.Card card;
        int day;
        long dueAt;
        String[] labels = {"", "", "", ""};
    }

    private final Anki anki;
    private final Ledger ledger;
    private final Converter converter;
    private final String collection;
    private final Listener listener;

    Sync(Anki anki, Ledger ledger, Converter converter, String collection, Listener listener) {
        this.anki = anki;
        this.ledger = ledger;
        this.converter = converter;
        this.collection = collection;
        this.listener = listener;
    }

    @Override
    public JSONObject decks() throws Exception {
        JSONArray list = new JSONArray();
        List<Anki.Deck> decks = anki.decks();
        for (Anki.Deck deck : decks) {
            if (deck.filtered) {
                continue;
            }
            int total = anki.find(within(deck, decks)).length;
            if (total > 0) {
                list.put(new JSONObject()
                        .put("id", Long.toString(deck.id)).put("name", deck.name)
                        .put("new", deck.newCount).put("learn", deck.learnCount)
                        .put("review", deck.reviewCount).put("total", total));
            }
        }
        return new JSONObject().put("collection", collection).put("decks", list);
    }

    @Override
    public byte[] media(String name) throws Exception {
        return converter.media(name);
    }

    @Override
    public JSONObject sync(JSONObject request, String device) throws Exception {
        String given = request.isNull("collection") ? "" : request.optString("collection");
        JSONArray wanted = list(request, "decks");
        JSONArray reviews = list(request, "reviews");
        int ahead = Math.max(0, Math.min(MAX_AHEAD_DAYS, request.optInt("ahead_days", DEFAULT_AHEAD_DAYS)));
        Set<Long> ids = new LinkedHashSet<>();
        for (int index = 0; index < wanted.length(); index++) {
            Long id = number(wanted.opt(index));
            if (id == null) {
                throw new Refusal(400, "bad_request", "deck ids must be numbers");
            }
            ids.add(id);
        }
        if (!given.isEmpty() && !given.equals(collection)) {
            throw new Refusal(409, "other_profile", "this Kindle was connected to another Anki");
        }
        if (reviews.length() > 0 && !ids.isEmpty() && foreign(ids, reviews)) {
            throw new Refusal(409, "other_profile", "AnkiDroid has none of this device's decks and cards");
        }
        JSONArray results = applyReviews(reviews, device);
        JSONObject reply = new JSONObject()
                .put("collection", collection)
                // The phone's own Anki has the reviews; other devices get them
                // when AnkiDroid next syncs.
                .put("ankiweb", "later")
                .put("results", results)
                .put("decks", snapshot(ids, ahead))
                .put("now", System.currentTimeMillis() / 1000)
                .put("day_end", dayEnd(System.currentTimeMillis()) / 1000);
        listener.synced(reply);
        return reply;
    }

    /**
     * Whether AnkiDroid holds other cards than the ones the device got: it was
     * emptied, or installed anew and has not synced yet. Its reviews would all
     * be "missing" and gone.
     */
    private boolean foreign(Set<Long> ids, JSONArray reviews) throws Refusal {
        for (int index = 0; index < reviews.length(); index++) {
            JSONObject review = reviews.optJSONObject(index);
            Long card = review == null ? null : number(review.opt("card"));
            if (card != null && anki.card(card) != null) {
                return false;
            }
        }
        // None of the cards is there. They may just have been deleted, but not
        // when nothing else is there either: a deck alone says little, every
        // collection has the deck Default.
        List<Long> all = new ArrayList<>();
        boolean known = false;
        for (Anki.Deck deck : anki.decks()) {
            all.add(deck.id);
            known |= ids.contains(deck.id);
        }
        return !known || anki.find("(did:" + joined(all) + ")").length == 0;
    }

    private static JSONArray list(JSONObject request, String name) throws Refusal {
        if (request.isNull(name)) {
            return new JSONArray();
        }
        JSONArray list = request.optJSONArray(name);
        if (list == null) {
            // An empty Lua table may arrive as {}.
            JSONObject empty = request.optJSONObject(name);
            if (empty == null || empty.length() > 0) {
                throw new Refusal(400, "bad_request", "reviews and decks must be lists");
            }
            return new JSONArray();
        }
        return list;
    }

    // -- reviews ----------------------------------------------------------

    private static final class Review {
        String uid;
        long card;
        /** 1 to 4, or 0 to suspend the card instead. */
        int rating;
        long base;
        long at;
        long took;
    }

    /**
     * Enter device reviews, oldest first. The results are those of the
     * protocol. A review AnkiDroid fails on gets no result, so the device
     * sends it again; later reviews of that card wait with it.
     */
    JSONArray applyReviews(JSONArray raw, String device) throws Exception {
        JSONArray results = new JSONArray();
        List<Review> reviews = new ArrayList<>();
        for (int index = 0; index < raw.length(); index++) {
            JSONObject entry = raw.optJSONObject(index);
            if (entry == null) {
                continue;
            }
            String uid = entry.isNull("uid") ? "" : entry.optString("uid");
            Long card = number(entry.opt("card"));
            boolean suspend = "suspend".equals(entry.optString("action"));
            Long rating = suspend ? Long.valueOf(0) : number(entry.opt("rating"));
            Long base = entry.isNull("base") ? Long.valueOf(0) : number(entry.opt("base"));
            Long at = number(entry.opt("at"));
            Long took = number(entry.opt("took"));
            if (uid.isEmpty() || card == null || rating == null || rating < (suspend ? 0 : 1) || rating > 4
                    || base == null || at == null) {
                results.put(result(uid, "invalid"));
                continue;
            }
            Review review = new Review();
            review.uid = uid;
            review.card = card;
            review.rating = rating.intValue();
            review.base = base;
            review.at = at;
            review.took = Math.max(0, Math.min(600_000, took == null ? 0 : took));
            reviews.add(review);
        }
        Collections.sort(reviews, (left, right) -> Long.compare(left.at, right.at));
        Set<Long> failed = new HashSet<>();
        if (!reviews.isEmpty()) {
            anki.prepareAnswers();
        }
        for (Review review : reviews) {
            Ledger.Entry known = ledger.get(review.uid);
            if (known != null && !known.result.equals(Ledger.PENDING)) {
                // One that was refused gets the same answer again.
                results.put(result(review.uid, known.result.equals("applied") ? "duplicate" : known.result));
                continue;
            }
            // Two refused cards: someone is studying on the phone right now
            // and AnkiDroid takes nothing else. The rest waits as well.
            if (failed.contains(review.card) || failed.size() >= MAX_FAILED) {
                continue;
            }
            String result = apply(review, device, known);
            if (result == null) {
                failed.add(review.card);
            } else {
                results.put(result(review.uid, result));
            }
        }
        return results;
    }

    /** The result, or null when AnkiDroid did not take the review. */
    private String apply(Review review, String device, Ledger.Entry pending) throws Refusal, InterruptedException {
        Anki.Card card = anki.card(review.card);
        if (card == null) {
            note(review, device, "missing", -1);
            return "missing";
        }
        if (review.rating == 0) {
            if (card.queue != Anki.QUEUE_SUSPENDED) {
                anki.suspend(card);
                Anki.Card after = anki.card(review.card);
                if (after == null || after.queue != Anki.QUEUE_SUSPENDED) {
                    return null;
                }
            }
            // The count is what later reviews are compared with; this is none.
            note(review, device, "applied", -1);
            return "applied";
        }
        if (pending != null && card.reps > pending.reps) {
            // Entered just before the app stopped, ahead of the ledger.
            note(review, device, "applied", pending.reps + 1);
            return "duplicate";
        }
        // Every answer raises the count by one. More answers than the device
        // was told of and we entered for it since: another device got there first.
        if (card.reps > Math.max(review.base, ledger.lastReps(review.card, device, review.base))) {
            note(review, device, "reviewed_elsewhere", -1);
            return "reviewed_elsewhere";
        }
        if (card.queue == Anki.QUEUE_SUSPENDED) {
            note(review, device, "suspended", -1);
            return "suspended";
        }
        note(review, device, Ledger.PENDING, card.reps);
        for (int attempt = 0; attempt < ATTEMPTS; attempt++) {
            if (attempt > 0) {
                // Someone is studying on the phone right now: AnkiDroid's
                // screen prepares a new queue after every change. Let it
                // finish first.
                Thread.sleep(200L * attempt);
                anki.prepareAnswers();
            }
            anki.answer(card, review.rating, review.took);
            // AnkiDroid reports success even when its scheduler refused.
            Anki.Card after = anki.card(review.card);
            if (after != null && after.answeredSince(card)) {
                note(review, device, "applied", after.reps);
                return "applied";
            }
        }
        ledger.remove(review.uid);
        return null;
    }

    private void note(Review review, String device, String result, int reps) {
        ledger.put(review.uid, review.card, device, review.base, result, reps);
    }

    private static JSONObject result(String uid, String result) throws JSONException {
        return new JSONObject().put("uid", uid).put("result", result);
    }

    // -- cards ------------------------------------------------------------

    private JSONArray snapshot(Set<Long> ids, int ahead) throws Exception {
        List<Anki.Deck> all = anki.decks();
        Map<Long, Anki.Deck> known = new HashMap<>();
        for (Anki.Deck deck : all) {
            known.put(deck.id, deck);
        }
        List<Anki.Deck> chosen = new ArrayList<>();
        for (Long id : ids) {
            Anki.Deck deck = known.get(id);
            if (deck != null && !deck.filtered) {
                chosen.add(deck);
            }
        }
        JSONArray result = new JSONArray();
        Set<Long> seen = new HashSet<>();
        for (Anki.Deck deck : chosen) {
            // A chosen parent already includes its subdecks.
            boolean covered = false;
            for (Anki.Deck parent : chosen) {
                covered |= deck.name.startsWith(parent.name + "::");
            }
            if (!covered) {
                result.put(deckSnapshot(deck, all, known, ahead, seen));
            }
        }
        return result;
    }

    private JSONObject deckSnapshot(Anki.Deck deck, List<Anki.Deck> all, Map<Long, Anki.Deck> known,
                                    int ahead, Set<Long> seen) throws Exception {
        String within = within(deck, all);
        List<Planned> plan = new ArrayList<>(today(deck));
        Set<Long> queued = new HashSet<>();
        for (Planned item : plan) {
            queued.add(item.card.id);
        }
        // Learning steps that come up later today.
        long dayEnd = dayEnd(System.currentTimeMillis()) / 1000;
        List<Anki.Card> learning = anki.cards(within + " is:learn" + AWAKE);
        Collections.sort(learning, (left, right) -> Long.compare(left.due, right.due));
        for (Anki.Card card : learning) {
            if (card.queue == Anki.QUEUE_LEARNING && card.due < dayEnd && !queued.contains(card.id)) {
                Planned item = new Planned();
                item.card = card;
                item.dueAt = card.due;
                plan.add(item);
            }
        }
        for (int day = 1; day <= ahead && plan.size() < MAX_CARDS_PER_DECK; day++) {
            List<Anki.Card> due = firstCards(within + " prop:due=" + day + AWAKE, MAX_CARDS_PER_DECK);
            for (Anki.Card card : due) {
                if (card.queue == Anki.QUEUE_REVIEW || card.queue == Anki.QUEUE_DAY_LEARNING) {
                    plan.add(planned(card, day));
                }
            }
        }
        JSONObject newOptions = deck.options.optJSONObject("new");
        int perDay = newOptions == null ? 0 : Math.max(0, newOptions.optInt("perDay"));
        int room = Math.min(perDay * ahead, MAX_CARDS_PER_DECK - plan.size());
        if (room > 0) {
            int index = 0;
            for (Anki.Card card : nextNew(within, room + queued.size())) {
                if (index < room && !queued.contains(card.id)) {
                    plan.add(planned(card, 1 + index / perDay));
                    index += 1;
                }
            }
        }

        List<Planned> kept = new ArrayList<>();
        for (Planned item : plan) {
            if (kept.size() < MAX_CARDS_PER_DECK && seen.add(item.card.id)) {
                kept.add(item);
            }
        }
        JSONArray cards = new JSONArray();
        Map<String, Integer> skipped = new LinkedHashMap<>();
        for (Planned item : new ArrayList<>(kept)) {
            if (item.card.question == null) {
                kept.remove(item);
                skipped.merge("too_large", 1, Integer::sum);
            }
        }
        JSONArray contents = contents(kept);
        for (int index = 0; index < kept.size(); index++) {
            JSONObject fields = contents.optJSONObject(index);
            if (fields == null) {
                String reason = contents.optString(index, "failed");
                skipped.merge(reason, 1, Integer::sum);
                continue;
            }
            Planned item = kept.get(index);
            Anki.Deck home = known.get(item.card.homeDeck != 0 ? item.card.homeDeck : item.card.deck);
            int[] seconds = Buttons.seconds(item.card, home == null ? deck.options : home.options);
            JSONArray buttons = new JSONArray();
            for (int button = 0; button < 4; button++) {
                buttons.put(new JSONObject().put("secs", seconds[button]).put("label", item.labels[button]));
            }
            cards.put(fields.put("id", Long.toString(item.card.id))
                    .put("base", Integer.toString(item.card.reps))
                    .put("day", item.day).put("due_at", item.dueAt).put("buttons", buttons));
        }
        return new JSONObject().put("id", Long.toString(deck.id)).put("name", deck.name)
                .put("cards", cards).put("skipped", new JSONObject(skipped));
    }

    private static Planned planned(Anki.Card card, int day) {
        Planned item = new Planned();
        item.card = card;
        item.day = day;
        return item;
    }

    /** What AnkiDroid would show today, in its order. */
    private List<Planned> today(Anki.Deck deck) throws Refusal {
        List<Anki.Queued> queue = anki.queue(deck.id, MAX_CARDS_PER_DECK);
        Set<Long> notes = new LinkedHashSet<>();
        for (Anki.Queued item : queue) {
            notes.add(item.note);
        }
        Map<String, Anki.Card> cards = new HashMap<>();
        for (List<Long> chunk : chunks(new ArrayList<>(notes))) {
            for (Anki.Card card : anki.cards("nid:" + joined(chunk))) {
                cards.put(card.note + "/" + card.ord, card);
            }
        }
        List<Planned> plan = new ArrayList<>();
        for (Anki.Queued item : queue) {
            Anki.Card card = cards.get(item.note + "/" + item.ord);
            if (card != null) {
                Planned planned = planned(card, 0);
                planned.labels = item.labels;
                plan.add(planned);
            }
        }
        return plan;
    }

    /** At most {@code limit} cards of a search, without rendering the rest. */
    private List<Anki.Card> firstCards(String search, int limit) throws Refusal {
        long[] ids = anki.find(search);
        List<Long> first = new ArrayList<>();
        for (int index = 0; index < ids.length && index < limit; index++) {
            first.add(ids[index]);
        }
        List<Anki.Card> cards = new ArrayList<>();
        for (List<Long> chunk : chunks(first)) {
            cards.addAll(anki.cards("cid:" + joined(chunk)));
        }
        return cards;
    }

    /**
     * The next new cards by position. A deck can hold tens of thousands and
     * AnkiDroid renders every card it returns, so first find the position up
     * to which there are enough.
     */
    private List<Anki.Card> nextNew(String within, int count) throws Refusal {
        String search = within + " is:new" + AWAKE;
        if (anki.find(search).length > count) {
            long low = 0;
            long high = Integer.MAX_VALUE;
            while (low < high) {
                long middle = (low + high) / 2;
                if (anki.find(search + " prop:pos<=" + middle).length >= count) {
                    high = middle;
                } else {
                    low = middle + 1;
                }
            }
            List<Anki.Card> cards = firstCards(search + " prop:pos<" + low, count);
            cards.addAll(firstCards(search + " prop:pos=" + low, count - cards.size()));
            return byPosition(cards);
        }
        return byPosition(firstCards(search, count));
    }

    private static List<Anki.Card> byPosition(List<Anki.Card> cards) {
        Collections.sort(cards, (left, right) -> left.due != right.due
                ? Long.compare(left.due, right.due) : Long.compare(left.id, right.id));
        return cards;
    }

    private JSONArray contents(List<Planned> plan) throws Exception {
        JSONArray result = new JSONArray();
        for (int start = 0; start < plan.size(); start += CHUNK) {
            List<Planned> part = plan.subList(start, Math.min(plan.size(), start + CHUNK));
            Set<Long> noteIds = new LinkedHashSet<>();
            for (Planned item : part) {
                noteIds.add(item.card.note);
            }
            Map<Long, Anki.Note> notes = new HashMap<>();
            Set<Long> modelIds = new LinkedHashSet<>();
            for (Anki.Note note : anki.notes(noteIds)) {
                notes.put(note.id, note);
                modelIds.add(note.model);
            }
            JSONArray input = new JSONArray();
            for (Planned item : part) {
                Anki.Note note = notes.get(item.card.note);
                input.put(new JSONObject()
                        .put("question", item.card.question).put("answer", item.card.answer)
                        .put("ord", item.card.ord)
                        .put("model", note == null ? "" : Long.toString(note.model))
                        .put("fields", note == null ? "" : note.fields));
            }
            JSONArray converted = converter.convert(input, anki.models(modelIds));
            for (int index = 0; index < part.size(); index++) {
                result.put(converted.opt(index));
            }
        }
        return result;
    }

    // -- helpers ----------------------------------------------------------

    /**
     * Search for the cards in a deck and its subdecks, by id: a name would
     * need escaping. Without the brackets, what follows in the search holds
     * only for the last deck.
     */
    private static String within(Anki.Deck deck, List<Anki.Deck> all) {
        StringBuilder ids = new StringBuilder(Long.toString(deck.id));
        for (Anki.Deck other : all) {
            if (other.name.startsWith(deck.name + "::") && !other.filtered) {
                ids.append(',').append(other.id);
            }
        }
        return "(did:" + ids + ")";
    }

    private static List<List<Long>> chunks(List<Long> ids) {
        List<List<Long>> result = new ArrayList<>();
        for (int start = 0; start < ids.size(); start += CHUNK) {
            result.add(ids.subList(start, Math.min(ids.size(), start + CHUNK)));
        }
        return result;
    }

    static String joined(Iterable<Long> ids) {
        StringBuilder text = new StringBuilder();
        for (Long id : ids) {
            text.append(text.length() > 0 ? "," : "").append(id);
        }
        return text.toString();
    }

    /** When Anki's study day ends, epoch milliseconds. */
    static long dayEnd(long now) {
        Calendar end = Calendar.getInstance();
        end.setTimeInMillis(now);
        end.set(Calendar.HOUR_OF_DAY, DAY_STARTS_AT);
        end.set(Calendar.MINUTE, 0);
        end.set(Calendar.SECOND, 0);
        end.set(Calendar.MILLISECOND, 0);
        if (end.getTimeInMillis() <= now) {
            end.add(Calendar.DAY_OF_MONTH, 1);
        }
        return end.getTimeInMillis();
    }

    /** A whole number, also as text: small JSON encoders lose long ones. */
    private static Long number(Object value) {
        if (value instanceof Number) {
            return ((Number) value).longValue();
        }
        if (value instanceof String) {
            try {
                return Long.valueOf(((String) value).trim());
            } catch (NumberFormatException notANumber) {
                return null;
            }
        }
        return null;
    }
}
