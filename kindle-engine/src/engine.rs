//! Reviews in: the counterpart of engine.py in the add-on, on the same calls
//! of Anki's backend. A change to the rules there has to be made here, too;
//! tests/test_kindle_engine.py runs both on the same collection.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use anki::services::BackendCollectionService;
use anki_proto::cards::{Card, CardId, CardIds, UpdateCardsRequest};
use anki_proto::scheduler::bury_or_suspend_cards_request::Mode;
use anki_proto::scheduler::card_answer::Rating;
use anki_proto::scheduler::scheduling_state::{normal, Kind};
use anki_proto::scheduler::{BuryOrSuspendCardsRequest, CardAnswer, ExtendLimitsRequest, SchedulingState};
use serde_json::{json, Value};

use crate::calls::Anki;
use crate::fail::{Fail, Res};
use crate::ledger::{Change, Ledger};

pub const DAY: i64 = 86400;
const DEFAULT_DECK: i64 = 1;
const QUEUE_SIBLING_BURIED: i32 = -2;
const QUEUE_SUSPENDED: i32 = -1;
const QUEUE_NEW: i32 = 0;
const QUEUE_LEARNING: i32 = 1;
const QUEUE_REVIEW: i32 = 2;
const QUEUE_DAY_LEARNING: i32 = 3;
pub const FIRST_EPOCH_DUE: i64 = 1_000_000_000;

pub struct Engine {
    pub backend: Anki,
    pub ledger: Ledger,
    pub folder: PathBuf,
}

pub fn now() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |time| time.as_secs_f64())
}

/// A whole number, also as text: small JSON encoders lose long ones.
pub fn number(value: Option<&Value>) -> Option<i64> {
    match value? {
        Value::Number(number) => number.as_i64().or_else(|| number.as_f64().map(|float| float as i64)),
        Value::String(text) => text.trim().parse().ok(),
        _ => None,
    }
}

/// How long the learning step of a scheduling state lasts; 0 for none.
fn step_seconds(state: &SchedulingState) -> i64 {
    let Some(Kind::Normal(state)) = &state.kind else { return 0 };
    match &state.kind {
        Some(normal::Kind::Learning(learning)) => learning.scheduled_secs as i64,
        Some(normal::Kind::Relearning(state)) => {
            state.learning.as_ref().map_or(0, |learning| learning.scheduled_secs as i64)
        }
        _ => 0,
    }
}

impl Engine {
    pub fn open(folder: &Path) -> Res<Engine> {
        std::fs::create_dir_all(folder.join("media"))?;
        let ledger = Ledger::open(&folder.join("ledger.db"))?;
        if let Some(zone) = ledger.setting("zone")? {
            std::env::set_var("TZ", zone);
        }
        let engine = Engine {
            backend: Anki::new()?,
            ledger,
            folder: folder.to_path_buf(),
        };
        engine.open_collection()?;
        Ok(engine)
    }

    pub fn open_collection(&self) -> Res<()> {
        let path = |name: &str| self.folder.join(name).to_string_lossy().into_owned();
        self.backend.open_collection(anki_proto::collection::OpenCollectionRequest {
            collection_path: path("collection.anki2"),
            // Anki wants a folder for media; ours is fetched differently.
            media_folder_path: path("collection.media"),
            media_db_path: path("collection.media.db"),
        })?;
        self.use_owners_time_zone()
    }

    /// Most Kindles believe they are in Greenwich. When a study day ends is
    /// decided by the time zone the owner's other devices noted in the
    /// collection.
    pub fn use_owners_time_zone(&self) -> Res<()> {
        if self.is_empty()? {
            return Ok(());
        }
        // Minutes to the west. Missing where it was never anything but 0.
        let Some(west) = self.config("localOffset").and_then(|value| value.as_i64()) else { return Ok(()) };
        let (sign, minutes) = if west < 0 { ('-', -west) } else { ('+', west) };
        let zone = format!("KAT{sign}{:02}:{:02}", minutes / 60, minutes % 60);
        if std::env::var("TZ").ok().as_deref() != Some(&zone) {
            std::env::set_var("TZ", &zone);
            self.ledger.set("zone", Some(&zone))?;
            // The clock library looks at the time zone once a second.
            std::thread::sleep(std::time::Duration::from_millis(1100));
        }
        Ok(())
    }

