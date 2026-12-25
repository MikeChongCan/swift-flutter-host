//! Test crate of gate 1. Everything in it is invented.
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;

uniffi::setup_scaffolding!();

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum CoreError {
    #[error("no item {id}")]
    NotFound { id: u32 },
    #[error("store: {reason}")]
    Store { reason: String },
}

impl From<rusqlite::Error> for CoreError {
    fn from(error: rusqlite::Error) -> Self {
        CoreError::Store { reason: error.to_string() }
    }
}

#[uniffi::export]
pub fn add(a: u32, b: u32) -> u32 {
    a.wrapping_add(b)
}

#[uniffi::export]
pub fn find(id: u32) -> Result<String, CoreError> {
    if id == 1 { Ok("première tâche ✓".into()) } else { Err(CoreError::NotFound { id }) }
}

/// Implemented in Swift, called on a thread of Rust.
#[uniffi::export(callback_interface)]
pub trait Listener: Send + Sync {
    fn on_item(&self, index: u32);
}

/// One new thread, one call every `interval_ms`.
#[uniffi::export]
pub fn send_from_thread(count: u32, interval_ms: u32, listener: Box<dyn Listener>) {
    std::thread::spawn(move || {
        for index in 0..count {
            std::thread::sleep(Duration::from_millis(interval_ms.into()));
            listener.on_item(index);
        }
    });
}

static LIVE: AtomicU32 = AtomicU32::new(0);

#[derive(uniffi::Object)]
pub struct Item {
    name: String,
}

#[uniffi::export]
impl Item {
    #[uniffi::constructor]
    pub fn new(name: String) -> Arc<Self> {
        LIVE.fetch_add(1, Ordering::SeqCst);
        Arc::new(Self { name })
    }
    pub fn name(&self) -> String {
        self.name.clone()
    }
}

impl Drop for Item {
    fn drop(&mut self) {
        LIVE.fetch_sub(1, Ordering::SeqCst);
    }
}

#[uniffi::export]
pub fn live_items() -> u32 {
    LIVE.load(Ordering::SeqCst)
}

/// Where Rust's SQLite is in memory. Swift compares it with the one that it calls.
#[uniffi::export]
pub fn sqlite_address() -> u64 {
    rusqlite::ffi::sqlite3_open_v2 as *const () as u64
}

#[uniffi::export]
pub fn sqlite_version() -> String {
    rusqlite::version().into()
}

/// Adds a row and returns all of them.
#[uniffi::export]
pub fn store_add(path: String, text: String) -> Result<Vec<String>, CoreError> {
    let store = rusqlite::Connection::open(path)?;
    store.execute_batch("create table if not exists item (text text not null)")?;
    store.execute("insert into item values (?1)", [text])?;
    let mut rows = store.prepare("select text from item order by rowid")?;
    let texts = rows.query_map([], |row| row.get(0))?.collect::<Result<_, _>>()?;
    Ok(texts)
}
