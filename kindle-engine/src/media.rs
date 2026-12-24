//! Pictures, fetched one by one for the cards that show them. Anki's own media
//! sync would bring every sound and picture of the collection, which can be
//! gigabytes. Nothing is ever sent.

use std::collections::HashMap;
use std::io::{Cursor, Read};
use std::path::PathBuf;

use anki::sync::http_client::HttpSyncClient;
use anki::sync::login::SyncAuth;
use anki::sync::media::changes::MediaChangesRequest;
use anki::sync::media::download::DownloadFilesRequest;
use anki::sync::media::protocol::MediaSyncProtocol;
use anki::sync::request::IntoSyncRequest;
use image::{DynamicImage, ImageFormat};
use rusqlite::{params, OptionalExtension};
use tokio::runtime::Runtime;

use crate::engine::{now, Engine};
use crate::fail::{Fail, Res};
use crate::whole::sha1_hex;

const FILES_PER_REQUEST: usize = 25;
/// More than any Kindle shows; larger ones only cost memory there.
const LONGEST_SIDE: u32 = 1200;
const MAX_PIXELS: u64 = 40_000_000;

#[derive(Clone)]
pub struct Picture {
    pub name: String,
    pub width: u32,
    pub height: u32,
}

pub struct Media {
    folder: PathBuf,
    runtime: Runtime,
}

impl Media {
    pub fn new(engine: &Engine) -> Res<Media> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        Ok(Media { folder: engine.folder.join("media"), runtime })
    }

    fn client(&self, auth: &SyncAuth) -> HttpSyncClient {
        HttpSyncClient::new(auth.clone(), reqwest::Client::new())
    }

    /// Learn which files the server has now.
    pub fn refresh(&self, engine: &mut Engine, auth: &SyncAuth, server_usn: i32) -> Res<()> {
        let mut last = engine.ledger.setting("files_usn")?.and_then(|text| text.parse().ok()).unwrap_or(0);
        if server_usn < last {
            // The media was reset.
            engine.ledger.db.execute("delete from server_files", [])?;
            last = 0;
        }
        let client = self.client(auth);
        while last < server_usn {
            let request = MediaChangesRequest { last_usn: anki::types::Usn(last) }.try_into_sync_request();
            let request = request.map_err(|error| Fail::new(500, "failed", format!("{error:?}")))?;
            let reply = self.runtime.block_on(client.media_changes(request))
                .map_err(anki::error::AnkiError::from)?;
            let changes = reply.json_result()?;
            let Some(newest) = changes.last().map(|change| change.usn.0) else { break };
            let save = engine.ledger.db.transaction()?;
            for change in changes {
                if change.sha1.is_empty() {
                    save.execute("delete from server_files where name = ?", [change.fname])?;
                } else {
                    save.execute("insert or replace into server_files values (?, ?)", [change.fname, change.sha1])?;
                }
            }
            save.execute("insert or replace into settings values ('files_usn', ?)", [newest.to_string()])?;
            save.commit()?;
            last = newest;
        }
        Ok(())
    }

    /// The picture a card names, if it was fetched before.
    pub fn known(&self, engine: &Engine, name: &str) -> Res<Option<Picture>> {
        Ok(engine.ledger.db.query_row(
            "select p.safe, p.width, p.height from pictures p join server_files f on f.name = p.name
             and f.sha1 = p.sha1 where p.name = ? and p.width > 0",
            [name],
            |row| Ok(Picture { name: row.get(0)?, width: row.get(1)?, height: row.get(2)? }),
        ).optional()?)
    }

    pub fn any_asked(&self, engine: &Engine) -> Res<bool> {
        Ok(engine.ledger.db.query_row("select exists (select 1 from asked)", [], |row| row.get(0))?)
    }

    /// Note which version of these files a card is about to show.
    pub fn remember(&self, engine: &Engine, names: &[String]) -> Res<()> {
        self.compare(engine)?;
        for name in names {
            engine.ledger.db.execute(
                "insert or replace into asked values (?1, coalesce((select sha1 from server_files where name = ?1), ''))",
                [name],
            )?;
        }
        Ok(())
    }

    /// Whether files that cards asked for were replaced, added or deleted since.
    pub fn compare(&self, engine: &Engine) -> Res<()> {
        let changed = engine.ledger.db.execute(
            "update asked set sha1 = coalesce((select sha1 from server_files f where f.name = asked.name), '')
             where sha1 != coalesce((select sha1 from server_files f where f.name = asked.name), '')",
            [],
        )?;
        if changed > 0 {
            engine.ledger.set("pictures_changed", Some(&((now() * 1000.0) as i64).to_string()))?;
        }
        Ok(())
    }

    /// Fetch those of these files that the server has and we never looked at.
    pub fn fetch(&self, engine: &mut Engine, auth: &SyncAuth, names: &[String]) -> Res<()> {
        let mut wanted = vec![];
        for name in names {
            let sha1: Option<String> = engine.ledger.db.query_row(
                "select f.sha1 from server_files f left join pictures p on p.name = f.name and p.sha1 = f.sha1
                 where f.name = ? and p.name is null", [name], |row| row.get(0),
            ).optional()?;
            if let Some(sha1) = sha1.filter(|_| looks_like_picture(name)) {
                wanted.push((name.clone(), sha1));
            }
        }
        for batch in wanted.chunks(FILES_PER_REQUEST) {
            let mut left: Vec<(String, String)> = batch.to_vec();
            while !left.is_empty() {
                let files = self.download(auth, left.iter().map(|(name, _)| name.clone()).collect())?;
                if files.is_empty() {
                    break;
                }
                for (name, bytes) in &files {
                    let Some(position) = left.iter().position(|(wanted, _)| wanted == name) else { continue };
                    let (name, sha1) = left.remove(position);
                    self.keep(engine, &name, &sha1, bytes)?;
                }
                if !files.keys().any(|name| batch.iter().any(|(wanted, _)| wanted == name)) {
                    break;
                }
            }
        }
        Ok(())
    }

    fn download(&self, auth: &SyncAuth, files: Vec<String>) -> Res<HashMap<String, Vec<u8>>> {
        let request = DownloadFilesRequest { files }.try_into_sync_request();
        let request = request.map_err(|error| Fail::new(500, "failed", format!("{error:?}")))?;
        let reply = self.runtime.block_on(self.client(auth).download_files(request))
            .map_err(anki::error::AnkiError::from)?;
        let mut archive = zip::ZipArchive::new(Cursor::new(reply.data))?;
        let names: HashMap<String, String> = serde_json::from_reader(archive.by_name("_meta")?)?;
        let mut result = HashMap::new();
        for (inside, name) in names {
            let mut bytes = vec![];
            archive.by_name(&inside)?.read_to_end(&mut bytes)?;
            result.insert(name, bytes);
        }
        Ok(result)
    }

    /// Store a picture as the Kindle gets it. One that cannot be read is noted
    /// with no size, so that it is not fetched again and again.
    fn keep(&self, engine: &Engine, name: &str, sha1: &str, bytes: &[u8]) -> Res<()> {
        let (safe, width, height) = match shrunk(bytes) {
            Some((data, extension, width, height)) => {
                let safe = format!("{}.{extension}", &sha1_hex(format!("{name}|{sha1}").as_bytes())[..20]);
                std::fs::write(self.folder.join(&safe), data)?;
                (safe, width, height)
            }
            None => (format!("none-{}", sha1_hex(name.as_bytes())), 0, 0),
        };
        engine.ledger.db.execute("delete from pictures where name = ?", [name])?;
        engine.ledger.db.execute(
            "insert or replace into pictures values (?, ?, ?, ?, ?)", params![safe, name, sha1, width, height],
        )?;
        Ok(())
    }

    /// The bytes of a picture named in a card. The plugin keeps its own copy,
    /// so ours goes; if it is asked for once more, it is fetched once more.
    pub fn take(&self, engine: &Engine, auth: &SyncAuth, safe: &str) -> Res<Option<Vec<u8>>> {
        let row: Option<(String, String)> = engine.ledger.db.query_row(
            "select name, sha1 from pictures where safe = ? and width > 0", [safe], |row| Ok((row.get(0)?, row.get(1)?)),
        ).optional()?;
        let Some((name, sha1)) = row else { return Ok(None) };
        let path = self.folder.join(safe);
        if !path.is_file() {
            match self.download(auth, vec![name.clone()])?.get(&name) {
                Some(bytes) => self.keep(engine, &name, &sha1, bytes)?,
                None => return Ok(None),
            }
        }
        let bytes = std::fs::read(&path).ok();
        let _ = std::fs::remove_file(&path);
        Ok(bytes)
    }
}

