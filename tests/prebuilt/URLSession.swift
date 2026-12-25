// The engine's `import SwiftUI` brings Foundation's own `URLSession` too, so a file with it sees two. This settles it for the module (docs/http.md).
import HostNet

typealias URLSession = HostNet.URLSession
