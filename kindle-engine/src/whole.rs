//! A whole deck's schedule: the counterpart of wholedeck.py in the add-on.
//! Only reads.

use std::collections::{BTreeMap, HashMap};

use anki_proto::cards::CardId;
use serde_json::{json, Map, Value};
use sha1::{Digest, Sha1};

use crate::engine::{Engine, FIRST_EPOCH_DUE};
use crate::fail::{Fail, Res};

const FIELDS: [&str; 15] = [
    "id", "v", "kind", "due", "ivl", "s", "d", "ease", "left", "lapses", "seen", "base", "note", "group", "held",
];

// Weights Anki uses while the owner has not optimised any: FSRS-6, 5 and 4.5.
const FSRS_6: [f64; 21] = [
    0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796, 1.4835, 0.0614, 0.2629,
    1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
];
const FSRS_5: [f64; 19] = [
    0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192, 1.01925, 1.9395, 0.11,
    0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621,
];
const FSRS_4: [f64; 17] = [
    0.4872, 1.4003, 3.7145, 13.8206, 5.1618, 1.2298, 0.8975, 0.031, 1.6474, 0.1367, 1.0461, 2.1072, 0.0793, 0.3246,
    1.587, 0.2272, 2.8755,
];

pub fn sha1_hex(bytes: &[u8]) -> String {
    hex::encode(Sha1::digest(bytes))
}

/// The 21 weights of FSRS-6; older sets are carried over as Anki does.
fn weights(config: &Value) -> Vec<f64> {
    let keys = ["fsrsParams6", "fsrsParams5", "fsrsWeights"];
    let numbers = |value: &Value| -> Vec<f64> {
        value.as_array().map(|list| list.iter().filter_map(Value::as_f64).collect()).unwrap_or_default()
    };
    let mut chosen = keys.iter().map(|key| numbers(&config[*key])).find(|list| !list.is_empty()).unwrap_or_else(|| {
        if config.get("fsrsParams6").is_some() {
            FSRS_6.to_vec()
        } else if config.get("fsrsParams5").is_some() {
            FSRS_5.to_vec()
        } else {
            FSRS_4.to_vec()
        }
    });
    if chosen.len() == 17 {
        chosen[4] += 2.0 * chosen[5];
        chosen[5] = (3.0 * chosen[5] + 1.0).ln() / 3.0;
        chosen[6] += 0.5;
        chosen.extend([0.0, 0.0]);
    }
    if chosen.len() == 19 {
        chosen.extend([0.0, 0.5]);
    }
    if chosen.len() == 21 { chosen } else { FSRS_6.to_vec() }
}

fn whole_number(value: &Value) -> i64 {
    value.as_i64().or_else(|| value.as_f64().map(|float| float as i64)).unwrap_or(0)
}

/// The deck's daily limit, and the one for today only if it has one.
fn limit(deck: &Value, config: &Value, kind: &str, today: i64) -> (i64, i64) {
    let own = &deck[format!("{kind}Limit")];
    let usual = if own.is_null() {
        whole_number(&config[if kind == "new" { "new" } else { "rev" }]["perDay"])
    } else {
        whole_number(own)
    };
    let special = &deck[format!("{kind}LimitToday")];
    if special["today"].as_i64() == Some(today) {
        return (usual, special.get("limit").map_or(usual, whole_number));
    }
    (usual, usual)
}

pub struct Decks {
    by_id: BTreeMap<i64, Value>,
    configs: HashMap<i64, Value>,
}

impl Decks {
    pub fn load(engine: &Engine) -> Res<Decks> {
        let decks: Map<String, Value> = serde_json::from_slice(&engine.backend.get_all_decks_legacy(Default::default())?.json)?;
        let configs: Vec<Value> = serde_json::from_slice(&engine.backend.all_deck_config_legacy(Default::default())?.json)?;
        Ok(Decks {
            by_id: decks.into_iter().map(|(_, deck)| (whole_number(&deck["id"]), deck)).collect(),
            configs: configs.into_iter().map(|config| (whole_number(&config["id"]), config)).collect(),
        })
    }

    pub fn name(&self, id: i64) -> &str {
        self.by_id.get(&id).and_then(|deck| deck["name"].as_str()).unwrap_or("")
    }

    pub fn is_normal(&self, id: i64) -> bool {
        self.by_id.get(&id).is_some_and(|deck| whole_number(&deck["dyn"]) == 0)
    }

    /// The deck and those below it, in the order of their names.
    pub fn family(&self, id: i64) -> Vec<i64> {
        let below = format!("{}::", self.name(id));
        let mut ids: Vec<i64> = self.by_id.keys().copied()
            .filter(|other| *other == id || self.name(*other).starts_with(&below) && self.is_normal(*other))
            .collect();
        ids.sort_by(|left, right| (self.name(*left), left).cmp(&(self.name(*right), right)));
        ids
    }