    pub fn is_empty(&self) -> Res<bool> {
        Ok(self.scalar("select 1 from cards limit 1", vec![])?.is_none())
    }

    pub fn config(&self, name: &str) -> Option<Value> {
        let value = self.backend.get_config_json(anki_proto::generic::String { val: name.into() }).ok()?;
        serde_json::from_slice(&value.json).ok()
    }

    pub fn flag(&self, name: &str) -> bool {
        self.config(name).is_some_and(|value| value == json!(true) || value.as_i64().unwrap_or(0) != 0)
    }

    pub fn query(&self, sql: &str, args: Vec<Value>) -> Res<Vec<Vec<Value>>> {
        let request = json!({"kind": "query", "sql": sql, "args": args, "first_row_only": false});
        let reply = self.backend.run_db_command_bytes(request.to_string().as_bytes());
        let reply = reply.map_err(|error| Fail::new(500, "failed", String::from_utf8_lossy(&error)))?;
        Ok(serde_json::from_slice(&reply)?)
    }

    pub fn scalar(&self, sql: &str, args: Vec<Value>) -> Res<Option<i64>> {
        Ok(self.query(sql, args)?.first().and_then(|row| row.first()).and_then(Value::as_i64))
    }

    fn list(&self, sql: &str, args: Vec<Value>) -> Res<Vec<i64>> {
        Ok(self.query(sql, args)?.iter().filter_map(|row| row.first()?.as_i64()).collect())
    }

    pub fn card(&self, id: i64) -> Res<Option<Card>> {
        match self.backend.get_card(CardId { cid: id }) {
            Ok(card) => Ok(Some(card)),
            Err(fail) if fail.code == "not_found" => Ok(None),
            Err(fail) => Err(fail),
        }
    }

    fn update(&self, card: &Card) -> Res<()> {
        let _ = self.backend.update_cards(UpdateCardsRequest { cards: vec![card.clone()], skip_undo_entry: false })?;
        Ok(())
    }

    /// Today by Anki's count, and when it ends.
    pub fn today(&self) -> Res<(i64, i64)> {
        let timing = self.backend.sched_timing_today(Default::default())?;
        Ok((timing.days_elapsed as i64, timing.next_day_at))
    }

    pub fn deck_tree(&self) -> Res<anki_proto::decks::DeckTreeNode> {
        self.backend.deck_tree(anki_proto::decks::DeckTreeRequest { now: now() as i64 })
    }

    /// Whether the collection holds other cards than the ones the device got.
    /// Its reviews would all be "missing" and gone.
    pub fn foreign(&self, decks: &[i64], reviews: &[Value]) -> Res<bool> {
        if self.is_empty()? {
            return Ok(true);
        }
        let mut known = false;
        for deck in decks {
            if self.scalar("select 1 from decks where id = ?", vec![json!(deck)])?.is_some() {
                if *deck != DEFAULT_DECK {
                    return Ok(false);
                }
                known = true;
            }
        }
        let mut bases = vec![];
        for review in reviews {
            let card = number(review.get("card")).unwrap_or(0);
            if self.scalar("select 1 from cards where id = ?", vec![json!(card)])?.is_some() {
                return Ok(false);
            }
            bases.extend(number(review.get("base")).filter(|base| *base != 0));
        }
        // Every collection has the deck Default. A deleted card's reviews stay
        // in the history, so they tell whether it is the same collection.
        for base in &bases {
            if self.scalar("select 1 from revlog where id = ?", vec![json!(base)])?.is_some() {
                return Ok(!known);
            }
        }
        Ok(!known || !bases.is_empty())
    }

