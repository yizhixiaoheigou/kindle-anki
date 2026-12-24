package io.github.yizhixiaoheigou.kindleanki;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.List;

public class SyncTest {
    private FakeAnki anki;
    private FakeAnki.Memory ledger;
    private Sync sync;

    @Before
    public void setUp() throws Exception {
        anki = new FakeAnki();
        ledger = new FakeAnki.Memory();
        sync = new Sync(anki, ledger, FakeAnki.converter(), "mine", reply -> { });
        anki.deck(1, "Law");
        anki.deck(2, "Law::Contracts");
        anki.deck(3, "Other");
    }

    private static JSONObject review(String uid, long card, int rating, long at, int base) throws Exception {
        return new JSONObject().put("uid", uid).put("card", Long.toString(card)).put("rating", rating)
                .put("at", Long.toString(at)).put("took", 4000).put("base", Integer.toString(base));
    }

    private List<String> apply(JSONObject... reviews) throws Exception {
        return applyFrom("kindle", reviews);
    }

    private List<String> applyFrom(String device, JSONObject... reviews) throws Exception {
        List<String> results = new ArrayList<>();
        JSONArray answered = sync.applyReviews(new JSONArray(reviews), device);
        for (int index = 0; index < answered.length(); index++) {
            JSONObject result = answered.getJSONObject(index);
            results.add(result.getString("uid") + "=" + result.getString("result"));
        }
        return results;
    }

    private JSONObject request(long... decks) throws Exception {
        return new JSONObject().put("protocol", 1).put("decks", new JSONArray(decks));
    }

    // -- reviews ----------------------------------------------------------

    @Test
    public void entersReviewsInTheOrderTheyWereDoneAndOnlyOnce() throws Exception {
        anki.card(10, 1, Anki.QUEUE_NEW, 1);
        JSONObject again = review("a", 10, 1, 1000, 0);
        JSONObject good = review("b", 10, 3, 2000, 0);
        assertEquals(List.of("a=applied", "b=applied"), apply(good, again));
        assertEquals(List.of("10:1", "10:3"), anki.answers);
        assertEquals(List.of("a=duplicate", "b=duplicate"), apply(again, good));
        assertEquals(2, anki.answers.size());
        // Studied on after the resend was lost; still based on the first sync.
        assertEquals(List.of("c=applied"), apply(review("c", 10, 4, 3000, 0)));
    }

    @Test
    public void suspendsACardTheReaderIsDoneWith() throws Exception {
        Anki.Card card = anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        JSONObject stop = review("b", 10, 0, 2000, 0).put("action", "suspend");
        stop.remove("rating");
        assertEquals(List.of("a=applied", "b=applied"), apply(review("a", 10, 3, 1000, 0), stop));
        assertEquals(Anki.QUEUE_SUSPENDED, card.queue);
        assertEquals(List.of("10:3"), anki.answers);
        assertEquals(List.of("b=duplicate"), apply(stop));
        assertEquals(List.of("c=invalid"), apply(review("c", 10, 0, 3000, 0)));

        // AnkiDroid did not do it: the device keeps the entry.
        anki.card(11, 1, Anki.QUEUE_REVIEW, 100);
        anki.refusals = 1;
        assertEquals(List.of(), apply(review("d", 11, 1, 2000, 0).put("action", "suspend")));
    }

    @Test
    public void aReviewDoneOnThePhoneInTheMeantimeStands() throws Exception {
        Anki.Card card = anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        card.reps = 6;
        assertEquals(List.of("a=reviewed_elsewhere"), apply(review("a", 10, 3, 1000, 5)));
        assertEquals(List.of("b=applied"), apply(review("b", 10, 3, 2000, 6)));
        card.reps = 8;
        assertEquals(List.of("c=reviewed_elsewhere"), apply(review("c", 10, 3, 3000, 6)));
        assertEquals(1, anki.answers.size());
    }

