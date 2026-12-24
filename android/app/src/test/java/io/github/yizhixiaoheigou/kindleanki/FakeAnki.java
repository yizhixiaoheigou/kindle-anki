package io.github.yizhixiaoheigou.kindleanki;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** AnkiDroid as far as Sync knows it: cards in memory and the few searches it uses. */
final class FakeAnki implements Anki {
    final List<Deck> decks = new ArrayList<>();
    final Map<Long, Card> cards = new TreeMap<>();
    final List<String> answers = new ArrayList<>();
    final Set<Long> buried = new HashSet<>();
    /** How often AnkiDroid ignores an answer before it takes one. */
    int refusals;
    int prepared;
    /** How many cards had to be rendered. */
    int rendered;
    long today = 100;

    Deck deck(long id, String name) throws Exception {
        Deck deck = new Deck();
        deck.id = id;
        deck.name = name;
        deck.options = new JSONObject("{\"new\":{\"perDay\":2,\"delays\":[1,10]},\"lapse\":{\"delays\":[10]}}");
        decks.add(deck);
        return deck;
    }

    Card card(long id, long deck, int queue, long due) {
        Card card = new Card();
        card.id = id;
        card.note = id + 5000;
        card.deck = deck;
        card.queue = queue;
        card.type = queue == QUEUE_DAY_LEARNING ? 1 : Math.max(0, queue);
        card.due = due;
        card.left = 2;
        card.question = "q" + id;
        card.answer = "a" + id;
        cards.put(id, card);
        return card;
    }

    private static Card copy(Card card) {
        Card copy = new Card();
        copy.id = card.id;
        copy.note = card.note;
        copy.ord = card.ord;
        copy.deck = card.deck;
        copy.homeDeck = card.homeDeck;
        copy.type = card.type;
        copy.queue = card.queue;
        copy.due = card.due;
        copy.left = card.left;
        copy.reps = card.reps;
        copy.question = card.question;
        copy.answer = card.answer;
        return copy;
    }

    @Override
    public List<Deck> decks() {
        return decks;
    }

    @Override
    public List<Queued> queue(long deck, int limit) {
        String name = "";
        for (Deck item : decks) {
            name = item.id == deck ? item.name : name;
        }
        Set<Long> within = new HashSet<>();
        for (Deck item : decks) {
            if (item.name.equals(name) || item.name.startsWith(name + "::")) {
                within.add(item.id);
            }
        }
        List<Queued> result = new ArrayList<>();
        int fresh = 0;
        for (Card card : cards.values()) {
            boolean due = card.queue == QUEUE_REVIEW && card.due <= today || card.queue == QUEUE_NEW && fresh < 2;
            if (within.contains(card.deck) && due && !buried.contains(card.id) && result.size() < limit) {
                fresh += card.queue == QUEUE_NEW ? 1 : 0;
                Queued item = new Queued();
                item.note = card.note;
                item.ord = card.ord;
                item.labels = new String[]{"<1m", "<6m", "<10m", "4d"};
                result.add(item);
            }
        }
        return result;
    }

    private List<Card> search(String search) {
        List<Card> result = new ArrayList<>();
        for (Card card : cards.values()) {
            boolean match = true;
            for (String term : search.split(" ")) {
                match &= matches(card, term);
            }
            if (match) {
                result.add(copy(card));
            }
        }
        return result;
    }

