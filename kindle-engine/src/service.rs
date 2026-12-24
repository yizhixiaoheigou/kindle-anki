//! One sync, start to finish: fetch what other devices did, enter the Kindle's
//! reviews, send them on, hand out the decks. The counterpart of service.py.

use std::collections::{BTreeSet, HashMap};
use std::path::Path;

use anki::services::{BackendCollectionService, BackendSyncService};
use anki::sync::login::SyncAuth;
use anki_proto::sync::sync_collection_response::ChangesRequired;
use anki_proto::sync::{FullUploadOrDownloadRequest, SyncCollectionRequest, SyncLoginRequest};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::cards;
use crate::engine::{now, number, Engine};
use crate::fail::{Fail, Res};
use crate::media::Media;
use crate::whole::{self, Decks};

const MAX_CARDS_PER_REQUEST: usize = 200;
/// Seconds without a byte before a server counts as gone.
const PATIENCE: u32 = 60;

pub struct Service {
    engine: Engine,
    media: Media,
    code: String,
}

impl Service {
    pub fn open(folder: &Path) -> Res<Service> {
        let engine = Engine::open(folder)?;
        let media = Media::new(&engine)?;
        Ok(Service { engine, media, code: cards::code_version() })
    }

    fn auth(&self) -> Res<anki_proto::sync::SyncAuth> {
        let hkey = self.engine.ledger.setting("key")?.ok_or_else(|| Fail::new(401, "login_needed", "log in first"))?;
        let endpoint = match self.engine.ledger.setting("host")? {
            Some(host) => Some(host),
            None => self.engine.ledger.setting("server")?,
        };
        Ok(anki_proto::sync::SyncAuth { hkey, endpoint, io_timeout_secs: Some(PATIENCE) })
    }

    fn media_auth(&self) -> Res<SyncAuth> {
        Ok(self.auth()?.try_into()?)
    }

    fn collection_id(&self) -> Res<String> {
        let account = self.engine.ledger.setting("account")?.unwrap_or_default();
        Ok(hex::encode(Sha256::digest(account.as_bytes()))[..16].to_string())
    }

    /// Log in and fetch the collection. The password is not kept, only the key
    /// the server gives for it.
    pub fn login(&mut self, body: &Value) -> Res<Value> {
        let text = |name: &str| body[name].as_str().unwrap_or("").trim().to_string();
        let (user, server) = (text("user"), text("server"));
        let password = body["password"].as_str().unwrap_or("");
        if user.is_empty() || password.is_empty() {
            return Err(Fail::new(403, "login_failed", "name and password are needed"));
        }
        let server = (!server.is_empty()).then(|| {
            let server = if server.contains("://") { server } else { format!("http://{server}") };
            format!("{}/", server.trim_end_matches('/'))
        });
        let auth = self.engine.backend.sync_login(SyncLoginRequest {
            username: user.clone(),
            password: password.into(),
            endpoint: server.clone(),
        })?;
        let account = format!("{}|{}", server.as_deref().unwrap_or("ankiweb"), user.to_lowercase());
        let before = self.engine.ledger.setting("account")?;
        if before.is_some() && before.as_deref() != Some(account.as_str()) {
            self.forget_collection()?;
        }
        let ledger = &self.engine.ledger;
        ledger.set("account", Some(&account))?;
        ledger.set("server", server.as_deref())?;
        ledger.set("host", None)?;
        ledger.set("key", Some(&auth.hkey))?;
        self.sync_with_server()?;
        self.decks()
    }

    /// Another account's cards and reviews must not mix with this one's.
    fn forget_collection(&mut self) -> Res<()> {
        self.engine.backend.close_collection(anki_proto::collection::CloseCollectionRequest {
            downgrade_to_schema11: false,
        })?;
        for name in ["collection.anki2", "collection.anki2-wal", "collection.anki2-shm", "collection.media.db"] {
            let _ = std::fs::remove_file(self.engine.folder.join(name));
        }
        self.engine.ledger.db.execute_batch(
            "delete from reviews; delete from started; delete from unsent; delete from server_files;
             delete from pictures; delete from settings;",
        )?;
        self.engine.open_collection()
    }

    pub fn logout(&mut self) -> Res<Value> {
        self.forget_collection()?;
        Ok(json!({"ok": true}))
    }

    pub fn decks(&self) -> Res<Value> {
        let _ = self.auth()?;
        fn walk(node: &anki_proto::decks::DeckTreeNode, prefix: &str, result: &mut Vec<Value>) {
            for child in &node.children {
                let name = format!("{prefix}{}", child.name);
                if !child.filtered && child.total_including_children > 0 {
                    result.push(json!({
                        "id": child.deck_id.to_string(), "name": name, "new": child.new_count,
                        "learn": child.learn_count, "review": child.review_count,
                        "total": child.total_including_children,
                    }));
                }
                walk(child, &format!("{name}::"), result);
            }
        }
        let mut decks = vec![];
        walk(&self.engine.deck_tree()?, "", &mut decks);
        Ok(json!({"collection": self.collection_id()?, "decks": decks}))
    }

