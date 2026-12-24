//! Errors as the plugin sees them: a code to act on and a text for the log.

use anki::error::{AnkiError, SyncErrorKind};

#[derive(Debug)]
pub struct Fail {
    pub status: u16,
    pub code: &'static str,
    pub message: String,
}

pub type Res<T> = Result<T, Fail>;

impl Fail {
    pub fn new(status: u16, code: &'static str, message: impl Into<String>) -> Fail {
        Fail { status, code, message: message.into() }
    }

    pub fn bad(message: &str) -> Fail {
        Fail::new(400, "bad_request", message)
    }
}

impl From<AnkiError> for Fail {
    fn from(error: AnkiError) -> Fail {
        let (status, code) = match &error {
            AnkiError::NetworkError { .. } => (503, "ankiweb_unreachable"),
            AnkiError::SyncError { source } => match source.kind {
                SyncErrorKind::AuthFailed => (403, "login_failed"),
                SyncErrorKind::ClockIncorrect => (409, "clock_wrong"),
                SyncErrorKind::ClientTooOld => (409, "engine_too_old"),
                SyncErrorKind::ServerMessage => (409, "ankiweb_message"),
                SyncErrorKind::Conflict => (409, "ankiweb_busy"),
                _ => (502, "ankiweb_failed"),
            },
            _ => (500, "failed"),
        };
        let message = match &error {
            AnkiError::SyncError { source } if !source.info.is_empty() => source.info.clone(),
            other => format!("{other:?}").chars().take(300).collect(),
        };
        Fail::new(status, code, message)
    }
}

macro_rules! internal {
    ($($error:ty),*) => { $(impl From<$error> for Fail {
        fn from(error: $error) -> Fail { Fail::new(500, "failed", error.to_string()) }
    })* };
}
internal!(std::io::Error, rusqlite::Error, serde_json::Error, rquickjs::Error, zip::result::ZipError, image::ImageError);
