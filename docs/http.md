# Web requests

On Windows, Foundation's own `URLSession` crashes inside its runtime (0xC000001D) or loses answers when many requests run. The runtime stays the
official one. `hostnet/` has a stand-in for `URLSession`: Swift on top, a small Rust library with its own threads below. Rust does not use
libdispatch. On Android and Linux `HostNet` keeps Foundation's transport for foreground HTTP and adds the APIs below. On Apple's systems it adds nothing.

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

## Limits of the Windows transport
Left out, so code that uses it does not compile: background sessions, WebSocket, stream tasks, resume data, turning a data task into a
download. Compiles, but is never called: delegate methods for authentication challenges, metrics and `willCacheResponse`.
A body from a stream is read into memory before it is sent. Suspended HTTP/1.1 downloads keep their connections, so six of them (or
`httpMaximumConnectionsPerHost`) let other requests to the same host wait.
Not covered, still Foundation's own session: `Data(contentsOf:)` and `String(contentsOf:)` with a web address, the engine's `AsyncImage`,
and `dataTaskPublisher`.

## Android and Linux

Swift 6.4.4 leaks a libcurl URL handle or its parts when FoundationNetworking compares a host.
`CCurlHost` replaces `CFURLSessionCurlHostIsEqual` at link time. The host match is case-sensitive
and excludes the user information and port. A malformed URL, missing host or allocation failure returns
false. The helper frees the host with `curl_free` and the handle with `curl_url_cleanup`.