    /// Exchange changes with the sync server. Returns reviews that have to be
    /// entered again because the server's collection replaced ours.
    ///
    /// Our collection never replaces the server's: whatever happens on this
    /// Kindle, the owner's cards elsewhere are not overwritten.
    fn sync_with_server(&mut self) -> Res<Vec<Value>> {
        let reply = self.engine.backend.sync_collection(SyncCollectionRequest {
            auth: Some(self.auth()?),
            sync_media: false,
        })?;
        if let Some(host) = &reply.new_endpoint {
            self.engine.ledger.set("host", Some(host))?;
        }
        if !reply.server_message.is_empty() {
            eprintln!("server: {}", reply.server_message);
        }
        self.engine.ledger.set("server_files_usn", Some(&reply.server_media_usn.to_string()))?;
        match reply.required() {
            // Two empty collections count as equal.
            ChangesRequired::NoChanges if self.engine.is_empty()? => Err(empty()),
            ChangesRequired::NoChanges | ChangesRequired::NormalSync => {
                self.engine.ledger.all_sent()?;
                Ok(vec![])
            }
            ChangesRequired::FullUpload => Err(empty()),
            ChangesRequired::FullSync | ChangesRequired::FullDownload => {
                self.engine.backend.full_upload_or_download(FullUploadOrDownloadRequest {
                    auth: Some(self.auth()?),
                    upload: false,
                    server_usn: None,
                })?;
                self.engine.use_owners_time_zone()?;
                self.engine.ledger.replaced()
            }
        }
    }

    pub fn sync(&mut self, body: &Value) -> Res<Value> {
        let reviews = list(&body["reviews"])?;
        let wanted = ids(&body["decks"])?;
        self.same_account(body)?;
        let again = self.sync_with_server()?;
        if !reviews.is_empty() && !wanted.is_empty() && self.engine.foreign(&wanted, reviews)? {
            return Err(Fail::new(409, "other_profile", "the account has none of this device's decks and cards"));
        }
        let sent: BTreeSet<&str> = reviews.iter().filter_map(|review| review["uid"].as_str()).collect();
        let mut all = again;
        all.retain(|review| !review["uid"].as_str().is_some_and(|uid| sent.contains(uid)));
        all.extend(reviews.iter().cloned());
        let mut results = if all.is_empty() { vec![] } else { self.engine.apply_reviews(&all)? };
        let mut ankiweb = "ok";
        if results.iter().any(|item| item["result"] == "applied") {
            // Entered either way. If this fails, the next sync sends them on.
            if let Err(fail) = self.sync_with_server().map(|_| ()) {
                eprintln!("sending reviews on: {}: {}", fail.code, fail.message);
                ankiweb = "failed";
            }
        }
        results.retain(|item| item["uid"].as_str().is_none_or(|uid| uid.is_empty() || sent.contains(uid)));

        let decks = Decks::load(&self.engine)?;
        let chosen: Vec<i64> = wanted.iter().copied().filter(|id| decks.is_normal(*id)).collect();
        // A chosen parent already includes its subdecks.
        let covered: BTreeSet<i64> =
            chosen.iter().flat_map(|id| decks.family(*id).into_iter().filter(move |child| child != id)).collect();
        let stamp = self.engine.ledger.setting("server_files_usn")?.unwrap_or_default();
        let mut snapshots = vec![];
        for id in chosen.iter().filter(|id| !covered.contains(id)) {
            let mut snapshot = whole::snapshot(&self.engine, &decks, *id, &self.code)?;
            snapshot.insert("id".into(), json!(id.to_string()));
            snapshot.insert("name".into(), json!(decks.name(*id)));
            snapshot.insert("all".into(), json!(true));
            snapshot.insert("media".into(), json!(stamp));
            snapshots.push(snapshot);
        }
        Ok(json!({
            "collection": self.collection_id()?, "ankiweb": ankiweb, "results": results, "decks": snapshots,
            "now": now() as i64, "day_end": self.engine.today()?.1,
        }))
    }

    pub fn cards(&mut self, body: &Value) -> Res<Value> {
        let mut wanted = ids(&body["cards"])?;
        self.same_account(body)?;
        wanted.truncate(MAX_CARDS_PER_REQUEST);
        let rendered = cards::render(&self.engine, &wanted)?;
        // First to learn which pictures the cards name, then with their sizes.
        let mut pictures = HashMap::new();
        let (mut converted, mut names) = cards::convert(&rendered, &pictures)?;
        if !names.is_empty() {
            let auth = self.media_auth()?;
            let usn = self.engine.ledger.setting("server_files_usn")?.and_then(|text| text.parse().ok()).unwrap_or(0);
            self.media.refresh(&mut self.engine, &auth, usn)?;
            let all: Vec<String> = names.iter().cloned().collect();
            self.media.fetch(&mut self.engine, &auth, &all)?;
            for name in all {
                if let Some(picture) = self.media.known(&self.engine, &name)? {
                    pictures.insert(name, picture);
                }
            }
            (converted, names) = cards::convert(&rendered, &pictures)?;
            if !names.is_empty() {
                eprintln!("{} pictures are not on the server", names.len());
            }
        }
        Ok(json!({"cards": converted}))
    }

    pub fn picture(&self, name: &str) -> Res<Option<Vec<u8>>> {
        self.media.take(&self.engine, &self.media_auth()?, name)
    }

    fn same_account(&self, body: &Value) -> Res<()> {
        match body["collection"].as_str() {
            Some(id) if !id.is_empty() && id != self.collection_id()? => {
                Err(Fail::new(409, "other_profile", "another account is logged in"))
            }
            _ => Ok(()),
        }
    }
}

fn empty() -> Fail {
    Fail::new(409, "ankiweb_empty", "the account has no cards; sync Anki with it first")
}

/// An empty Lua table may arrive as {}.
fn list(value: &Value) -> Res<&[Value]> {
    match value {
        Value::Null => Ok(&[]),
        Value::Array(items) => Ok(items),
        Value::Object(map) if map.is_empty() => Ok(&[]),
        _ => Err(Fail::bad("reviews and decks must be lists")),
    }
}

fn ids(value: &Value) -> Res<Vec<i64>> {
    let mut result = vec![];
    for item in list(value)? {
        let id = number(Some(item)).ok_or_else(|| Fail::bad("ids must be numbers"))?;
        if !result.contains(&id) {
            result.push(id);
        }
    }
    Ok(result)
}
