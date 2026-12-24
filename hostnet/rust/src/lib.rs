//! HTTP requests for Swift. The interface is `host_http.h`.
//! Rust uses its own threads and calls back on them. It does not use libdispatch.

mod body;
mod decode;
mod failure;

use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char, c_void};
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use body::{Activity, Source, Upload};
use bytes::Bytes;
use decode::Decoder;
use failure::{Failure, LookupFailed, Outcome};
use reqwest::header::{HeaderMap, HeaderName, HeaderValue};
use tokio::sync::{Notify, OwnedSemaphorePermit, Semaphore};
use tokio::time::{Instant, sleep, timeout_at};

fn runtime() -> &'static tokio::runtime::Runtime {
    static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("host-http")
            .enable_all()
            .build()
            .expect("cannot start the threads for web requests")
    })
}

struct Lookup;

impl reqwest::dns::Resolve for Lookup {
    fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
        Box::pin(async move {
            let found: Vec<SocketAddr> = tokio::net::lookup_host((name.as_str(), 0)).await.map_err(LookupFailed)?.collect();
            Ok(Box::new(found.into_iter()) as reqwest::dns::Addrs)
        })
    }
}

/// Connections to one host. HTTP/2 shares one connection, so it has no limit here.
struct Host {
    permits: Arc<Semaphore>,
    shares_connection: AtomicBool,
}

pub struct Client {
    http: reqwest::Client,
    connections_per_host: usize,
    hosts: Mutex<HashMap<String, Arc<Host>>>,
}

impl Client {
    fn host(&self, url: &reqwest::Url) -> Arc<Host> {
        let key = format!("{}://{}:{}", url.scheme(), url.host_str().unwrap_or(""), url.port_or_known_default().unwrap_or(0));
        let mut hosts = self.hosts.lock().unwrap();
        let new = || Arc::new(Host { permits: Arc::new(Semaphore::new(self.connections_per_host)), shares_connection: AtomicBool::new(false) });
        hosts.entry(key).or_insert_with(new).clone()
    }
}