While a request waits for a reply, Swift 6.4.4 can keep a CPU core busy by watching a socket
for writes after libcurl has switched to reading. The host asks FoundationNetworking to cancel
the old dispatch sources and register only the requested events. It also stops new registrations
during session cleanup. Remove the interest workaround when the pinned Swift release includes
[swift-corelibs-foundation #5669](https://github.com/swiftlang/swift-corelibs-foundation/pull/5669)
or an equivalent fix. Verify TLS shutdown separately.

On Linux, `HostNet` and the engine use the installed `libcurl.so.4`. Shared FoundationNetworking
resolves the original name in the app. Static Swift links use `--wrap` and also request `-lcurl`.
The text linker script in `hostnet/Support/Linux/Curl` directs that request to the same runtime.
The separate `PinnedHTTPS` product and the allocation test still need the libcurl development
package. Building every target in `hostnet` includes `PinnedHTTPS`.

Before upgrading Swift, run `tests/foundation/check-curl-host` and
`tests/foundation/check-waiting-request` on Linux with and without the hooks. The second check uses
Node.js and OpenSSL for local test servers. Set `STRESS_RUNS=20` for 20 rounds of 9,000 requests
per link mode. Check the Android SDK's `lib_CFURLSessionInterface.a` for
each ABI. The build checks the compiler version in `hostnet/Package.swift` and the Android library
hashes in `tools/android-link.py`. Remove the URL helper when the SDK releases the URL and all its parts.

- A foreground download task lends its temporary file to the completion handler or download delegate. Read or move it before returning. The host removes that file after delivery. A file moved to a new location and a different file put at the original name both stay. With `await session.download`, the caller owns the returned file and must remove it.
- Async uploads from Data and files use the native upload task with a delegate. The adapter reports bytes sent from the transport. An uploaded file must exist and be readable. A normal file upload sends `application/octet-stream` unless the request specifies a content type.
- `streamTask(withHostName:port:)` opens a TCP connection. Queue reads and writes on the task, close either side of the connection, or call `startSecureConnection()` to use system-verified TLS. `captureStreams()` and removing TLS are unavailable.
- `webSocketTask(with:)` supports text and binary messages, fragmented input, subprotocol negotiation, ping/pong and close frames over `ws` or `wss`. The client verifies the upgrade and enforces `maximumMessageSize`. It rejects redirects, extensions and live authentication. Android enforces the app's cleartext network policy. Stream and WebSocket socket tasks require the Flutter Android host's JNI registration.
- On Android, [background URLSession](background-transfers.md) uses WorkManager for durable download and file upload tasks.

`HostNet` adapts async `URLSession` delegate policies to the completion callbacks that FoundationNetworking invokes. Apps can use either version of a method. When a delegate implements both, Foundation calls its completion-handler version. On Android, `import SwiftUI` brings in the HostNet delegate protocols. For a target that imports only Foundation, use the HostNet compiler flags above. A file that directly imports `FoundationNetworking` must qualify `HostNet.URLSession` and its HostNet delegate protocols, or alias them in its target. A raw FoundationNetworking session bypasses these safeguards.

- Every HostNet session, including `shared`, checks redirects. A change of scheme, host or effective port strips Authorization from the proposed request and the delegate's replacement. An explicit Authorization default in `httpAdditionalHeaders` is moved onto initial requests so that Foundation cannot restore it on another origin. The transport's configuration omits this field.
- Async data, download, upload and byte stream calls run on the session that created them. Redirect callbacks use its delegate queue and the policy for that task. Simultaneous tasks have distinct identifiers. The session lists the running requests, waits for them on `finishTasksAndInvalidate()` and cancels them on `invalidateAndCancel()`. The session releases its delegate when it delivers the final invalidation callback. The shared session ignores both invalidation calls.
- The native session exposes a forwarding object as `delegate`. With the default serial delegate queue, it holds incoming body chunks and completion in memory while the response decision is pending. Allowing the response drains those chunks in order. Cancelling discards them and delivers a cancellation error. Use a serial delegate queue to preserve event order.
- A response delegate must answer once. The host waits for outstanding response decisions and task completions before it reports session invalidation. If cancellation comes first, a later approval discards the buffered data and the task reports cancellation. The host ignores a redirect answer after cancellation.
- Redirect, authentication, response, replacement body-stream and cache policies accept async implementations for events that FoundationNetworking delivers. Delayed requests need a background session and are unavailable on Android and Linux. Stream-resume callbacks with a body offset are unavailable.
- `bytes(for:)`, `bytes(from:)` and `lines`. Redirect, authentication and response policy go to the delegate of the request, or else to the session's. A response veto throws `URLError.cancelled` before exposing a byte sequence. Turning a byte stream into a download or stream task is reported and cancels the request.
  A slow reader does not slow the server down. Unread bytes wait in memory. Use a download task for a large file.
- In a foreground configuration, setting `waitsForConnectivity` to `true` logs an unsupported-setting diagnostic. Android background transfers wait for WorkManager's network constraints.

### Redirects and task controls

Cancelling before a redirect answer prevents the next request. If the delegate suspends a task, only the caller resumes it. The host submits the answer on the same serial queue that FoundationNetworking uses to cancel the task. Reading the public task state on the delegate queue can miss a cancellation that is already waiting.

On Swift 6.4.4 the task's queue is an internal field called `workQueue`. HostNet looks it up by name and type with Swift reflection. If the runtime lacks that field, the host logs the problem and cancels the redirect. When upgrading Swift, check the queue ordering and run `hostnet-check 18080 only=redirect-late,redirect-race,download-controls` against the local test server.

HostNet serializes `suspend()`, `resume()` and `cancel()` on its foreground download tasks, including cancellation by session invalidation. Data tasks, uploads and byte streams expose FoundationNetworking tasks directly. On those tasks, use one serial queue for your controls, including `invalidateAndCancel()`. Swift 6.4.4 can crash in `stopLoading()` if another thread cancels a task during `suspend()`. For a task that can also be cancelled by an async caller, avoid suspending it directly.

### Interrupted foreground downloads

HostNet writes incoming data to a private file. Task lists and callbacks show the same download task. Cancellation, a failed transfer or a failed write discards the partial file. A write error takes precedence over the cancellation it causes. If a suspended request restarts with a fresh response, the download starts again at byte zero. FoundationNetworking cannot produce resume data for a cancelled task.

HostNet opens the private directory before trying to create it. If a directory or file operation prevents creation, the task returns `URLError.cannotCreateFile`. Its `NSUnderlyingErrorKey` contains a POSIX error with the operation in `NSDebugDescriptionErrorKey`. The log includes the step and error number without the path. An owner mismatch reports `EPERM` and excessive directory permissions report `EACCES`.

The first time a process opens a download file, HostNet checks its own temporary directory for abandoned `download-<UUID>.partial` files. Creation and recovery use a directory lock. An active transfer holds a separate lock on its file. Recovery skips locked files, symbolic links and unrelated names. A successful download leaves this directory before the caller receives it. Recovery never removes a completed file or guesses which generic `.tmp` files belong to older versions of FoundationNetworking. Android background transfers use their own [delivery ledger](background-transfers.md).

While a download is active, HostNet slows incoming work when 64 callbacks are outstanding. This is a soft limit. The transport stops waiting after 2 ms so that a callback can use it. Keep callbacks short. A blocked or suspended queue can still accumulate data.

If the app supplies a delegate queue, HostNet starts forwarding callbacks in order when the session creates its first foreground download. This keeps file chunks in wire order even on a concurrent queue. Callbacks still run on the supplied queue and its concurrency setting stays unchanged. From then on, `session.delegateQueue` returns HostNet's serial forwarding queue. Keep the original reference to manage the supplied queue. Sessions that never create a foreground download keep their original queue.

### Server trust

Ordinary HostNet sessions use the certificate validation provided by FoundationNetworking. Raw FoundationNetworking cannot provide a server trust challenge. For connections that **require a certificate pin**, use the separate `PinnedHTTPS` product in this package on Android or Linux. Import it alongside Foundation in the file that implements the delegate. Keep this file in a target without the automatic HostNet import, or qualify overlapping names with `PinnedHTTPS.`. This separation prevents unsupported methods from falling back to a transport that cannot call the verifier.

`URLSession(configuration: .ephemeral, delegate: policy, delegateQueue: nil)` supports `data(for:)` and an async `urlSession(_:didReceive:)` policy. Check `NSURLAuthenticationMethodServerTrust`, obtain `challenge.protectionSpace.serverTrust`, and compare the first certificate from `SecTrustCopyCertificateChain` using `SecCertificateCopyData` with a pre-established DER pin or its SHA-256 digest. Only return `(.useCredential, URLCredential(trust: trust))` for a match. The credential must belong to this handshake. The verifier owns all identity checks, including any name, expiry or issuer restrictions. Returning default handling refuses the connection. Obtain pins through a trusted channel.

Requests run on a worker with a fresh curl easy handle and an OpenSSL-compatible TLS verification callback. The Android SDK supplies curl and BoringSSL. Linux requires curl 7.85 or later built with OpenSSL, plus development headers. The client requires TLS 1.2 or newer and approval on that connection before sending HTTP. It refuses cleartext, proxies, streamed bodies and following redirects. A task delegate can veto a redirect to receive the original response. Allowing a redirect results in an error. There is no cookie jar or session cache. Responses are limited to 16 MiB and methods to GET, POST, PUT, PATCH and DELETE. Cancellation is cooperative during blocking network I/O.

For discovery, permission and TLS on a byte stream see [Network on Android](network-android.md).

## Checks
On Linux use `hostnet-check 18080 only=portable-policy,bytes,stream,cancel,upload,upload-completion,streamed-upload,download,moved-download,redirect-late,decision-cancel,decision-order,cancel-race,dropped-stream,owned-callbacks,owned-identities,owned-finish,owned-stream,owned-requests,release-delegate`. Run `python3 tests/sockets.py .build/debug/hostnet-check` from `hostnet` to test TCP and the WebSocket protocol against local peers, including verified TLS. The other checks exercise the Windows transport. `portable-policy` uses a local HTTP 302 from `127.0.0.1` to `localhost`, verifies that the destination is reachable, then checks that neither the vetoed request nor its Authorization header reaches there. It also checks cancellation through a response policy.

With the local example server running on port 18080, run `python3 tests/downloads.py .build/debug/hostnet-check 18080` from `hostnet` on Linux. It checks interrupted transfers, disk write failure, cancellation, pause and resume, concurrent callbacks, and recovery while another process still owns a partial file.

With Gate 0's Android artifacts built, run `tools/dev-android-phone gate0 <artifact directory>`. The `http-policy` check runs the redirect and byte-stream checks plus uploads, a WebSocket, and WorkManager transfers inside the app on the phone.

`swiftc -typecheck hostnet/tests/unavailable-server-trust.swift` must fail with unavailable diagnostics on Linux. This guards the raw FoundationNetworking boundary. Separately, run `python3 hostnet/tests/pinning.py` on Linux for the pinned client. It creates temporary certificates, checks the accepted request body, rejects two different peers during the handshake, vetoes a cross-host redirect and refuses cleartext.

On Windows:
```
cd hostnet/rust && cargo build --release --lib --example server
cd .. && swift build -c release -Xlinker /LIBPATH:rust/target/release
rust/target/release/examples/server 18080
.build/release/hostnet-check 18080 online
.build/release/hostnet-check 18080 bursts ours 100 0.02
```
