//! The little HTTP the plugin speaks, for this device only.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use std::time::{Duration, Instant};

use serde_json::{json, Value};

use crate::fail::{Fail, Res};
use crate::service::Service;

const MAX_BODY: usize = 64 * 1024 * 1024;
/// The plugin ends this program; should it be gone itself, so are we.
const IDLE: Duration = Duration::from_secs(15 * 60);

enum Reply {
    Json(Value),
    Bytes(Vec<u8>),
    Quit,
}

pub fn serve(mut service: Service, port: u16, token: &str) -> Res<()> {
    // Only programs on the Kindle itself can connect.
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, port))?;
    listener.set_nonblocking(true)?;
    println!("ready {}", listener.local_addr()?.port());
    std::io::stdout().flush()?;
    let mut last = Instant::now();
    loop {
        match listener.accept() {
            Ok((stream, _)) => {
                let quit = handle(&mut service, stream, token).unwrap_or(false);
                if quit {
                    return Ok(());
                }
                last = Instant::now();
            }
            Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => {
                if last.elapsed() > IDLE {
                    return Ok(());
                }
                std::thread::sleep(Duration::from_millis(30));
            }
            Err(error) => return Err(error.into()),
        }
    }
}

fn handle(service: &mut Service, stream: TcpStream, token: &str) -> Res<bool> {
    stream.set_nonblocking(false)?;
    stream.set_read_timeout(Some(Duration::from_secs(30)))?;
    stream.set_write_timeout(Some(Duration::from_secs(60)))?;
    let mut reader = BufReader::new((&stream).take(64 * 1024));
    let mut line = String::new();
    reader.read_line(&mut line)?;
    let mut words = line.split_whitespace();
    let (method, path) = (words.next().unwrap_or("").to_string(), words.next().unwrap_or("").to_string());
    let (mut length, mut allowed) = (0, false);
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line)? == 0 || line.trim().is_empty() {
            break;
        }
        let (name, value) = line.split_once(':').unwrap_or((&line, ""));
        match name.trim().to_ascii_lowercase().as_str() {
            "content-length" => length = value.trim().parse().unwrap_or(0),
            "authorization" => allowed = value.trim().strip_prefix("Bearer ") == Some(token),
            _ => {}
        }
    }
    let mut body = vec![];
    if length > MAX_BODY {
        length = 0;
        allowed = false;
    }
    if length > 0 {
        reader.get_mut().set_limit(MAX_BODY as u64);
        reader.take(length as u64).read_to_end(&mut body)?;
    }
    let result = if allowed {
        answer(service, &method, &path, &body)
    } else {
        Err(Fail::new(401, "not_paired", "wrong token"))
    };
    let (status, kind, bytes, quit) = match result {
        Ok(Reply::Json(value)) => (200, "application/json", value.to_string().into_bytes(), false),
        Ok(Reply::Bytes(bytes)) => (200, "application/octet-stream", bytes, false),
        Ok(Reply::Quit) => (200, "application/json", b"{}".to_vec(), true),
        Err(fail) => {
            eprintln!("{method} {path}: {} {}", fail.code, fail.message);
            let text = json!({"error": fail.code, "message": fail.message}).to_string();
            (fail.status, "application/json", text.into_bytes(), false)
        }
    };
    let head = format!(
        "HTTP/1.1 {status} {}\r\nContent-Type: {kind}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        if status == 200 { "OK" } else { "Error" },
        bytes.len()
    );
    let mut out = &stream;
    out.write_all(head.as_bytes())?;
    out.write_all(&bytes)?;
    out.flush()?;
    Ok(quit)
}

fn answer(service: &mut Service, method: &str, path: &str, body: &[u8]) -> Res<Reply> {
    let parse = || serde_json::from_slice::<Value>(body).map_err(|_| Fail::bad("the body must be JSON"));
    match (method, path) {
        ("GET", "/v1/info") => Ok(Reply::Json(json!({"app": "kindle-anki-engine", "protocol": 1}))),
        ("GET", "/v1/decks") => Ok(Reply::Json(service.decks()?)),
        ("POST", "/v1/login") => Ok(Reply::Json(service.login(&parse()?)?)),
        ("POST", "/v1/logout") => Ok(Reply::Json(service.logout()?)),
        ("POST", "/v1/sync") => Ok(Reply::Json(service.sync(&parse()?)?)),
        ("POST", "/v1/cards") => Ok(Reply::Json(service.cards(&parse()?)?)),
        ("POST", "/v1/quit") => Ok(Reply::Quit),
        ("GET", other) => match other.strip_prefix("/v1/media/").filter(|name| !name.contains(['/', '\\'])) {
            Some(name) => match service.picture(name)? {
                Some(bytes) => Ok(Reply::Bytes(bytes)),
                None => Err(Fail::new(404, "not_found", "no such picture")),
            },
            None => Err(Fail::new(404, "not_found", "no such address")),
        },
        _ => Err(Fail::new(404, "not_found", "no such address")),
    }
}