    private boolean matches(Card card, String term) {
        Matcher ids = Pattern.compile("\\(?(did|cid|nid):([0-9,]+)\\)?").matcher(term);
        if (ids.matches()) {
            // Several decks without brackets would swallow the rest of the search.
            if (ids.group(1).equals("did") && !term.startsWith("(")) {
                throw new AssertionError("did: needs brackets");
            }
            long value = ids.group(1).equals("did") ? card.deck : ids.group(1).equals("cid") ? card.id : card.note;
            return java.util.Arrays.asList(ids.group(2).split(",")).contains(Long.toString(value));
        }
        Matcher number = Pattern.compile("prop:(due|pos)(<=|<|=)(\\d+)").matcher(term);
        if (number.matches()) {
            boolean position = number.group(1).equals("pos");
            if (position != (card.queue == QUEUE_NEW) || card.queue == QUEUE_LEARNING) {
                return false;
            }
            long value = position ? card.due : card.due - today;
            long wanted = Long.parseLong(number.group(3));
            return number.group(2).equals("=") ? value == wanted
                    : number.group(2).equals("<") ? value < wanted : value <= wanted;
        }
        switch (term) {
            case "is:new":
                return card.type == 0;
            case "is:learn":
                return card.queue == QUEUE_LEARNING || card.queue == QUEUE_DAY_LEARNING;
            case "-is:suspended":
                return card.queue != QUEUE_SUSPENDED;
            case "-is:buried":
                return !buried.contains(card.id);
            default:
                throw new AssertionError("unknown search: " + term);
        }
    }

    @Override
    public long[] find(String search) {
        return search(search).stream().mapToLong(card -> card.id).toArray();
    }

    @Override
    public List<Card> cards(String search) {
        List<Card> found = search(search);
        rendered += found.size();
        return found;
    }

    @Override
    public Card card(long id) {
        return cards.containsKey(id) ? copy(cards.get(id)) : null;
    }

    @Override
    public List<Note> notes(Collection<Long> ids) {
        List<Note> result = new ArrayList<>();
        for (Long id : ids) {
            Note note = new Note();
            note.id = id;
            note.model = 1;
            result.add(note);
        }
        return result;
    }

    @Override
    public JSONObject models(Collection<Long> ids) {
        return new JSONObject();
    }

    @Override
    public void prepareAnswers() {
        prepared += 1;
    }

    @Override
    public void suspend(Card suspended) {
        for (Card card : cards.values()) {
            if (card.id == suspended.id && refusals == 0) {
                card.queue = QUEUE_SUSPENDED;
            }
        }
    }

    @Override
    public void answer(Card answered, int rating, long tookMs) {
        if (refusals > 0) {
            refusals -= 1;
            return;
        }
        for (Card card : cards.values()) {
            if (card.id == answered.id) {
                card.reps += 1;
                card.type = card.queue = QUEUE_REVIEW;
                card.due = today + rating;
                answers.add(card.id + ":" + rating);
            }
        }
    }

    /** Converter that keeps the text; "skip" as a question is skipped. */
    static Sync.Converter converter() {
        return new Sync.Converter() {
            @Override
            public JSONArray convert(JSONArray cards, JSONObject models) throws Exception {
                JSONArray result = new JSONArray();
                for (int index = 0; index < cards.length(); index++) {
                    String question = cards.getJSONObject(index).getString("question");
                    result.put(question.equals("skip") ? "images_not_readable" : new JSONObject()
                            .put("type", "short_answer").put("front", question)
                            .put("back", cards.getJSONObject(index).getString("answer")));
                }
                return result;
            }

            @Override
            public byte[] media(String name) {
                return name.equals("a.png") ? new byte[]{1, 2, 3} : null;
            }
        };
    }

    static final class Memory implements Ledger {
        private final Map<String, Object[]> entries = new java.util.LinkedHashMap<>();

        @Override
        public Entry get(String uid) {
            Object[] entry = entries.get(uid);
            return entry == null ? null : new Entry((String) entry[1], (Integer) entry[2]);
        }

        @Override
        public int lastReps(long card, String device, long base) {
            int reps = -1;
            for (Object[] entry : entries.values()) {
                if ((Long) entry[0] == card && entry[1].equals("applied")
                        && entry[3].equals(device) && (Long) entry[4] == base) {
                    reps = (Integer) entry[2];
                }
            }
            return reps;
        }

        @Override
        public void put(String uid, long card, String device, long base, String result, int reps) {
            entries.remove(uid);
            entries.put(uid, new Object[]{card, result, reps, device, base});
        }

        @Override
        public void remove(String uid) {
            entries.remove(uid);
        }
    }
}
