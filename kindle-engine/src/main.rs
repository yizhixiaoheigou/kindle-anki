// Kindle Anki engine. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
//! Anki's engine on the Kindle, for owners without Anki on a computer or NAS.
//!
//! The plugin starts this program for a sync and ends it afterwards. It keeps
//! a copy of the owner's collection, syncs it with AnkiWeb (or a sync server
//! of their own) through Anki's own code, and answers the plugin on this
//! device with the same protocol as the add-on (docs/SYNC_PROTOCOL.md).

mod calls;
mod cards;
mod engine;
mod fail;
mod ledger;
mod media;
mod server;
mod service;
mod whole;

use std::path::PathBuf;

fn main() {
    let mut folder = None;
    let mut port = 8769;
    let mut args = std::env::args().skip(1);
    while let Some(name) = args.next() {
        match (name.as_str(), args.next()) {
            ("--dir", Some(value)) => folder = Some(PathBuf::from(value)),
            ("--port", Some(value)) => port = value.parse().unwrap_or(port),
            ("--version", _) => {
                println!("{} anki {}", env!("CARGO_PKG_VERSION"), anki::version::version());
                return;
            }
            _ => usage(),
        }
    }
    // The token comes through the environment, where `ps` does not show it.
    let token = std::env::var("KINDLE_ANKI_TOKEN").unwrap_or_default();
    let Some(folder) = folder.filter(|_| token.len() >= 16) else { usage() };
    // Sync servers are told who is calling. This is not one of Anki's own apps
    // and does not pass itself off as one.
    std::env::set_var("PLATFORM", "kindle-anki (unofficial)");
    let result = service::Service::open(&folder).and_then(|service| server::serve(service, port, &token));
    if let Err(fail) = result {
        eprintln!("kindle-anki-engine: {}: {}", fail.code, fail.message);
        std::process::exit(1);
    }
}

fn usage() -> ! {
    eprintln!("usage: KINDLE_ANKI_TOKEN=<16+ characters> kindle-anki-engine --dir <folder> [--port 8769]");
    std::process::exit(2);
}
