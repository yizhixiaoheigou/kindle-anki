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
        /** Null when the card is too large for AnkiDroid to hand over. */
        String question = "";
        String answer = "";

        /** Whether the card was answered since. The queue alone tells nothing: it may have been buried. */
        boolean answeredSince(Card before) {
            return reps != before.reps || type != before.type || due != before.due
                    || left != before.left || deck != before.deck;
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

    /** One card without its texts, or null when there is none. */
    Card card(long id) throws Refusal;

    /** The notes; one too large to hand over is left out. */
    List<Note> notes(Collection<Long> ids) throws Refusal;

    /** Note types in the shape Anki itself uses: {id: {id, name, type, flds, tmpls}}. */
    JSONObject models(Collection<Long> ids) throws Refusal;

    /** Call before a row of answers, and again after one was refused. */
    void prepareAnswers() throws Refusal;

    /**
     * Answer a card now, through AnkiDroid's scheduler. It may refuse without
     * saying so: compare the card before and after.
     */
    void answer(Card card, int rating, long tookMs) throws Refusal;

    /** Suspend a card, as its owner would in AnkiDroid. */
    void suspend(Card card) throws Refusal;
}
