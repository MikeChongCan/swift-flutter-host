# Web requests on Windows

Foundation's own `URLSession` crashes there inside its runtime (0xC000001D) or loses answers when many requests run. The runtime stays the
official one. `hostnet/` has a stand-in for `URLSession`: Swift on top, a small Rust library with its own threads below. Rust does not use
libdispatch. On Android and Linux `HostNet` passes Foundation on and adds the two things below. On Apple's systems it adds nothing.

**App files do not change.** They import `Foundation`. The build adds `-Xfrontend -import-module -Xfrontend HostNet`, as in
`tests/gate0/swift/Package.swift`. A file that imports `FoundationNetworking` by its name sees two `URLSession`; then one more file in the
app's own module settles it: `import HostNet; typealias URLSession = HostNet.URLSession` (the same for the other types it uses).

A `URLProtocol` was tried first and is not enough: uploads from data, downloads with a delegate, credentials and progress need internal
parts of Foundation.

## How it works
- One request: Swift gives it to Rust, Rust sends events back on its own thread, Swift hands them to the delegate queue.
- After the headers and after each piece Rust waits until Swift asks for more. So `suspend()`, a slow reader and a large download need no memory.
- `ended` comes exactly once and last, also after a cancel or a panic. After it Rust does not touch Swift's memory.
- A packed answer is unpacked in small parts, so a tiny answer that becomes huge waits for its reader too.
- TLS and its certificates are those of Windows. HTTP/1.1 and HTTP/2, the system's proxy.

## What works
Method, headers, body from data, file and stream; status and headers; pieces while they come (`bytes(for:)`, `lines`); cancel; both time
limits; redirects, also refused or changed by a delegate; cookies per session; gzip and deflate; `URLError` codes; upload and download
progress; data, upload and download tasks with a handler, a delegate or `await`; `suspend`; `waitsForConnectivity`; the app's own
`URLProtocol` classes; file URLs. `hostnet-check` proves each of them. The same checks run on a Mac against Apple's session.

## What is different from Apple's
- Nothing is cached. `returnCacheDataDontLoad` fails.
- An upload of a file that does not exist is an error. Apple's sends an empty body.
- `httpCookieAcceptPolicy = .never` is kept in an ephemeral session too. Apple's keeps cookies there.
- A redirect to another server also loses a `Cookie` header that the app has set, and `Authorization` and `Cookie` from
  `httpAdditionalHeaders`. Apple's sends those to every server.
- `suspend()` while a delegate decides about a redirect holds the next request back. Apple's goes on.
- The address of a folder is an error (`fileIsDirectory`). Apple's gives a list of the folder.
- An answer packed with zstd, or packed twice, is an error (`cannotDecodeRawData`). Apple's gives the packed bytes.
- A request's `timeoutInterval` of 60 seconds counts as not set, because Foundation does not say.

## What is missing
Left out, so code that uses it does not compile: background sessions, WebSocket, stream tasks, resume data, turning a data task into a
download. Compiles, but is never called: delegate methods for authentication challenges, metrics and `willCacheResponse`.
A body from a stream is read into memory before it is sent. Suspended HTTP/1.1 downloads keep their connections, so six of them (or
`httpMaximumConnectionsPerHost`) let other requests to the same host wait.
Not covered, still Foundation's own session: `Data(contentsOf:)` and `String(contentsOf:)` with a web address, the engine's `AsyncImage`,
and `dataTaskPublisher`.

## Android and Linux
Foundation's own session works there. `HostNet` adds what apps use of Apple's and it lacks:
- `bytes(for:)`, `bytes(from:)` and `lines`. Redirects and login questions go to the delegate of the request, or else to the session's.
  Different from Apple's: each call has a connection of its own, and a slow reader does not slow the server down. What has come and is not
  read yet waits in memory, so do not read a very large file slowly with it.
- `waitsForConnectivity`. Requests never wait for a network there: `false` is right, `true` is reported in the log once and changes nothing.

## Checks
On Android and Linux only `hostnet-check 18080 only=bytes,stream,cancel` is meant to pass: the other checks are for the stand-in on Windows.
```
cd hostnet/rust && cargo build --release --lib --example server
cd .. && swift build -c release -Xlinker /LIBPATH:rust/target/release
rust/target/release/examples/server 18080
.build/release/hostnet-check 18080 online
.build/release/hostnet-check 18080 bursts ours 100 0.02
```
