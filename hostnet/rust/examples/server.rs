//! The server for `hostnet-check`. Plain HTTP/1.1 on a local port. It says what it got and can misbehave.

use std::io::Write;
use std::sync::atomic::{AtomicUsize, Ordering::Relaxed};
use std::time::Duration;

use flate2::{Compression, write::DeflateEncoder, write::GzEncoder};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::time::sleep;

static CONNECTIONS: AtomicUsize = AtomicUsize::new(0);
static OPEN: AtomicUsize = AtomicUsize::new(0);
static PEAK: AtomicUsize = AtomicUsize::new(0);
static POLICY_ORIGINS: AtomicUsize = AtomicUsize::new(0);
static POLICY_TARGETS: AtomicUsize = AtomicUsize::new(0);
static POLICY_TARGET_AUTHORIZATION: AtomicUsize = AtomicUsize::new(0);

#[tokio::main]
async fn main() {
    let port = std::env::args().nth(1).unwrap_or("18080".into());
    let listener = TcpListener::bind(format!("127.0.0.1:{port}")).await.unwrap();
    println!("ready");
    loop {
        let (stream, _) = listener.accept().await.unwrap();
        CONNECTIONS.fetch_add(1, Relaxed);
        PEAK.fetch_max(OPEN.fetch_add(1, Relaxed) + 1, Relaxed);
        tokio::spawn(async move {
            let _ = serve(stream).await;
            OPEN.fetch_sub(1, Relaxed);
        });
    }
}