#[repr(C)]
pub struct RequestInfo {
    url: *const c_char,
    method: *const c_char,
    headers: *const c_char,
    body: *const u8,
    body_length: usize,
    body_file: *const c_char,
    idle_ms: u64,
    total_ms: u64,
    waits_for_network: bool,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Events {
    response: extern "C" fn(*mut c_void, i32, *const c_char, *const c_char),
    data: extern "C" fn(*mut c_void, *const u8, usize),
    sent: extern "C" fn(*mut c_void, i64, i64),
    waiting: extern "C" fn(*mut c_void),
    ended: extern "C" fn(*mut c_void, i32, *const c_char),
}

/// The way to the Swift side of one request. The connection can hold the body of a request a moment longer
/// than the request lives, so everybody shares this and `ended` closes it. The lock also keeps the calls apart.
pub(crate) struct Line {
    events: Events,
    context: Mutex<Option<Context>>,
}

struct Context(*mut c_void);

// Swift takes its context on any thread.
unsafe impl Send for Context {}

impl Line {
    fn call(&self, body: impl FnOnce(&Events, *mut c_void)) {
        if let Some(context) = self.context.lock().unwrap().as_ref() {
            body(&self.events, context.0);
        }
    }
    fn response(&self, status: i32, version: &CStr, headers: &CStr) {
        self.call(|events, context| (events.response)(context, status, version.as_ptr(), headers.as_ptr()));
    }
    fn data(&self, bytes: &[u8]) {
        self.call(|events, context| (events.data)(context, bytes.as_ptr(), bytes.len()));
    }
    pub(crate) fn sent(&self, total: u64, expected: u64) {
        self.call(|events, context| (events.sent)(context, total as i64, expected as i64));
    }
    fn waiting(&self) {
        self.call(|events, context| (events.waiting)(context));
    }
    fn end(&self, outcome: Outcome, message: &str) {
        let context = self.context.lock().unwrap().take();
        if let Some(context) = context {
            (self.events.ended)(context.0, outcome as i32, text(message).as_ptr());
        }
    }
}

/// Ends the line also when the request panics.
struct Ending(Arc<Line>);

impl Drop for Ending {
    fn drop(&mut self) {
        self.0.end(Outcome::Unknown, "the request stopped without an answer");
    }
}

fn text(value: impl Into<Vec<u8>>) -> CString {
    let mut bytes = value.into();
    bytes.retain(|byte| *byte != 0);
    CString::new(bytes).unwrap()
}

struct Work {
    url: String,
    method: String,
    headers: Vec<(String, String)>,
    source: Option<Source>,
    idle: Duration,
    total: Duration,
    waits_for_network: bool,
}

#[derive(Default)]
struct Signals {
    more: Notify,
    cancel: Notify,
}

pub struct Request {
    client: Arc<Client>,
    signals: Arc<Signals>,
    start: Mutex<Option<(Work, Line)>>,
}

async fn run(client: Arc<Client>, work: Work, signals: Arc<Signals>, line: Line) {
    let ending = Ending(Arc::new(line));
    let line = &ending.0;
    let deadline = Instant::now() + work.total;
    let result = tokio::select! {
        biased;
        _ = signals.cancel.notified() => Err(Failure::new(Outcome::Cancelled, "cancelled")),
        result = timeout_at(deadline, exchange(&client, &work, &signals, line)) =>
            result.unwrap_or_else(|_| Err(Failure::new(Outcome::TimedOut, "the request took too long"))),
    };
    match result {
        Ok(()) => line.end(Outcome::Ok, ""),
        Err(failure) => line.end(failure.outcome, &failure.message),
    }
}

async fn exchange(client: &Client, work: &Work, signals: &Signals, line: &Arc<Line>) -> Result<(), Failure> {
    let url = reqwest::Url::parse(&work.url).map_err(|error| Failure::new(Outcome::BadUrl, error.to_string()))?;
    let mut headers = HeaderMap::new();
    for (name, value) in &work.headers {
        let name = HeaderName::from_bytes(name.as_bytes()).map_err(|_| Failure::new(Outcome::BadUrl, format!("bad header name: {name}")))?;
        let value = HeaderValue::from_bytes(value.as_bytes()).map_err(|_| Failure::new(Outcome::BadUrl, format!("bad value of header {name}")))?;
        headers.append(name, value);
    }
    let method = reqwest::Method::from_bytes(work.method.as_bytes()).map_err(|_| Failure::new(Outcome::BadUrl, "bad method"))?;
    let is_empty = work.source.as_ref().is_none_or(|source| matches!(source, Source::Memory(bytes) if bytes.is_empty()));
    if is_empty && matches!(method.as_str(), "POST" | "PUT" | "PATCH") {
        // Some servers refuse such a request without a length.
        headers.insert("content-length", HeaderValue::from_static("0"));
    }
    let host = client.host(&url);
    let mut pause = Duration::from_millis(500);

    let (response, permit) = loop {
        let permit = permit(&host).await;
        let activity = Activity::new();
        let mut request = client.http.request(method.clone(), url.clone()).headers(headers.clone());
        if let Some(source) = &work.source
            && !is_empty
        {
            let upload = Upload::open(source, activity.clone(), line.clone()).await?;
            request = request.body(reqwest::Body::wrap(upload));
        }
        match activity.guard(work.idle, request.send()).await? {
            Ok(response) => break (response, permit),
            Err(error) => {
                let failure = Failure::from_error(&error);
                let is_offline = matches!(failure.outcome, Outcome::HostNotFound | Outcome::NoNetwork);
                if !(work.waits_for_network && is_offline) {
                    return Err(failure);
                }
                drop(permit);
                line.waiting();
                sleep(pause).await;
                pause = (pause * 2).min(Duration::from_secs(8));
            }
        }
    };

    let mut permit = permit;
    // The next connection to the same host can speak another version.
    let shares_connection = response.version() == reqwest::Version::HTTP_2;
    host.shares_connection.store(shares_connection, Ordering::Relaxed);
    if shares_connection {
        permit = None;
    }
    let result = answer(response, work, signals, line).await;
    drop(permit);
    result
}

async fn permit(host: &Host) -> Option<OwnedSemaphorePermit> {
    if host.shares_connection.load(Ordering::Relaxed) {
        return None;
    }
    host.permits.clone().acquire_owned().await.ok()
}

async fn answer(mut response: reqwest::Response, work: &Work, signals: &Signals, line: &Line) -> Result<(), Failure> {
    let mut lines = Vec::new();
    for (name, value) in response.headers() {
        lines.extend_from_slice(name.as_str().as_bytes());
        lines.extend_from_slice(b": ");
        lines.extend_from_slice(value.as_bytes());
        lines.push(b'\n');
    }
    let encodings: Vec<&str> = response.headers().get_all("content-encoding").iter().filter_map(|value| value.to_str().ok()).collect();
    let mut decoder = Decoder::new(&encodings.join(","));
    let version = match response.version() {
        reqwest::Version::HTTP_2 => c"HTTP/2",
        reqwest::Version::HTTP_10 => c"HTTP/1.0",
        _ => c"HTTP/1.1",
    };
    line.response(response.status().as_u16() as i32, version, &text(lines));
    signals.more.notified().await;

    let activity = Activity::new();
    loop {
        activity.touch();
        let Some(mut piece) = activity.guard(work.idle, response.chunk()).await?.map_err(|error| Failure::from_error(&error))? else { break };
        while !piece.is_empty() {
            let part = piece.split_to(piece.len().min(decoder.most_at_once()));
            let part = decoder.push(part).map_err(|error| Failure::new(Outcome::CannotDecode, error.to_string()))?;
            if !part.is_empty() {
                line.data(&part);
                signals.more.notified().await;
            }
        }
    }
    Ok(())
}

unsafe fn string(pointer: *const c_char) -> String {
    if pointer.is_null() { String::new() } else { unsafe { CStr::from_ptr(pointer) }.to_string_lossy().into_owned() }
}

/// # Safety
/// See `host_http.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sf_http_client_new(connections_per_host: usize) -> *mut Arc<Client> {
    let http = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .retry(reqwest::retry::never())
        .dns_resolver(Arc::new(Lookup))
        // Servers often close after 60 s. A connection that is too old would fail the next request.
        .pool_idle_timeout(Duration::from_secs(30))
        // All HTTP/2 requests to a host share one connection. Each may hold 2 MB that nobody has read yet, and a hundred of them together
        // must not use up what the connection allows: then suspended downloads would stop all others.
        .http2_initial_stream_window_size(2 << 20)
        .http2_initial_connection_window_size(256 << 20)
        .build()
        .expect("cannot start TLS");
    Box::into_raw(Box::new(Arc::new(Client { http, connections_per_host: connections_per_host.clamp(1, Semaphore::MAX_PERMITS), hosts: Mutex::default() })))
}