    /// Enter reviews, oldest first. The results are those of the protocol; a
    /// review Anki fails on gets none, and later ones of its card wait.
    pub fn apply_reviews(&mut self, reviews: &[Value]) -> Res<Vec<Value>> {
        let mut entries: Vec<&Value> = reviews.iter().filter(|entry| entry.is_object()).collect();
        entries.sort_by_key(|entry| number(entry.get("at")).unwrap_or(0));
        let mut undo_step = None;
        let mut results = vec![];
        let mut late: HashMap<i64, (i32, i32)> = HashMap::new();
        let mut failed = HashSet::new();
        if !entries.is_empty() {
            // On the first look of a day Anki brings back what was buried. Have
            // it do so now, not after today's reviews have buried cards.
            let _ = self.deck_tree()?;
            self.finish_started(&mut late)?;
        }
        for entry in entries {
            let uid = match entry.get("uid") {
                Some(Value::String(uid)) => uid.clone(),
                Some(Value::Number(uid)) => uid.to_string(),
                _ => String::new(),
            };
            let mut answer = |result: &str| results.push(json!({"uid": uid, "result": result}));
            if uid.is_empty() {
                answer("invalid");
                continue;
            }
            if let Some(before) = self.ledger.result(&uid)? {
                answer(if before == "applied" { "duplicate" } else { &before });
                continue;
            }
            let suspend = entry.get("action").and_then(Value::as_str) == Some("suspend");
            let rating = match number(entry.get("rating")) {
                Some(1) => Some(Rating::Again),
                Some(2) => Some(Rating::Hard),
                Some(3) => Some(Rating::Good),
                Some(4) => Some(Rating::Easy),
                _ => None,
            };
            let (Some(card), Some(at), true) =
                (number(entry.get("card")), number(entry.get("at")), suspend || rating.is_some())
            else {
                answer("invalid");
                continue;
            };
            if failed.contains(&card) {
                continue;
            }
            let base = number(entry.get("base")).unwrap_or(0);
            let took = number(entry.get("took")).unwrap_or(0).clamp(0, 600_000) as u32;
            let step = match undo_step {
                Some(step) => step,
                None => {
                    self.backend.add_custom_undo_entry(anki_proto::generic::String { val: "Kindle Anki".into() })?.val
                }
            };
            undo_step = Some(step);
            let outcome = match rating.filter(|_| !suspend) {
                None => self.suspend(card).map(|result| (result, None)),
                Some(rating) => self.apply_one(&uid, card, rating, base, at, took, &mut late),
            };
            match outcome {
                Ok((result, revlog)) => {
                    self.ledger.add(&uid, card, revlog, result, entry)?;
                    // Merged after every review: Anki keeps few undo steps.
                    let _ = self.backend.merge_undo_entries(anki_proto::generic::UInt32 { val: step });
                    answer(result);
                }
                Err(fail) => {
                    eprintln!("review of card {card} failed: {}", fail.message);
                    failed.insert(card);
                    undo_step = None;
                }
            }
        }
        self.give_back(late)?;
        Ok(results)
    }

    /// Anki counted late reviews against today's limits; they belong to their
    /// own day.
    fn give_back(&self, late: HashMap<i64, (i32, i32)>) -> Res<()> {
        for (deck_id, (new_delta, review_delta)) in late {
            self.backend.extend_limits(ExtendLimitsRequest { deck_id, new_delta, review_delta })?;
        }
        Ok(())
    }

    /// Put right what a crash left half done, before anyone else sees it.
    pub fn finish_interrupted(&mut self) -> Res<()> {
        if self.ledger.started()?.is_empty() {
            return Ok(());
        }
        let _ = self.deck_tree()?;
        let mut late = HashMap::new();
        self.finish_started(&mut late)?;
        self.give_back(late)
    }

    /// The server's collection took the place of ours: which of our reviews
    /// that were not sent yet does it lack?
    pub fn find_lost(&mut self) -> Res<()> {
        let mut lost = vec![];
        for (uid, card, revlog) in self.ledger.entered()? {
            let there = match revlog {
                Some(id) => {
                    self.scalar("select 1 from revlog where id = ? and cid = ?", vec![json!(id), json!(card)])?.is_some()
                }
                None => false,
            };
            if !there {
                lost.push(uid);
            }
        }
        self.ledger.replaced(&lost)
    }