async fn serve(stream: TcpStream) -> std::io::Result<()> {
    stream.set_nodelay(true)?;
    let mut stream = BufReader::new(stream);
    loop {
        let mut head = String::new();
        let (mut length, mut is_chunked) = (0, false);
        loop {
            let start = head.len();
            if stream.read_line(&mut head).await? == 0 {
                return Ok(());
            }
            let line = head[start..].to_ascii_lowercase();
            if let Some(value) = line.strip_prefix("content-length:") {
                length = value.trim().parse().unwrap();
            }
            is_chunked |= line.trim() == "transfer-encoding: chunked";
            if line == "\r\n" {
                break;
            }
        }
        let mut words = head.split(' ');
        let (method, target) = (words.next().unwrap().to_string(), words.next().unwrap().to_string());
        let (path, query) = target.split_once('?').unwrap_or((&target, ""));
        let number = |name: &str| query.split('&').find_map(|part| part.strip_prefix(name)?.strip_prefix('=')?.parse::<u64>().ok()).unwrap_or(0);
        let pause = Duration::from_millis(number("ms"));
        if path == "/slow-read" {
            sleep(pause).await;
        }
        let mut body = vec![0; length];
        stream.read_exact(&mut body).await?;
        while is_chunked {
            let mut line = String::new();
            stream.read_line(&mut line).await?;
            let (start, size) = (body.len(), usize::from_str_radix(line.trim(), 16).unwrap());
            body.resize(start + size, 0);
            stream.read_exact(&mut body[start..]).await?;
            stream.read_line(&mut line).await?;
            is_chunked = size > 0;
        }
        let out = stream.get_mut();
        match path {
            "/echo" => {
                let text = if body.len() > 1000 { format!("{} bytes, sum {}", body.len(), body.iter().map(|byte| *byte as u64).sum::<u64>()) } else { String::from_utf8_lossy(&body).into() };
                let answer = format!("{}\n{}", head.trim_end().replace("\r\n", "\n"), format_args!("\n{text}"));
                full(out, "200 OK", "Content-Type: text/plain; charset=utf-8\r\n", &method, answer.as_bytes()).await?
            }
            "/status" => full(out, &format!("{} Some", number("code")), "X-Two: one\r\nX-Two: two\r\n", &method, b"body of the status").await?,
            "/delay" => {
                sleep(pause).await;
                full(out, "200 OK", "", &method, b"ok").await?
            }
            "/big" => full(out, "200 OK", "", &method, &(0..number("n")).map(|n| n as u8).collect::<Vec<_>>()).await?,
            "/ordered" => {
                out.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 8388608\r\n\r\n").await?;
                for value in 0..=255 {
                    out.write_all(&[value; 32768]).await?;
                }
            }
            "/partial" => {
                out.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 4194304\r\n\r\n").await?;
                for _ in 0..16 {
                    out.write_all(&[89; 65536]).await?;
                }
                sleep(pause).await;
                if number("finish") != 0 {
                    for _ in 16..64 {
                        out.write_all(&[90; 65536]).await?;
                    }
                }
                return Ok(());
            }
            "/stream" | "/stream-gzip" => {
                let packed = path == "/stream-gzip";
                let encoding = if packed { "Content-Encoding: gzip\r\n" } else { "" };
                out.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n{encoding}Transfer-Encoding: chunked\r\n\r\n").as_bytes()).await?;
                let mut gzip = GzEncoder::new(Vec::new(), Compression::default());
                for n in 0..number("n") {
                    let event = format!("event: {n}\r\ndata: {{\"n\": {n}}} ä你\n\n");
                    let piece = if packed {
                        gzip.write_all(event.as_bytes())?;
                        gzip.flush()?;
                        std::mem::take(gzip.get_mut())
                    } else {
                        event.into_bytes()
                    };
                    chunk(out, &piece).await?;
                    sleep(pause).await;
                }
                if packed {
                    chunk(out, &gzip.finish()?).await?;
                }
                out.write_all(b"0\r\n\r\n").await?
            }
            "/gzip" | "/cut-gzip" => {
                let mut gzip = GzEncoder::new(Vec::new(), Compression::default());
                gzip.write_all("packed text ".repeat(1000).as_bytes())?;
                let mut data = gzip.finish()?;
                if path == "/cut-gzip" {
                    data.truncate(data.len() - 10);
                }
                full(out, "200 OK", "Content-Encoding: gzip\r\n", &method, &data).await?
            }
            "/deflate" => {
                let mut deflate = DeflateEncoder::new(Vec::new(), Compression::default());
                deflate.write_all(b"raw deflate")?;
                full(out, "200 OK", "Content-Encoding: deflate\r\n", &method, &deflate.finish()?).await?
            }
            "/redirect" => {
                let code = number("code").max(302);
                let to = match number("n") {
                    0 => "/echo".into(),
                    n => format!("/redirect?n={}&code={code}", n - 1),
                };
                full(out, &format!("{code} Go"), &format!("Location: {to}\r\nSet-Cookie: hop{}=1; Path=/\r\n", number("n")), &method, b"moved").await?
            }
            "/to" => {
                let to = query.split_once("to=").unwrap().1;
                full(out, &format!("{} Go", number("code").max(302)), &format!("Location: {to}\r\n"), &method, b"moved").await?
            }
            "/encoded" => full(out, "200 OK", &format!("Content-Encoding: {}\r\n", query.split_once("as=").unwrap().1), &method, b"encoded").await?,
            "/zeros" => {
                let mut gzip = GzEncoder::new(Vec::new(), Compression::best());
                gzip.write_all(&vec![0; number("n") as usize])?;
                full(out, "200 OK", "Content-Encoding: gzip\r\n", &method, &gzip.finish()?).await?
            }
            "/redirect-away" => {
                let port = out.local_addr()?.port();
                full(out, "302 Go", &format!("Location: http://localhost:{port}/echo\r\n"), &method, b"").await?
            }
            "/policy-redirect" => {
                if head.lines().any(|line| line.eq_ignore_ascii_case("Authorization: Bearer test-only")) {
                    POLICY_ORIGINS.fetch_add(1, Relaxed);
                    let port = out.local_addr()?.port();
                    full(out, "302 Go", &format!("Location: http://localhost:{port}/policy-target\r\n"), &method, b"moved").await?
                } else {
                    full(out, "400 Missing test authorization", "", &method, b"").await?
                }
            }
            "/policy-target" => {
                POLICY_TARGETS.fetch_add(1, Relaxed);
                if head.lines().any(|line| line.to_ascii_lowercase().starts_with("authorization:")) {
                    POLICY_TARGET_AUTHORIZATION.fetch_add(1, Relaxed);
                }
                full(out, "200 OK", "", &method, b"reachable").await?
            }
            "/policy-ledger" => {
                let ledger = format!("{} {} {}", POLICY_ORIGINS.load(Relaxed), POLICY_TARGETS.load(Relaxed), POLICY_TARGET_AUTHORIZATION.load(Relaxed));
                full(out, "200 OK", "", &method, ledger.as_bytes()).await?
            }
            "/loop" => full(out, "302 Go", "Location: /loop\r\n", &method, b"").await?,
            "/cookies" => full(out, "200 OK", "Set-Cookie: a=1; Path=/; Expires=Wed, 01 Jan 2200 00:00:00 GMT\r\nSet-Cookie: b=2; Path=/\r\n", &method, b"").await?,
            "/cut" => {
                out.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nonly this").await?;
                out.flush().await?;
                sleep(Duration::from_millis(50)).await;
                return Ok(());
            }
            "/hang-up" => return Ok(()),
            "/connections" => {
                let text = format!("{} {}", CONNECTIONS.load(Relaxed), PEAK.load(Relaxed));
                full(out, "200 OK", "", &method, text.as_bytes()).await?
            }
            _ => full(out, "404 Not Found", "", &method, b"").await?,
        }
        out.flush().await?;
    }
}

async fn full(out: &mut TcpStream, status: &str, headers: &str, method: &str, body: &[u8]) -> std::io::Result<()> {
    out.write_all(format!("HTTP/1.1 {status}\r\n{headers}Content-Length: {}\r\n\r\n", body.len()).as_bytes()).await?;
    if method != "HEAD" { out.write_all(body).await } else { Ok(()) }
}

async fn chunk(out: &mut TcpStream, data: &[u8]) -> std::io::Result<()> {
    out.write_all(format!("{:x}\r\n", data.len()).as_bytes()).await?;
    out.write_all(data).await?;
    out.write_all(b"\r\n").await
}
