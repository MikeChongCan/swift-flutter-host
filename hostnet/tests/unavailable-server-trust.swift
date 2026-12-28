// This file must fail to type-check on Android and Linux with an unavailable diagnostic for both names.
import FoundationNetworking

func serverTrust(_ space: URLProtectionSpace) {
    _ = NSURLAuthenticationMethodServerTrust
    _ = space.serverTrust
}
