//! What a request sends, and the clock that sees if anything still moves.

use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll};
use std::time::Duration;

use bytes::{Bytes, BytesMut};
use http_body::{Body, Frame, SizeHint};
use tokio::fs::File;
use tokio::io::{AsyncRead, ReadBuf};
use tokio::time::{Instant, sleep_until};

use crate::Line;
use crate::failure::{Failure, Outcome, ReadFailed};

const PIECE: usize = 64 * 1024;

/// The last time a byte moved.
#[derive(Clone)]
pub struct Activity(Arc<Mutex<Instant>>);

impl Activity {
    pub fn new() -> Self {
        Activity(Arc::new(Mutex::new(Instant::now())))
    }

    pub fn touch(&self) {
        *self.0.lock().unwrap() = Instant::now();
    }

    /// Runs `work`, but stops when nothing moved for `idle`.
    pub async fn guard<T>(&self, idle: Duration, work: impl Future<Output = T>) -> Result<T, Failure> {
        let quiet = async {
            loop {
                let last = *self.0.lock().unwrap();
                let limit = last + idle;
                if limit <= Instant::now() {
                    return;
                }
                sleep_until(limit).await;
            }
        };
        tokio::select! {
            biased;
            value = work => Ok(value),
            _ = quiet => Err(Failure::new(Outcome::TimedOut, "nothing came for too long")),
        }
    }
}

pub enum Source {
    Memory(Bytes),
    File(String),
}

enum Rest {
    Memory(Bytes),
    File(File),
}

pub struct Upload {
    rest: Rest,
    length: u64,
    sent: u64,
    activity: Activity,
    line: Arc<Line>,
}

impl Upload {
    pub async fn open(source: &Source, activity: Activity, line: Arc<Line>) -> Result<Self, Failure> {
        let (rest, length) = match source {
            Source::Memory(bytes) => (Rest::Memory(bytes.clone()), bytes.len() as u64),
            Source::File(path) => {
                let file = File::open(path).await.map_err(|error| Failure::from_file(&error))?;
                let length = file.metadata().await.map_err(|error| Failure::from_file(&error))?.len();
                (Rest::File(file), length)
            }
        };
        Ok(Upload { rest, length, sent: 0, activity, line })
    }

    fn piece(&mut self, context: &mut Context<'_>) -> Poll<std::io::Result<Bytes>> {
        let size = (self.length - self.sent).min(PIECE as u64) as usize;
        match &mut self.rest {
            Rest::Memory(bytes) => Poll::Ready(Ok(bytes.split_to(size))),
            Rest::File(file) => {
                let mut space = BytesMut::zeroed(size);
                let mut buffer = ReadBuf::new(&mut space);
                std::task::ready!(Pin::new(file).poll_read(context, &mut buffer)).map_err(|error| std::io::Error::other(ReadFailed(error.to_string())))?;
                let count = buffer.filled().len();
                if count == 0 {
                    return Poll::Ready(Err(std::io::Error::other(ReadFailed("it became shorter".into()))));
                }
                space.truncate(count);
                Poll::Ready(Ok(space.freeze()))
            }
        }
    }
}

impl Body for Upload {
    type Data = Bytes;
    type Error = std::io::Error;

    fn poll_frame(self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<Option<Result<Frame<Bytes>, Self::Error>>> {
        let this = self.get_mut();
        if this.sent == this.length {
            return Poll::Ready(None);
        }
        let piece = std::task::ready!(this.piece(context))?;
        this.sent += piece.len() as u64;
        this.activity.touch();
        this.line.sent(this.sent, this.length);
        Poll::Ready(Some(Ok(Frame::data(piece))))
    }

    fn is_end_stream(&self) -> bool {
        self.sent == self.length
    }

    fn size_hint(&self) -> SizeHint {
        SizeHint::with_exact(self.length - self.sent)
    }
}