    @Test
    public void ofTwoDevicesWithTheSameCardTheFirstCounts() throws Exception {
        anki.card(10, 1, Anki.QUEUE_REVIEW, 100).reps = 5;
        assertEquals(List.of("a=applied"), applyFrom("one", review("a", 10, 1, 1000, 5)));
        assertEquals(List.of("b=reviewed_elsewhere"), applyFrom("two", review("b", 10, 3, 2000, 5)));
        assertEquals(List.of("c=applied"), applyFrom("one", review("c", 10, 3, 3000, 5)));
    }

    @Test
    public void aLowerCountAfterARestoredBackupIsNoticed() throws Exception {
        Anki.Card card = anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        card.reps = 11;
        assertEquals(List.of("a=applied"), apply(review("a", 10, 3, 1000, 11)));
        card.reps = 9; // Restored to 8, then answered on the phone.
        assertEquals(List.of("b=reviewed_elsewhere"), apply(review("b", 10, 3, 2000, 8)));
    }

    @Test
    public void anEmptiedAnkiDroidDoesNotSwallowReviews() throws Exception {
        JSONObject request = request(7).put("reviews", new JSONArray().put(review("a", 10, 3, 1000, 0)));
        try {
            sync.sync(request, "kindle");
            fail("not refused");
        } catch (Refusal refusal) {
            assertEquals("other_profile", refusal.code);
        }
        // The deck was deleted, but the card moved elsewhere: the same Anki.
        anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        assertEquals(1, sync.sync(request, "kindle").getJSONArray("results").length());
        // Only that card is gone.
        request = request(1).put("reviews", new JSONArray().put(review("b", 99, 3, 1000, 0)));
        assertEquals("missing", sync.sync(request, "kindle").getJSONArray("results")
                .getJSONObject(0).getString("result"));
        // The deck Default is there even when AnkiDroid is empty.
        anki.cards.clear();
        request = request(1).put("reviews", new JSONArray().put(review("c", 10, 3, 1000, 0)));
        try {
            sync.sync(request, "kindle");
            fail("not refused");
        } catch (Refusal refusal) {
            assertEquals("other_profile", refusal.code);
        }
        assertNull(ledger.get("c"));
    }

    @Test
    public void aRefusedReviewIsNotReportedAsEnteredLater() throws Exception {
        anki.card(10, 1, Anki.QUEUE_REVIEW, 100).reps = 5;
        JSONObject review = review("a", 10, 3, 1000, 4);
        assertEquals(List.of("a=reviewed_elsewhere"), apply(review));
        assertEquals(List.of("a=reviewed_elsewhere"), apply(review));
    }

    @Test
    public void aCardTooLargeToReadIsSkipped() throws Exception {
        anki.card(10, 3, Anki.QUEUE_REVIEW, 100).question = null;
        anki.card(11, 3, Anki.QUEUE_REVIEW, 100);
        JSONObject deck = sync.sync(request(3), "kindle").getJSONArray("decks").getJSONObject(0);
        assertEquals("{\"too_large\":1}", deck.getJSONObject("skipped").toString());
        assertEquals("11", deck.getJSONArray("cards").getJSONObject(0).getString("id"));
    }

    @Test
    public void aReviewEnteredJustBeforeACrashIsNotEnteredAgain() throws Exception {
        Anki.Card card = anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        ledger.put("a", 10, "kindle", 0, Ledger.PENDING, 0);
        card.reps = 1;
        assertEquals(List.of("a=duplicate"), apply(review("a", 10, 3, 1000, 0)));
        ledger.put("b", 10, "kindle", 0, Ledger.PENDING, 1);
        assertEquals(List.of("b=applied"), apply(review("b", 10, 3, 1000, 0)));
        assertEquals(1, anki.answers.size());
    }

    @Test
    public void unusableReviewsGetAFinalAnswer() throws Exception {
        anki.card(10, 1, Anki.QUEUE_SUSPENDED, 100);
        assertEquals(List.of("a=invalid", "b=invalid", "c=missing", "d=suspended"), apply(
                review("a", 10, 5, 1000, 0), new JSONObject().put("uid", "b"),
                review("c", 99, 3, 1000, 0), review("d", 10, 3, 2000, 0)));
        assertTrue(anki.answers.isEmpty());
    }

