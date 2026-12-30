# Web requests

On Windows, Foundation's own `URLSession` crashes inside its runtime (0xC000001D) or loses answers when many requests run. The runtime stays the
official one. `hostnet/` has a stand-in for `URLSession`: Swift on top, a small Rust library with its own threads below. Rust does not use
libdispatch. On Android and Linux `HostNet` keeps Foundation's transport and adds the APIs below. On Apple's systems it adds nothing.

**App files do not change.** They import `Foundation`. The build adds `-Xfrontend -import-module -Xfrontend HostNet`, as in
`tests/gate0/swift/Package.swift`. On Windows, if another import brings in FoundationNetworking's own `URLSession`, add a file to the app's
module with `import HostNet; typealias URLSession = HostNet.URLSession` (the same for the other types it uses).

A `URLProtocol` was tried first and is not enough: uploads from data, downloads with a delegate, credentials and progress need internal
parts of Foundation.

## How the Windows transport works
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

On Android and Linux, importing `SwiftUIPortability` adds `await session.allTasks` to FoundationNetworking.
It returns the same current-process snapshot as `getAllTasks`. Running uploads and downloads can be
identified and cancelled individually. FoundationNetworking omits suspended tasks, including requests
that have yet to start. Keep references to those tasks for cancellation. The async property warns at
compile time about this difference. See [background transfers](background-transfers.md) for relaunch limits.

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
`HostNet` adapts async `URLSession` delegate policies to the completion callbacks that FoundationNetworking invokes. Apps can use either version of a method. When a delegate implements both, Foundation calls its completion-handler version. On Android, `import SwiftUI` brings in the HostNet delegate protocols. For a target that imports only Foundation, use the HostNet compiler flags above. A file that directly imports `FoundationNetworking` must qualify `HostNet.URLSession` and its HostNet delegate protocols, or alias them in its target. A raw FoundationNetworking session bypasses these safeguards.

- Every HostNet session, including `shared`, checks redirects. A change of scheme, host or effective port strips Authorization from the proposed request and the delegate's replacement. An explicit Authorization default in `httpAdditionalHeaders` is moved onto initial requests so that Foundation cannot restore it on another origin. The transport's configuration omits this field.
- For an explicit HostNet task delegate, async data, upload and download calls create a separate session with the same configuration and delegate queue. This ensures FoundationNetworking asks the delegate before following a redirect. The task belongs to that transport session. Cancel the awaiting Swift task to stop the request. Calls without a per-request delegate keep the original session.
- The native session exposes a forwarding object as `delegate`. With the default serial delegate queue, it holds incoming body chunks and completion in memory while the response decision is pending. Allowing the response drains those chunks in order. Cancelling discards them and delivers a cancellation error. Use a serial delegate queue to preserve event order.
- Redirect, authentication, response, replacement body-stream and cache policies accept async implementations for events that FoundationNetworking delivers. Delayed requests need a background session and are unavailable on Android and Linux. Stream-resume callbacks with a body offset are unavailable.
- `bytes(for:)`, `bytes(from:)` and `lines`. Redirect, authentication and response policy go to the delegate of the request, or else to the session's. A response veto throws `URLError.cancelled` before exposing a byte sequence. Turning a byte stream into a download or stream task is reported and cancels the request.
  Different from Apple's: each call has a connection of its own, and a slow reader does not slow the server down. What has come and is not
  read yet waits in memory, so do not read a very large file slowly with it.
- `waitsForConnectivity`. Requests never wait for a network there: `false` is right, `true` is reported in the log once and changes nothing.

### Server trust

Ordinary HostNet sessions use the certificate validation provided by FoundationNetworking. Raw FoundationNetworking cannot provide a server trust challenge. For connections that **require a certificate pin**, use the separate `PinnedHTTPS` product in this package on Android or Linux. Import it alongside Foundation in the file that implements the delegate. Keep this file in a target without the automatic HostNet import, or qualify overlapping names with `PinnedHTTPS.`. This separation prevents unsupported methods from falling back to a transport that cannot call the verifier.

`URLSession(configuration: .ephemeral, delegate: policy, delegateQueue: nil)` supports `data(for:)` and an async `urlSession(_:didReceive:)` policy. Check `NSURLAuthenticationMethodServerTrust`, obtain `challenge.protectionSpace.serverTrust`, and compare the first certificate from `SecTrustCopyCertificateChain` using `SecCertificateCopyData` with a pre-established DER pin or its SHA-256 digest. Only return `(.useCredential, URLCredential(trust: trust))` for a match. The credential must belong to this handshake. The verifier owns all identity checks, including any name, expiry or issuer restrictions. Returning default handling refuses the connection. Obtain pins through a trusted channel.

Requests run on a worker with a fresh curl easy handle and an OpenSSL-compatible TLS verification callback. The Android SDK supplies curl and BoringSSL. Linux requires curl 7.85 or later built with OpenSSL, plus development headers. The client requires TLS 1.2 or newer and approval on that connection before sending HTTP. It refuses cleartext, proxies, streamed bodies and following redirects. A task delegate can veto a redirect to receive the original response. Allowing a redirect results in an error. There is no cookie jar or session cache. Responses are limited to 16 MiB and methods to GET, POST, PUT, PATCH and DELETE. Cancellation is cooperative during blocking network I/O.

For discovery, permission and TLS on a byte stream see [Network on Android](network-android.md).

## Checks
On Android and Linux use `hostnet-check 18080 only=portable-policy,bytes,stream,cancel`. The other checks exercise the Windows transport. `portable-policy` uses a local HTTP 302 from `127.0.0.1` to `localhost`, verifies that the destination is reachable, then checks that neither the vetoed request nor its Authorization header reaches there. It also checks cancellation through a response policy.

With Gate 0's Android artifacts built, run `tools/dev-android-phone gate0 <artifact directory>`. The `http-policy` check runs the same redirect cases and byte-stream cancellation from inside the app on the phone, using its bundled FoundationNetworking runtime.

`swiftc -typecheck hostnet/tests/unavailable-server-trust.swift` must fail with unavailable diagnostics on Linux. This guards the raw FoundationNetworking boundary. Separately, run `python3 hostnet/tests/pinning.py` on Linux for the pinned client. It creates temporary certificates, checks the accepted request body, rejects two different peers during the handshake, vetoes a cross-host redirect and refuses cleartext.

On Windows:
```
cd hostnet/rust && cargo build --release --lib --example server
cd .. && swift build -c release -Xlinker /LIBPATH:rust/target/release
rust/target/release/examples/server 18080
.build/release/hostnet-check 18080 online
.build/release/hostnet-check 18080 bursts ours 100 0.02
```
