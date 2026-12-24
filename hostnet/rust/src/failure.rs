//! Why a request failed, in the terms of `sf_http_result`.

use std::error::Error;
use std::fmt;
use std::io;

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(i32)]
pub enum Outcome {
    Ok = 0,
    Cancelled,
    TimedOut,
    BadUrl,
    HostNotFound,
    CannotConnect,
    NoNetwork,
    ConnectionLost,
    TlsFailed,
    CertificateUntrusted,
    BadResponse,
    CannotDecode,
    FileMissing,
    FileUnreadable,
    Unknown,
}

#[derive(Debug)]
pub struct LookupFailed(pub io::Error);

impl fmt::Display for LookupFailed {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "host not found: {}", self.0)
    }
}

impl Error for LookupFailed {}

/// The file of an upload.
#[derive(Debug)]
pub struct ReadFailed(pub String);

impl fmt::Display for ReadFailed {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "the file cannot be sent: {}", self.0)
    }
}

impl Error for ReadFailed {}

#[derive(Debug)]
pub struct Failure {
    pub outcome: Outcome,
    pub message: String,
}

impl Failure {
    pub fn new(outcome: Outcome, message: impl Into<String>) -> Self {
        Failure { outcome, message: message.into() }
    }

    pub fn from_file(error: &io::Error) -> Self {
        let outcome = if error.kind() == io::ErrorKind::NotFound { Outcome::FileMissing } else { Outcome::FileUnreadable };
        Failure::new(outcome, error.to_string())
    }

    pub fn from_error(error: &reqwest::Error) -> Self {
        let chain = chain(error);
        let message = chain.iter().map(|cause| cause.to_string()).collect::<Vec<_>>().join(": ");
        let outcome = chain.iter().rev().find_map(|cause| outcome(*cause)).unwrap_or(if error.is_connect() {
            Outcome::CannotConnect
        } else if error.is_decode() || error.is_body() || error.is_request() {
            Outcome::BadResponse
        } else {
            Outcome::Unknown
        });
        Failure::new(outcome, message)
    }
}

/// The error and all its causes. An `io::Error` hides the error inside it from `source`.
fn chain<'a>(error: &'a (dyn Error + 'static)) -> Vec<&'a (dyn Error + 'static)> {
    let mut all = vec![error];
    while let Some(last) = all.last().copied() {
        let inside = last.downcast_ref::<io::Error>().and_then(|error| error.get_ref()).map(|error| error as &(dyn Error + 'static));
        let Some(next) = inside.or_else(|| last.source()) else { break };
        all.push(next);
    }
    all
}

fn outcome(error: &(dyn Error + 'static)) -> Option<Outcome> {
    if error.is::<LookupFailed>() {
        return Some(Outcome::HostNotFound);
    }
    if error.is::<ReadFailed>() {
        return Some(Outcome::FileUnreadable);
    }
    if let Some(outcome) = system_code(error).and_then(from_windows) {
        return Some(outcome);
    }
    // The TLS library has no type for this.
    if error.to_string() == "unexpected EOF during handshake" {
        return Some(Outcome::TlsFailed);
    }
    if let Some(error) = error.downcast_ref::<hyper::Error>()
        && (error.is_incomplete_message() || error.is_closed() || error.is_canceled())
    {
        return Some(Outcome::ConnectionLost);
    }
    use io::ErrorKind::*;
    match error.downcast_ref::<io::Error>()?.kind() {
        ConnectionRefused | AddrNotAvailable => Some(Outcome::CannotConnect),
        NetworkUnreachable | NetworkDown => Some(Outcome::NoNetwork),
        HostUnreachable => Some(Outcome::CannotConnect),
        ConnectionReset | ConnectionAborted | BrokenPipe | UnexpectedEof | NotConnected => Some(Outcome::ConnectionLost),
        TimedOut => Some(Outcome::TimedOut),
        _ => None,
    }
}

/// The TLS library shows the system's code only in its text.
fn system_code(error: &(dyn Error + 'static)) -> Option<i32> {
    if let Some(code) = error.downcast_ref::<io::Error>().and_then(io::Error::raw_os_error) {
        return Some(code);
    }
    let text = error.to_string();
    let (_, rest) = text.rsplit_once("(os error ")?;
    rest.split_once(')')?.0.parse().ok()
}

fn from_windows(code: i32) -> Option<Outcome> {
    match code as u32 {
        // Unknown issuer, wrong name, too old, revoked, wrong use, chain not complete.
        0x8009_0328 | 0x800B_0101 | 0x8009_0325 | 0x8009_0322 | 0x800B_0109 | 0x800B_010A | 0x800B_010F | 0x800B_010C | 0x8009_2010 | 0x800B_0110 | 0x8009_0327 => Some(Outcome::CertificateUntrusted),
        0x8009_0000..=0x8009_FFFF | 0x800B_0000..=0x800B_FFFF => Some(Outcome::TlsFailed),
        _ => None,
    }
}