    fn suspend(&self, card: i64) -> Res<&'static str> {
        if self.card(card)?.is_none() {
            return Ok("missing");
        }
        let _ = self.backend.bury_or_suspend_cards(BuryOrSuspendCardsRequest {
            card_ids: vec![card],
            note_ids: vec![],
            mode: Mode::Suspend as i32,
        })?;
        Ok("applied")
    }

    #[allow(clippy::too_many_arguments)]
    fn apply_one(
        &mut self, uid: &str, id: i64, rating: Rating, base: i64, answered_at: i64, took: u32,
        late: &mut HashMap<i64, (i32, i32)>,
    ) -> Res<(&'static str, Option<i64>)> {
        let Some(mut card) = self.card(id)? else { return Ok(("missing", None)) };
        // ease 0 marks manual rescheduling, which is not a review.
        let since =
            self.list("select id from revlog where cid = ? and id > ? and ease > 0", vec![json!(id), json!(base)])?;
        let ours = self.ledger.revlog_ids(id)?;
        if since.contains(&answered_at) && !ours.contains(&answered_at) {
            // Entered just before a crash, ahead of the ledger.
            return Ok(("duplicate", Some(answered_at)));
        }
        if since.iter().any(|review| !ours.contains(review)) {
            return Ok(("reviewed_elsewhere", None));
        }
        if card.queue == QUEUE_SUSPENDED {
            return Ok(("suspended", None));
        }
        let clock = now();
        let mut at = answered_at;
        // A wrong clock: not in the future, not before the last review.
        if at as f64 / 1000.0 > clock || at <= since.iter().copied().fold(base, i64::max) {
            at = (clock * 1000.0) as i64;
        }
        let (today, cutoff) = self.today()?;
        let late_days = (((cutoff - DAY) as f64 - at as f64 / 1000.0) / DAY as f64).ceil().max(0.0) as i64;
        // Anki schedules from today. For a review done on an earlier day, move
        // the card forward by that many days, answer it, and move it back, so
        // both the interval and the due date are those of the real day.
        let filtered = card.original_deck_id != 0;
        let shift = if filtered { 0 } else { late_days };
        let was_new = card.queue == QUEUE_NEW;
        let was_review = card.queue == QUEUE_REVIEW || card.queue == QUEUE_DAY_LEARNING;
        let home = if filtered { card.original_deck_id } else { card.deck_id };
        let mut change = Change {
            at,
            day: today - late_days,
            end: cutoff - late_days * DAY,
            shift,
            due: card.due,
            seen: card.last_review_time_secs,
            siblings: if late_days > 0 { self.siblings(&card, false)? } else { vec![] },
            late: (late_days > 0).then_some((home, was_new as i32, was_review as i32)),
            moved: card.due,
        };
        if shift > 0 && !was_new {
            if card.ctype != 0 && (card.due as i64) < FIRST_EPOCH_DUE {
                card.due += shift as i32;
            }
            // A card last answered in an older Anki does not carry the time,
            // and FSRS would count the days from its history up to today.
            let seen = change.seen.filter(|seen| *seen != 0)
                .unwrap_or_else(|| since.iter().copied().fold(base.max(0), i64::max) / 1000);
            if seen != 0 {
                card.last_review_time_secs = Some((clock as i64).min(seen + shift * DAY));
            }
        }
        if shift > 0 {
            // Anki saves the moved card, the answer and the correction one by
            // one. After a crash in between, this says what is left to do.
            change.moved = card.due;
            self.ledger.start(uid, id, &change)?;
        }
        // Always, even with nothing to move: it makes Anki drop the study queue
        // it has prepared.
        self.update(&card)?;
        let step = match self.answer(id, rating, at, took) {
            Ok(step) => step,
            Err(fail) => {
                if shift > 0 {
                    if let Some(mut card) = self.card(id)?.filter(|_| !was_new) {
                        card.due = change.due;
                        card.last_review_time_secs = change.seen;
                        self.update(&card)?;
                    }
                    self.ledger.forget(uid)?;
                }
                return Err(fail);
            }
        };
        let revlog = self.scalar("select max(id) from revlog where cid = ?", vec![json!(id)])?;
        self.date_back(id, &change, step, late)?;
        Ok(("applied", revlog))
    }

    /// Returns the seconds of the learning step the answer led to, else 0.
    fn answer(&self, card_id: i64, rating: Rating, at: i64, took: u32) -> Res<i64> {
        let states = self.backend.get_scheduling_states(CardId { cid: card_id })?;
        let new_state = match rating {
            Rating::Again => states.again,
            Rating::Hard => states.hard,
            Rating::Good => states.good,
            Rating::Easy => states.easy,
        };
        let step = new_state.as_ref().map_or(0, step_seconds);
        let _ = self.backend.answer_card(CardAnswer {
            card_id,
            current_state: states.current,
            new_state,
            rating: rating as i32,
            answered_at_millis: at,
            milliseconds_taken: took,
        })?;
        Ok(step)
    }

    /// Anki has counted from now; count from when the card was answered. Sets
    /// fixed dates, so that doing it twice does no harm.
    fn date_back(&self, id: i64, change: &Change, step: i64, late: &mut HashMap<i64, (i32, i32)>) -> Res<()> {
        let Some(mut card) = self.card(id)? else { return Ok(()) };
        let (mut queue, mut due) = (card.queue, card.due as i64);
        if (queue == QUEUE_LEARNING || queue == QUEUE_DAY_LEARNING) && step > 0 {
            // Whether a step ends on the same study day depends on the time of
            // the answer, too, not on that of the sync.
            let back = change.at as f64 / 1000.0 + step as f64;
            if back < change.end as f64 {
                (queue, due) = (QUEUE_LEARNING, back as i64);
            } else {
                let days = ((back - change.end as f64) / DAY as f64).floor() as i64;
                (queue, due) = (QUEUE_DAY_LEARNING, change.day + days + 1);
            }
        } else if queue == QUEUE_REVIEW && change.shift > 0 {
            due = change.day + card.interval as i64;
        }
        if (queue, due) != (card.queue, card.due as i64) {
            (card.queue, card.due) = (queue, due as i32);
            self.update(&card)?;
        }
        if !change.siblings.is_empty() {
            // Answering buried the note's other cards for today. That belonged
            // to the day of the review and has passed.
            let buried = self.siblings(&card, true)?;
            let cids: Vec<i64> = change.siblings.iter().copied().filter(|id| buried.contains(id)).collect();
            if !cids.is_empty() {
                let _ = self.backend.restore_buried_and_suspended_cards(CardIds { cids })?;
            }
        }
        if let Some((deck, new, review)) = change.late {
            let counts = late.entry(deck).or_default();
            counts.0 += new;
            counts.1 += review;
        }
        Ok(())
    }

    /// Late reviews that a crash interrupted.
    fn finish_started(&mut self, late: &mut HashMap<i64, (i32, i32)>) -> Res<()> {
        for (uid, id, change) in self.ledger.started()? {
            let last = self.query(
                "select id, ivl from revlog where cid = ? and ease > 0 order by id desc limit 1", vec![json!(id)],
            )?;
            let last = last.first().map(|row| (row[0].as_i64().unwrap_or(0), row[1].as_i64().unwrap_or(0)));
            if let Some(mut card) = self.card(id)? {
                if let Some((_, interval)) = last.filter(|(at, _)| *at == change.at) {
                    // Anki has the answer, dated from the day of the crash. The
                    // plugin sends the review again and it is known then.
                    let step = if interval < 0 { -interval } else { interval * DAY };
                    self.date_back(id, &change, step, late)?;
                } else if !last.is_some_and(|(at, _)| at > change.at) && card.due == change.moved {
                    card.due = change.due;
                    card.last_review_time_secs = change.seen;
                    self.update(&card)?;
                }
            }
            self.ledger.forget(&uid)?;
        }
        Ok(())
    }

    fn siblings(&self, card: &Card, buried: bool) -> Res<Vec<i64>> {
        let sign = if buried { "=" } else { "!=" };
        self.list(
            &format!("select id from cards where nid = ? and id != ? and queue {sign} ? order by id"),
            vec![json!(card.note_id), json!(card.id), json!(QUEUE_SIBLING_BURIED)],
        )
    }
}
