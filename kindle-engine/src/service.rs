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
const PROTOCOL: i64 = 1;
/// How often a sync enters reviews anew because the collection was replaced.
const MAX_ROUNDS: usize = 3;

pub struct Service {
    engine: Engine,
    media: Media,
    code: String,
}

impl Service {
    pub fn open(folder: &Path) -> Res<Service> {
        let engine = Engine::open(folder)?;
        let media = Media::new(&engine)?;
        let mut service = Service { engine, media, code: cards::code_version() };
        if service.engine.ledger.setting("trying")?.is_some() {
            // Ended in the middle of a first login: nobody knows of it.
            service.forget_collection()?;
        }
        Ok(service)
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
        // AnkiWeb's names are email addresses. On a server of one's own, "me"
        // and "Me" can be two people.
        let account = match &server {
            Some(server) => format!("{server}|{user}"),
            None => format!("ankiweb|{}", user.to_lowercase()),
        };
        let other = self.engine.ledger.setting("account")?.as_deref() != Some(account.as_str());
        if other {
            if self.engine.ledger.has_unsent()? {
                return Err(Fail::new(409, "unsent_reviews", "reviews of the account before were not sent yet"));
            }
            self.forget_collection()?;
        }
        self.engine.ledger.set_all(&[
            ("account", Some(&account)),
            ("server", server.as_deref()),
            ("host", None),
            ("key", Some(&auth.hkey)),
            ("trying", other.then_some("1")),
        ])?;
        let decks = self.sync_with_server().and_then(|()| self.decks());
        if other {
            match &decks {
                Ok(_) => self.engine.ledger.set("trying", None)?,
                // No login may stay that the plugin does not know of.
                Err(_) => self.forget_collection()?,
            }
        }
        decks
    }