/// # Safety
/// See `host_http.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sf_http_client_free(client: *mut Arc<Client>) {
    let client = unsafe { Box::from_raw(client) };
    // Connections close on the runtime.
    let _inside = runtime().enter();
    drop(client);
}

/// # Safety
/// See `host_http.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sf_http_request_new(client: *const Arc<Client>, info: *const RequestInfo, events: Events, context: *mut c_void) -> *mut Request {
    let (client, info) = unsafe { (&*client, &*info) };
    let source = if !info.body_file.is_null() {
        Some(Source::File(unsafe { string(info.body_file) }))
    } else if !info.body.is_null() {
        Some(Source::Memory(Bytes::copy_from_slice(unsafe { std::slice::from_raw_parts(info.body, info.body_length) })))
    } else {
        None
    };
    let headers = unsafe { string(info.headers) };
    let work = Work {
        url: unsafe { string(info.url) },
        method: unsafe { string(info.method) },
        headers: headers.lines().filter_map(|line| line.split_once(": ")).map(|(name, value)| (name.into(), value.into())).collect(),
        source,
        idle: Duration::from_millis(info.idle_ms),
        total: Duration::from_millis(info.total_ms),
        waits_for_network: info.waits_for_network,
    };
    let start = Mutex::new(Some((work, Line { events, context: Mutex::new(Some(Context(context))) })));
    Box::into_raw(Box::new(Request { client: client.clone(), signals: Arc::default(), start }))
}