    @Test
    public void aReviewAnkiDroidDoesNotTakeIsSentAgain() throws Exception {
        anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        anki.card(11, 1, Anki.QUEUE_REVIEW, 100);
        anki.refusals = 3;
        assertEquals(List.of("c=applied"), apply(
                review("a", 10, 1, 1000, 0), review("b", 10, 3, 2000, 0), review("c", 11, 3, 3000, 0)));
        assertNull(ledger.get("a"));
        assertEquals(List.of("a=applied", "b=applied"), apply(
                review("a", 10, 1, 1000, 0), review("b", 10, 3, 2000, 0)));
    }

    @Test
    public void stopsWhenAnkiDroidTakesNothing() throws Exception {
        for (int id = 10; id < 20; id++) {
            anki.card(id, 1, Anki.QUEUE_REVIEW, 100);
        }
        anki.refusals = 1000;
        assertEquals(List.of(), apply(review("a", 10, 3, 1000, 0), review("b", 11, 3, 2000, 0),
                review("c", 12, 3, 3000, 0), review("d", 13, 3, 4000, 0)));
        assertEquals(1000 - 6, anki.refusals);
    }

    @Test
    public void triesAgainWhenSomeoneStudiesOnThePhone() throws Exception {
        anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        anki.refusals = 2;
        assertEquals(List.of("a=applied"), apply(review("a", 10, 3, 1000, 0)));
        assertEquals(3, anki.prepared);
        assertEquals(1, anki.answers.size());
    }

    // -- cards ------------------------------------------------------------

    @Test
    public void sendsTodayTheRestOfTodayAndTheComingDays() throws Exception {
        long soon = System.currentTimeMillis() / 1000 + 1;
        anki.card(10, 1, Anki.QUEUE_REVIEW, 99).reps = 4;
        anki.card(11, 2, Anki.QUEUE_REVIEW, 101);
        anki.card(12, 2, Anki.QUEUE_DAY_LEARNING, 102);
        anki.card(13, 2, Anki.QUEUE_REVIEW, 103);
        anki.card(14, 2, Anki.QUEUE_LEARNING, soon).left = 1;
        anki.card(15, 1, Anki.QUEUE_REVIEW, 100).question = "skip";
        anki.card(16, 3, Anki.QUEUE_REVIEW, 100);
        anki.card(17, 1, Anki.QUEUE_REVIEW, 101);
        anki.buried.add(17L);
        for (int index = 0; index < 9; index++) {
            anki.card(30 + index, 2, Anki.QUEUE_NEW, 50 - index);
        }
        JSONObject reply = sync.sync(request(1, 2), "kindle");
        assertEquals("later", reply.getString("ankiweb"));
        // The subdeck comes with its parent.
        assertEquals(1, reply.getJSONArray("decks").length());
        JSONObject deck = reply.getJSONArray("decks").getJSONObject(0);
        assertEquals("{\"images_not_readable\":1}", deck.getJSONObject("skipped").toString());
        List<String> days = new ArrayList<>();
        for (int index = 0; index < deck.getJSONArray("cards").length(); index++) {
            JSONObject card = deck.getJSONArray("cards").getJSONObject(index);
            days.add(card.getString("id") + "@" + card.getInt("day"));
        }
        // New cards by position: 38 has the lowest. Two a day; 30 and 31 are today's.
        assertEquals(List.of("10@0", "30@0", "31@0", "14@0", "11@1", "12@2", "38@1", "37@1", "36@2", "35@2"), days);
        JSONObject first = deck.getJSONArray("cards").getJSONObject(0);
        assertEquals("4", first.getString("base"));
        assertEquals(0, first.getLong("due_at"));
        assertEquals(soon, deck.getJSONArray("cards").getJSONObject(3).getLong("due_at"));
        assertEquals("<1m", first.getJSONArray("buttons").getJSONObject(0).getString("label"));
        assertEquals("", deck.getJSONArray("cards").getJSONObject(4)
                .getJSONArray("buttons").getJSONObject(0).getString("label"));
    }

