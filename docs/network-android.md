# LAN connections on Android

Use the `Network` product and, for certificate inspection, `Security`. The Flutter plugin registers the Android callbacks at library load. In a source build keep the Android static link flags shown in the example app. For the prebuilt archive use the supplied toolset.

- `NWPathMonitor()` reports the default route at registration, when Android switches networks and when it loses the route. A satisfied route does not guarantee that a particular server is reachable.
- `NWBrowser(for: .bonjour(type:domain:), using:)` reports added and removed services via Android NSD. Use a nil or local domain. Pass a result's service endpoint to `NWConnection` to resolve its address and port. Android NSD can report one instance on multiple interfaces. This bridge coalesces equal names and uses the first resolved address. Interface selection, peer-to-peer and TXT records are unsupported.
- `NWConnection` supports TCP, TLS and connected UDP. The TLS client requires TLS 1.2 or newer and checks the chain and host name by default. A custom verify block replaces both checks. It receives the actual leaf-first DER chain from the TLS engine. Returning false, missing the callback or waiting more than 30 seconds fails closed. Keep the callback queue free to run, including while the connection is pending. Use a pin established over a trusted channel and verify every connection.
- `NWListener` honors a required local host and port. Set the host to `.ipv4(.loopback)` for a listener intended only for the device.

## Permission

The plugin declares network-state access. An app that connects to LAN devices must opt in by declaring these permissions in its own main manifest.

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_LOCAL_NETWORK" />
```

On Android 17 and later for apps targeting API 37 or higher, the plugin requests the runtime `ACCESS_LOCAL_NETWORK` permission when browsing, looking up services or connecting to local addresses. Denied access produces `.waiting(.dns(kDNSServiceErr_PolicyDenied))` and a connection path with `.localNetworkDenied`. Cancel and start a new operation after permission changes. For Android 16 devices explicitly testing the legacy `RESTRICT_LOCAL_NETWORK` compatibility switch, declare `android.permission.NEARBY_WIFI_DEVICES` with `android:maxSdkVersion="36"` in the app. Android 16 without that declaration keeps the normal default behavior. See [Android local network permission](https://developer.android.com/privacy-and-security/local-network-permission).

## Gate 0

For a manual check, connect a real phone and a Mac to the same test network. Allow inbound connections on the test port. Use a disposable test certificate with its matching private key, outside the repository. Start the TLS fixture and advertise it in separate terminals.

```sh
openssl s_server -accept 18443 -cert "$TEST_CERT" -key "$TEST_KEY" -www
```

```sh
dns-sd -R "Network Gate" _swiftcheck._tcp local. 18443
```

After installing the Gate 0 debug app with the current Swift library and plugin, launch the optional check. For the regular APK use `dev.gate.gate0` in place of `dev.gate.gate0.speed`.

```sh
adb shell am start -S -W -n dev.gate.gate0.speed/dev.gate.gate0.MainActivity --es cold network
adb logcat --pid="$(adb shell pidof -s dev.gate.gate0.speed | tr -d '\r')" -v brief GATE:I swift_host:I '*:S'
```

Grant the LAN request if prompted. Expect `GATE G0 network PASS Swift=1` and `GATE G0 DONE 1/1` in the new process. The check waits for a route and a Bonjour result, resolves the service, rejects the first handshake, and accepts a fresh handshake only with the same DER leaf. It sends no application bytes. The initial certificate is used for this isolated fixture only. A network name cannot establish a production pin.

On a timeout, read the last `GATE network timeout step=` line. The steps are route, first Bonjour result, matching Bonjour result, then resolve, TCP connect and handshake for each attempt. Both connections resolve the service independently. A nonzero result count without a match means the advertised instance name differs from the fixture.

In a debug APK, the `swift_host` tag shows numbered NsdManager requests and callbacks without service names, addresses or TXT data. Look for `discoverServices`, then `onDiscoveryStarted`, then `onServiceFound`. If discovery starts but no result arrives, check the advertisement and multicast reachability. A start failure includes the Android error code. After a match, look for `resolveService` and `onServiceResolved` or `onResolveFailed` for each attempt.

A negative result identifies a timeout (-1), denied access (-2), discovery failure (-3), incorrect ready state (-4), waiting (-5), missing first certificate or handshake failure (-6), or failed second handshake (-7). Stop both fixture processes after the check.