    /// The decks above, from the top.
    fn parents(&self, id: i64) -> Vec<i64> {
        let name = self.name(id);
        let mut ids: Vec<i64> = self.by_id.keys().copied()
            .filter(|other| name.starts_with(&format!("{}::", self.name(*other))))
            .collect();
        ids.sort_by_key(|other| self.name(*other).len());
        ids
    }

    fn config(&self, id: i64) -> Res<&Value> {
        let chosen = self.by_id.get(&id).map_or(1, |deck| whole_number(&deck["conf"]));
        self.configs.get(&chosen).or_else(|| self.configs.get(&1))
            .ok_or_else(|| Fail::new(500, "failed", "the collection has no deck options"))
    }
}

fn options(engine: &Engine, decks: &Decks, id: i64, today: i64) -> Res<Map<String, Value>> {
    let (deck, config) = (&decks.by_id[&id], decks.config(id)?);
    let (new, review, lapse) = (&config["new"], &config["rev"], &config["lapse"]);
    let (new_limit, new_today) = limit(deck, config, "new", today);
    let (review_limit, review_today) = limit(deck, config, "review", today);
    let done = |key: &str| if whole_number(&deck[key][0]) == today { whole_number(&deck[key][1]) } else { 0 };
    let weights = weights(config);
    let own = |value: &Value| value["desiredRetention"].as_f64().filter(|share| *share != 0.0);
    let retention = own(deck).or_else(|| own(config)).unwrap_or(0.9);
    let steps = |delays: &Value| -> Vec<i64> {
        let list = delays.as_array().map(Vec::as_slice).unwrap_or_default();
        list.iter().map(|step| ((step.as_f64().unwrap_or(0.0) * 60.0).round_ties_even() as i64).max(1)).collect()
    };
    let value = json!({
        "fsrs": engine.flag("fsrs"),
        "retention": if retention > 1.0 { retention / 100.0 } else { retention },
        "short_term": weights[17] > 0.0 && weights[18] > 0.0,
        "w": weights,
        "short_with_steps": engine.flag("fsrsShortTermWithStepsEnabled"),
        // Rules of Anki since 26.08; this program has one version of it inside.
        "hard_weakens": false,
        "keeps_interval": true,
        "learn": steps(&new["delays"]),
        "relearn": steps(&lapse["delays"]),
        "graduate": whole_number(&new["ints"][0]),
        "easy_days": whole_number(&new["ints"][1]),
        "ease": new["initialFactor"].as_f64().unwrap_or(2500.0) / 1000.0,
        "hard": review.get("hardFactor").cloned().unwrap_or(json!(1.2)),
        "easy": review["ease4"],
        "factor": review["ivlFct"],
        "max": whole_number(&review["maxIvl"]),
        "lapse": lapse["mult"],
        "min_lapse": whole_number(&lapse["minInt"]),
        "leech": whole_number(&lapse["leechFails"]),
        "leech_suspends": whole_number(&lapse["leechAction"]) == 0,
        "new_limit": new_limit,
        "new_limit_today": new_today,
        "new_done": done("newToday"),
        "review_limit": review_limit,
        "review_limit_today": review_today,
        "review_done": done("revToday"),
        "bury_new": new["bury"] == json!(true),
        "bury_review": review["bury"] == json!(true),
        "bury_learning": config["buryInterdayLearning"] == json!(true),
    });
    match value {
        Value::Object(map) => Ok(map),
        _ => unreachable!(),
    }
}

struct Row {
    id: i64,
    note: i64,
    deck: i64,
    ord: i64,
    kind: i64,
    queue: i64,
    due: i64,
    interval: i64,
    factor: i64,
    lapses: i64,
    left: i64,
    data: Value,
    modified: i64,
    model: i64,
}