    @Test
    public void rendersOnlyTheNewCardsItSends() throws Exception {
        for (int index = 0; index < 20_000; index++) {
            anki.card(1000 + index, 3, Anki.QUEUE_NEW, index);
        }
        JSONObject deck = sync.sync(request(3), "kindle").getJSONArray("decks").getJSONObject(0);
        assertEquals(6, deck.getJSONArray("cards").length());
        assertTrue("rendered " + anki.rendered, anki.rendered < 20);
    }

    @Test
    public void refusesWhatItCannotUse() throws Exception {
        JSONObject[] requests = {
                request(1).put("collection", "yours"), request().put("decks", new JSONArray(List.of("x"))),
                request().put("reviews", "all"),
        };
        String[] codes = {"other_profile", "bad_request", "bad_request"};
        for (int index = 0; index < requests.length; index++) {
            try {
                sync.sync(requests[index], "kindle");
                fail("not refused: " + requests[index]);
            } catch (Refusal refusal) {
                assertEquals(codes[index], refusal.code);
            }
        }
        // Lua writes an empty list as {} or [].
        assertEquals(0, sync.sync(request().put("reviews", new JSONObject()), "kindle").getJSONArray("results").length());
    }

    @Test
    public void listsDecksWithCards() throws Exception {
        anki.card(10, 2, Anki.QUEUE_NEW, 1);
        JSONObject reply = sync.decks();
        assertEquals("mine", reply.getString("collection"));
        assertEquals(2, reply.getJSONArray("decks").length());
        assertEquals("1", reply.getJSONArray("decks").getJSONObject(0).getString("id"));
        assertEquals(1, reply.getJSONArray("decks").getJSONObject(0).getInt("total"));
    }

    @Test
    public void theStudyDayEndsAtFour() {
        Calendar time = Calendar.getInstance();
        time.set(2026, Calendar.DECEMBER, 31, 3, 59, 0);
        time.set(Calendar.MILLISECOND, 0);
        assertEquals(60_000, Sync.dayEnd(time.getTimeInMillis()) - time.getTimeInMillis());
        time.add(Calendar.MINUTE, 1);
        Calendar end = Calendar.getInstance();
        end.setTimeInMillis(Sync.dayEnd(time.getTimeInMillis()));
        assertEquals(1, end.get(Calendar.DAY_OF_MONTH));
        assertEquals(4, end.get(Calendar.HOUR_OF_DAY));
    }

    // -- buttons ----------------------------------------------------------

    private int[] seconds(int type, int left, String fresh, String lapse) throws Exception {
        Anki.Card card = new Anki.Card();
        card.type = type;
        card.left = left;
        return Buttons.seconds(card, new JSONObject(
                "{\"new\":{\"delays\":" + fresh + "},\"lapse\":{\"delays\":" + lapse + "}}"));
    }

    @Test
    public void buttonTimesFollowTheLearningSteps() throws Exception {
        int day = Buttons.DAY;
        assertArrayEquals(new int[]{60, 330, 600, day}, seconds(0, 0, "[1,10]", "[10]"));
        assertArrayEquals(new int[]{60, 330, 600, day}, seconds(1, 2002, "[1,10]", "[10]"));
        assertArrayEquals(new int[]{60, 600, day, day}, seconds(1, 1001, "[1,10]", "[10]"));
        assertArrayEquals(new int[]{600, 900, day, day}, seconds(0, 0, "[10]", "[]"));
        assertArrayEquals(new int[]{600, day, day, day}, seconds(2, 0, "[1,10]", "[10]"));
        assertArrayEquals(new int[]{600, 900, day, day}, seconds(3, 1, "[1,10]", "[10]"));
        assertArrayEquals(new int[]{day, day, day, day}, seconds(2, 0, "[1,10]", "[]"));
        assertArrayEquals(new int[]{day, day, day, day}, seconds(0, 0, "[]", "[10]"));
    }
}