/// # Safety
/// See `host_http.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sf_http_request_start(request: *const Request) {
    let request = unsafe { &*request };
    if let Some((work, line)) = request.start.lock().unwrap().take() {
        runtime().spawn(run(request.client.clone(), work, request.signals.clone(), line));
    }
}

/// # Safety
/// See `host_http.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sf_http_request_continue(request: *const Request) {
    unsafe { &*request }.signals.more.notify_one();
}

/// # Safety
/// See `host_http.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sf_http_request_cancel(request: *const Request) {
    unsafe { &*request }.signals.cancel.notify_one();
}

/// # Safety
/// See `host_http.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sf_http_request_free(request: *mut Request) {
    let request = unsafe { Box::from_raw(request) };
    // Nobody could ask for the next piece any more.
    request.signals.cancel.notify_one();
    let unstarted = request.start.lock().unwrap().take();
    if let Some((_, line)) = unstarted {
        line.end(Outcome::Cancelled, "never started");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ptr::null;
    use std::sync::mpsc::{Receiver, Sender, channel};
    use std::time::Duration;

    extern "C" fn ended(context: *mut c_void, result: i32, _: *const c_char) {
        // Freed here, as Swift does it: a second call would be a use after free.
        let sender = unsafe { Box::from_raw(context as *mut Sender<i32>) };
        sender.send(result).unwrap();
    }
    extern "C" fn response(_: *mut c_void, _: i32, _: *const c_char, _: *const c_char) {}
    extern "C" fn data(_: *mut c_void, _: *const u8, _: usize) {}
    extern "C" fn sent(_: *mut c_void, _: i64, _: i64) {}
    extern "C" fn waiting(_: *mut c_void) {}

    fn request(client: *const Arc<Client>, url: &CStr) -> (*mut Request, Receiver<i32>) {
        let (sender, receiver) = channel();
        let info = RequestInfo {
            url: url.as_ptr(), method: c"GET".as_ptr(), headers: c"".as_ptr(), body: null(), body_length: 0, body_file: null(),
            idle_ms: 60_000, total_ms: 60_000, waits_for_network: false,
        };
        let events = Events { response, data, sent, waiting, ended };
        (unsafe { sf_http_request_new(client, &info, events, Box::into_raw(Box::new(sender)) as *mut c_void) }, receiver)
    }

    #[test]
    fn each_request_ends_once() {
        // Accepts connections and never answers.
        let silent = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = CString::new(format!("http://{}/", silent.local_addr().unwrap())).unwrap();
        let limit = Duration::from_secs(10);
        unsafe {
            // As many connections as possible is a number too.
            let client = sf_http_client_new(usize::MAX);
            let (never_started, result) = request(client, &url);
            sf_http_request_free(never_started);
            assert_eq!(result.recv_timeout(limit), Ok(Outcome::Cancelled as i32));

            let (freed, result) = request(client, &url);
            sf_http_request_start(freed);
            sf_http_request_free(freed);
            assert_eq!(result.recv_timeout(limit), Ok(Outcome::Cancelled as i32));

            let (cancelled, result) = request(client, &url);
            sf_http_request_start(cancelled);
            std::thread::sleep(Duration::from_millis(50));
            sf_http_request_cancel(cancelled);
            sf_http_request_cancel(cancelled);
            assert_eq!(result.recv_timeout(limit), Ok(Outcome::Cancelled as i32));
            sf_http_request_free(cancelled);

            // The client goes first; its request still ends.
            let (last, result) = request(client, &url);
            sf_http_request_start(last);
            sf_http_client_free(client);
            sf_http_request_cancel(last);
            assert_eq!(result.recv_timeout(limit), Ok(Outcome::Cancelled as i32));
            sf_http_request_free(last);
        }
    }
}
