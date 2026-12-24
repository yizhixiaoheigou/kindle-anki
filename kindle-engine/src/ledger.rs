//! What each review turned into, so that none is entered twice; the same
//! tables as the add-on's ledger, and one of its own.

use std::collections::HashSet;
use std::path::Path;

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::fail::Res;

pub struct Ledger {
    pub db: Connection,
}

/// A late review while it is being entered, to finish it after a crash.
#[derive(Clone, Serialize, Deserialize)]
pub struct Change {
    pub at: i64,
    /// The study day of the answer, by Anki's count, and when it ended.
    pub day: i64,
    pub end: i64,
    pub shift: i64,
    pub due: i32,
    pub seen: Option<i64>,
    pub siblings: Vec<i64>,
    pub late: Option<(i64, i32, i32)>,
    pub moved: i32,
}

impl Ledger {
    pub fn open(path: &Path) -> Res<Ledger> {
        let db = Connection::open(path)?;
        db.execute_batch(
            "create table if not exists reviews (uid text primary key, card integer, revlog integer, result text,
                at integer);
             create index if not exists by_card on reviews (card);
             create table if not exists started (uid text primary key, card integer, change text);
             -- Entered here, but the sync server does not have them yet. When its
             -- collection replaces ours, they have to be entered again.
             create table if not exists unsent (uid text primary key, review text);
             create table if not exists settings (name text primary key, value text);
             create table if not exists server_files (name text primary key, sha1 text);
             -- The files cards asked for, as they were then; no sha1: not there.
             create table if not exists asked (name text primary key, sha1 text);
             create table if not exists pictures (safe text primary key, name text, sha1 text,
                width integer, height integer);",
        )?;
        Ok(Ledger { db })
    }

    pub fn result(&self, uid: &str) -> Res<Option<String>> {
        Ok(self.db.query_row("select result from reviews where uid = ?", [uid], |row| row.get(0)).optional()?)
    }

    pub fn revlog_ids(&self, card: i64) -> Res<HashSet<i64>> {
        let mut query = self.db.prepare("select revlog from reviews where card = ? and revlog is not null")?;
        let ids = query.query_map([card], |row| row.get(0))?.collect::<Result<_, _>>()?;
        Ok(ids)
    }

    pub fn add(&mut self, uid: &str, card: i64, revlog: Option<i64>, result: &str, review: &Value) -> Res<()> {
        let change = self.db.transaction()?;
        change.execute(
            "insert or replace into reviews values (?, ?, ?, ?, strftime('%s', 'now'))",
            params![uid, card, revlog, result],
        )?;
        change.execute("delete from started where uid = ?", [uid])?;
        // Also one found in the collection after a crash.
        if result == "applied" || revlog.is_some() {
            change.execute("insert or replace into unsent values (?, ?)", params![uid, review.to_string()])?;
        } else {
            change.execute("delete from unsent where uid = ?", [uid])?;
        }
        Ok(change.commit()?)
    }

    pub fn start(&self, uid: &str, card: i64, change: &Change) -> Res<()> {
        self.db.execute(
            "insert or replace into started values (?, ?, ?)",
            params![uid, card, serde_json::to_string(change)?],
        )?;
        Ok(())
    }

    pub fn started(&self) -> Res<Vec<(String, i64, Change)>> {
        let mut query = self.db.prepare("select uid, card, change from started order by rowid")?;
        let rows = query.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get::<_, String>(2)?)))?;
        let mut result = vec![];
        for row in rows {
            let (uid, card, change) = row?;
            result.push((uid, card, serde_json::from_str(&change)?));
        }
        Ok(result)
    }

    pub fn forget(&self, uid: &str) -> Res<()> {
        self.db.execute("delete from started where uid = ?", [uid])?;
        Ok(())
    }

    /// The sync server has everything we entered. A review that still has to be
    /// entered again has no result and stays.
    pub fn all_sent(&self) -> Res<()> {
        self.db.execute("delete from unsent where uid in (select uid from reviews)", [])?;
        Ok(())
    }

    /// Reviews in our collection that the sync server does not have yet: their
    /// card and their number in Anki's history.
    pub fn entered(&self) -> Res<Vec<(String, i64, Option<i64>)>> {
        let mut query = self.db.prepare("select r.uid, r.card, r.revlog from unsent u join reviews r on r.uid = u.uid")?;
        let rows = query.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?.collect::<Result<_, _>>()?;
        Ok(rows)
    }

    pub fn has_unsent(&self) -> Res<bool> {
        Ok(self.db.query_row("select exists (select 1 from unsent)", [], |row| row.get(0))?)
    }

    /// Our copy was replaced by the server's, and these are not in it: they are
    /// to be entered anew, as if they had just come from the plugin.
    pub fn replaced(&mut self, lost: &[String]) -> Res<()> {
        let change = self.db.transaction()?;
        for uid in lost {
            change.execute("delete from reviews where uid = ?", [uid])?;
        }
        change.execute("delete from started", [])?;
        change.execute("delete from settings where name = 'replacing'", [])?;
        Ok(change.commit()?)
    }

    /// The reviews to be entered anew. They stay on this list until the sync
    /// server has them, whatever happens in between.
    pub fn waiting(&self) -> Res<Vec<Value>> {
        let mut query = self.db.prepare("select review from unsent where uid not in (select uid from reviews)")?;
        let rows = query.query_map([], |row| row.get::<_, String>(0))?.collect::<Result<Vec<_>, _>>()?;
        Ok(rows.iter().map(|text| serde_json::from_str(text)).collect::<Result<_, _>>()?)
    }

    /// All or none of these settings.
    pub fn set_all(&mut self, settings: &[(&str, Option<&str>)]) -> Res<()> {
        let change = self.db.transaction()?;
        for (name, value) in settings {
            change.execute("delete from settings where name = ?", [name])?;
            if let Some(value) = value {
                change.execute("insert into settings values (?, ?)", [name, value])?;
            }
        }
        Ok(change.commit()?)
    }

    pub fn setting(&self, name: &str) -> Res<Option<String>> {
        Ok(self.db.query_row("select value from settings where name = ?", [name], |row| row.get(0)).optional()?)
    }

    pub fn set(&self, name: &str, value: Option<&str>) -> Res<()> {
        match value {
            Some(value) => self.db.execute("insert or replace into settings values (?, ?)", [name, value])?,
            None => self.db.execute("delete from settings where name = ?", [name])?,
        };
        Ok(())
    }
}
