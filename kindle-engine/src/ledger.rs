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

    /// The sync server has everything we entered.
    pub fn all_sent(&self) -> Res<()> {
        self.db.execute("delete from unsent", [])?;
        Ok(())
    }

    /// Our copy was replaced by the server's: what it did not have yet is
    /// entered anew, as if it had just come from the plugin.
    pub fn replaced(&mut self) -> Res<Vec<Value>> {
        let change = self.db.transaction()?;
        let reviews = {
            let mut query = change.prepare("select review from unsent")?;
            let rows = query.query_map([], |row| row.get::<_, String>(0))?.collect::<Result<Vec<_>, _>>()?;
            rows.iter().map(|text| serde_json::from_str(text)).collect::<Result<_, _>>()?
        };
        change.execute("delete from reviews where uid in (select uid from unsent)", [])?;
        change.execute("delete from started", [])?;
        change.commit()?;
        Ok(reviews)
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