fn looks_like_picture(name: &str) -> bool {
    let name = name.to_lowercase();
    [".png", ".jpg", ".jpeg", ".gif", ".webp"].iter().any(|end| name.ends_with(end))
}

/// The picture no larger than a Kindle needs, with its extension and size.
fn shrunk(bytes: &[u8]) -> Option<(Vec<u8>, &'static str, u32, u32)> {
    let format = image::guess_format(bytes).ok()?;
    let reader = image::ImageReader::with_format(Cursor::new(bytes), format);
    let (width, height) = reader.into_dimensions().ok()?;
    if width == 0 || height == 0 || width as u64 * height as u64 > MAX_PIXELS {
        return None;
    }
    let extension = match format {
        ImageFormat::Png => "png",
        ImageFormat::Jpeg => "jpg",
        ImageFormat::Gif => "gif",
        ImageFormat::WebP => "webp",
        _ => return None,
    };
    if width.max(height) <= LONGEST_SIDE {
        return Some((bytes.to_vec(), extension, width, height));
    }
    let small = image::load_from_memory_with_format(bytes, format).ok()?.thumbnail(LONGEST_SIDE, LONGEST_SIDE);
    let (width, height) = (small.width(), small.height());
    let mut out = Cursor::new(vec![]);
    let written = if format == ImageFormat::Jpeg {
        DynamicImage::ImageRgb8(small.to_rgb8()).write_to(&mut out, ImageFormat::Jpeg)
    } else {
        small.write_to(&mut out, ImageFormat::Png)
    };
    written.ok()?;
    Some((out.into_inner(), if format == ImageFormat::Jpeg { "jpg" } else { "png" }, width, height))
}
