// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import org.json.JSONObject;

import java.util.Collection;
import java.util.List;

/** What the sync needs from AnkiDroid. {@link AnkiDroid} is the real one. */
interface Anki {
    int QUEUE_SUSPENDED = -1;
    int QUEUE_NEW = 0;
    int QUEUE_LEARNING = 1; // due is an epoch second
    int QUEUE_REVIEW = 2;
    int QUEUE_DAY_LEARNING = 3;

    int TYPE_REVIEW = 2;
    int TYPE_RELEARNING = 3;

    final class Deck {
        long id;
        /** The full name, "Law::Contracts". */
        String name;
        boolean filtered;
        int newCount;
        int learnCount;
        int reviewCount;
        /** The deck's options as Anki stores them; empty for a filtered deck. */
        JSONObject options = new JSONObject();
    }

    /** A card waiting today, in the order Anki would show it. */
    final class Queued {
        long note;
        int ord;
        /** Anki's own text on the four buttons. */
        String[] labels = {"", "", "", ""};
    }

    final class Card {
        long id;
        long note;
        int ord;
        long deck;
        /** The deck a card in a filtered deck came from, otherwise 0. */
        long homeDeck;
        int type;
        int queue;
        long due;
        /** Steps left, as Anki packs them. */
        int left;
        /** How often the card has been answered. */
        int reps;
        String question = "";
        String answer = "";

        /** Whether anything an answer changes is different. */
        boolean differsFrom(Card other) {
            return reps != other.reps || queue != other.queue || type != other.type || due != other.due
                    || left != other.left || deck != other.deck;
        }
    }

    final class Note {
        long id;
        long model;
        /** Field values joined with U+001F, as Anki stores them. */
        String fields = "";
    }

    List<Deck> decks() throws Refusal;

    List<Queued> queue(long deck, int limit) throws Refusal;

    /** Ids of the cards an Anki search finds. */
    long[] find(String search) throws Refusal;

    /** The cards an Anki search finds, rendered. Slow for large results. */
    List<Card> cards(String search) throws Refusal;

    List<Note> notes(Collection<Long> ids) throws Refusal;

    /** Note types in the shape Anki itself uses: {id: {id, name, type, flds, tmpls}}. */
    JSONObject models(Collection<Long> ids) throws Refusal;

    /**
     * Have AnkiDroid drop the study queue it prepared. While it holds one, it
     * takes an answer only for the card at its top.
     */
    void dropQueue() throws Refusal;

    /** Answer a card now, through AnkiDroid's scheduler. */
    void answer(long note, int ord, int rating, long tookMs) throws Refusal;
}