    /// Another account's cards and reviews must not mix with this one's.
    fn forget_collection(&mut self) -> Res<()> {
        self.engine.backend.close_collection(anki_proto::collection::CloseCollectionRequest {
            downgrade_to_schema11: false,
        })?;
        for name in ["collection.anki2", "collection.anki2-wal", "collection.anki2-shm", "collection.media.db"] {
            let _ = std::fs::remove_file(self.engine.folder.join(name));
        }
        if self.engine.folder.join("collection.anki2").exists() {
            self.engine.open_collection()?;
            return Err(Fail::new(500, "failed", "the old collection cannot be removed"));
        }
        self.engine.ledger.db.execute_batch(
            "delete from reviews; delete from started; delete from unsent; delete from server_files;
             delete from pictures; delete from asked; delete from settings;",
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

    /// Exchange changes with the sync server. Where its collection replaced ours,
    /// reviews may have to be entered again: `ledger.waiting()`.
    ///
    /// Our collection never replaces the server's: whatever happens on this
    /// Kindle, the owner's cards elsewhere are not overwritten.
    fn sync_with_server(&mut self) -> Res<()> {
        if self.engine.ledger.setting("replacing")?.is_some() {
            // Ended while the collection was being replaced: was it?
            self.engine.find_lost()?;
        }
        self.engine.finish_interrupted()?;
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
            ChangesRequired::NoChanges | ChangesRequired::NormalSync => self.engine.ledger.all_sent(),
            ChangesRequired::FullUpload => Err(empty()),
            ChangesRequired::FullSync | ChangesRequired::FullDownload => {
                self.engine.ledger.set("replacing", Some("1"))?;
                self.engine.backend.full_upload_or_download(FullUploadOrDownloadRequest {
                    auth: Some(self.auth()?),
                    upload: false,
                    server_usn: None,
                })?;
                self.engine.use_owners_time_zone()?;
                self.engine.find_lost()?;
                // What was found came from the server.
                self.engine.ledger.all_sent()
            }
        }
    }

    pub fn sync(&mut self, body: &Value) -> Res<Value> {
        if number(Some(&body["protocol"])) != Some(PROTOCOL) {
            return Err(Fail::new(400, "protocol", "update Kindle Anki and kindle-anki-engine to the same version"));
        }
        let reviews = list(&body["reviews"])?;
        let wanted = ids(&body["decks"])?;
        self.same_account(body)?;
        self.sync_with_server()?;
        if !reviews.is_empty() && !wanted.is_empty() && self.engine.foreign(&wanted, reviews)? {
            return Err(Fail::new(409, "other_profile", "the account has none of this device's decks and cards"));
        }
        let sent: BTreeSet<&str> = reviews.iter().filter_map(|review| review["uid"].as_str()).collect();
        let mut all = self.engine.ledger.waiting()?;
        all.retain(|review| !review["uid"].as_str().is_some_and(|uid| sent.contains(uid)));
        all.extend(reviews.iter().cloned());
        let mut results = if all.is_empty() { vec![] } else { self.engine.apply_reviews(&all)? };
        for _ in 0..MAX_ROUNDS {
            if self.engine.ledger.entered()?.is_empty() {
                break;
            }
            // Entered either way. If this fails, the next sync sends them on.
            if let Err(fail) = self.sync_with_server() {
                eprintln!("sending reviews on: {}: {}", fail.code, fail.message);
                break;
            }
            // Another device may have replaced the collection just now.
            let again = self.engine.ledger.waiting()?;
            if again.is_empty() {
                break;
            }
            results.retain(|item| !again.iter().any(|review| review["uid"] == item["uid"]));
            results.extend(self.engine.apply_reviews(&again)?);
        }
        let ankiweb = if self.engine.ledger.has_unsent()? { "failed" } else { "ok" };
        results.retain(|item| item["uid"].as_str().is_none_or(|uid| uid.is_empty() || sent.contains(uid)));

        let decks = Decks::load(&self.engine)?;
        let chosen: Vec<i64> = wanted.iter().copied().filter(|id| decks.is_normal(*id)).collect();
        // A chosen parent already includes its subdecks.
        let covered: BTreeSet<i64> =
            chosen.iter().flat_map(|id| decks.family(*id).into_iter().filter(move |child| child != id)).collect();
        let stamp = self.pictures_stamp()?;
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

    /// Changes when a picture that a card asked for is another one now, so that
    /// the plugin asks for such cards again. New files elsewhere do not count.
    fn pictures_stamp(&mut self) -> Res<String> {
        if self.media.any_asked(&self.engine)? {
            let looked = self.media_auth().and_then(|auth| {
                let usn = self.engine.ledger.setting("server_files_usn")?.and_then(|text| text.parse().ok()).unwrap_or(0);
                self.media.refresh(&mut self.engine, &auth, usn)?;
                self.media.compare(&self.engine)
            });
            if let Err(fail) = looked {
                // The reviews are through; pictures can wait for the next sync.
                eprintln!("looking for new pictures: {}: {}", fail.code, fail.message);
            }
        }
        Ok(self.engine.ledger.setting("pictures_changed")?.unwrap_or_else(|| "0".into()))
    }

    pub fn cards(&mut self, body: &Value) -> Res<Value> {
        let mut wanted = ids(&body["cards"])?;
        self.same_account(body)?;
        wanted.truncate(MAX_CARDS_PER_REQUEST);
        let rendered = cards::render(&self.engine, &wanted)?;
        let converted = cards::convert(&rendered, |names| {
            let auth = self.media_auth()?;
            let usn = self.engine.ledger.setting("server_files_usn")?.and_then(|text| text.parse().ok()).unwrap_or(0);
            self.media.refresh(&mut self.engine, &auth, usn)?;
            self.media.fetch(&mut self.engine, &auth, &names)?;
            self.media.remember(&self.engine, &names)?;
            let mut pictures = HashMap::new();
            for name in names {
                if let Some(picture) = self.media.known(&self.engine, &name)? {
                    pictures.insert(name, picture);
                }
            }
            Ok(pictures)
        })?;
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