pub fn snapshot(engine: &Engine, decks: &Decks, deck: i64, code: &str) -> Res<Map<String, Value>> {
    let (today, _) = engine.today()?;
    let mut members = decks.family(deck);
    let own = members.len();
    if engine.flag("applyAllParentLimits") {
        // The decks above have no cards here, but their limits hold too.
        members.extend(decks.parents(deck));
    }
    let places: HashMap<i64, usize> = members.iter().enumerate().map(|(place, id)| (*id, place)).collect();
    let mut groups = vec![];
    for (place, id) in members.iter().enumerate() {
        let parent = decks.parents(*id).iter().rev().find_map(|up| places.get(up)).map_or(-1, |place| *place as i64);
        let mut group = options(engine, decks, *id, today)?;
        group.insert("parent".into(), json!(parent));
        // A deck above can limit several decks the device has.
        group.insert("deck".into(), json!(id.to_string()));
        group.insert("above".into(), json!(place >= own));
        groups.push(group);
    }

    let marks = members[..own].iter().map(i64::to_string).collect::<Vec<_>>().join(",");
    let last: HashMap<i64, i64> = engine.query(
        &format!("select cid, max(id) from revlog where cid in (select id from cards where did in ({marks})) group by cid"),
        vec![],
    )?.iter().map(|row| (whole_number(&row[0]), whole_number(&row[1]))).collect();
    let changed: HashMap<i64, i64> = engine.query("select id, mtime_secs from notetypes", vec![])?
        .iter().map(|row| (whole_number(&row[0]), whole_number(&row[1]))).collect();
    let mut rows: Vec<Row> = engine.query(
        &format!(
            "select c.id, c.nid, c.did, c.ord, c.type, c.queue, c.due, c.ivl, c.factor, c.lapses, c.left,
             cast(c.data as text), n.mod, n.mid from cards c join notes n on n.id = c.nid
             where c.did in ({marks}) and c.queue != -1"
        ),
        vec![],
    )?.iter().map(|row| {
        let at = |column: usize| whole_number(&row[column]);
        Row {
            id: at(0), note: at(1), deck: at(2), ord: at(3), kind: at(4), queue: at(5), due: at(6), interval: at(7),
            factor: at(8), lapses: at(9), left: at(10),
            data: row[11].as_str().and_then(|text| serde_json::from_str(text).ok()).unwrap_or(Value::Null),
            modified: at(12), model: at(13),
        }
    }).collect();

    // Studied cards by id, then new ones in the order the deck's options ask for.
    let top = decks.config(deck)?;
    let gather = whole_number(&top["newGatherPriority"]);
    let shuffled = |number: i64| sha1_hex(number.to_string().as_bytes());
    rows.sort_by_cached_key(|row| {
        let place = places[&row.deck] as i64;
        if row.kind != 0 {
            return (0, row.id, String::new(), 0, 0);
        }
        let (first, text, second) = match gather {
            1 => (0, String::new(), row.due),
            2 => (0, String::new(), -row.due),
            3 => (0, shuffled(row.note), 0),
            5 => return (1, 0, shuffled(row.id), 0, 0),
            4 => (place, shuffled(row.note), 0),
            _ => (place, String::new(), row.due),
        };
        (1, first, text, second, row.ord)
    });

    let fsrs = engine.flag("fsrs");
    let mut notes: HashMap<i64, usize> = HashMap::new();
    let mut cards = vec![];
    for row in &rows {
        let base = last.get(&row.id).copied().unwrap_or(0);
        let due = match row.kind {
            0 => 0,
            _ if row.due < FIRST_EPOCH_DUE => row.due - today,
            _ => row.due,
        };
        let known = |key: &str| row.data[key].as_f64().filter(|value| *value != 0.0);
        let mut memory = (known("s"), known("d"));
        if fsrs && row.kind != 0 && memory.0.is_none() {
            let state = engine.backend.compute_memory_state(CardId { cid: row.id })?.state;
            if let Some(state) = state.filter(|state| state.stability != 0.0) {
                memory = (Some(state.stability as f64), Some(state.difficulty as f64));
            }
        }
        // The part after "-" is that of our own code: a device may go on using
        // such a text until it has the new one.
        let modified = changed.get(&row.model).map_or("None".into(), i64::to_string);
        let version = sha1_hex(format!("{}|{}|{}|{}", row.modified, row.model, modified, row.ord).as_bytes());
        let next = notes.len();
        let seen = row.data["lrt"].as_i64().filter(|time| *time != 0).unwrap_or(base / 1000);
        cards.push(json!([
            row.id.to_string(), format!("{}-{}", &version[..10], &code[..6]), row.kind, due, row.interval,
            memory.0.unwrap_or(0.0), memory.1.unwrap_or(0.0), row.factor as f64 / 1000.0, row.left % 1000, row.lapses,
            seen, base.to_string(), notes.entry(row.note).or_insert(next), places[&row.deck],
            (row.queue < -1) as i64,
        ]));
    }
    let result = json!({
        "fields": FIELDS,
        "cards": cards,
        "groups": groups,
        "new_ignores_reviews": engine.flag("newCardsIgnoreReviewLimit"),
        "learn_ahead": engine.config("collapseTime").map_or(1200, |value| whole_number(&value)),
        "new_mix": whole_number(&top["newMix"]),
    });
    match result {
        Value::Object(map) => Ok(map),
        _ => unreachable!(),
    }
}
