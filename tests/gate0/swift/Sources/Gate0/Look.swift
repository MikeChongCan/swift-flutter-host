// What the backend can draw, on one page, to compare a phone with an iOS screenshot. The same file is built for iOS with Apple's SwiftUI
// (tests/gate0/ios/screenshot.sh), so it uses nothing else. All content is invented.
#if canImport(FlutterBackend)
import _SwiftUICore
#else
import SwiftUI
#endif

struct Look: View {
    @State private var taps = 0
    private let warm = [Color(.sRGB, red: 1, green: 0.8, blue: 0), Color(.sRGB, red: 0.9, green: 0.1, blue: 0.3)]
    private let navy = Color(.sRGB, red: 0.1, green: 0.2, blue: 0.5)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            shapes
            gradients
            clipAndOpacity
            pictures
            buttons
            list
        }
        .padding(16)
        // The same size on every phone.
        .frame(width: 360, height: 660, alignment: .top)
        .border(Color.gray)
    }

    private var shapes: some View {
        HStack(spacing: 16) {
            Rectangle().fill(navy).frame(width: 60, height: 60)
            Circle().stroke(navy, lineWidth: 6).frame(width: 60, height: 60)
            RoundedRectangle(cornerRadius: 14).fill(Color.orange).frame(width: 60, height: 60)
            Capsule().stroke(navy, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [8, 7])).frame(width: 80, height: 40)
        }
    }

    private var gradients: some View {
        HStack(spacing: 16) {
            LinearGradient(colors: warm, startPoint: .topLeading, endPoint: .bottomTrailing).frame(width: 60, height: 60)
            Circle().fill(RadialGradient(colors: warm, center: .center, startRadius: 5, endRadius: 30)).frame(width: 60, height: 60)
            Circle().fill(AngularGradient(colors: warm, center: .center)).frame(width: 60, height: 60)
            RoundedRectangle(cornerRadius: 10).stroke(LinearGradient(colors: warm, startPoint: .leading, endPoint: .trailing), lineWidth: 6).frame(width: 80, height: 40)
        }
    }

    private var clipAndOpacity: some View {
        HStack(spacing: 16) {
            stripes.clipShape(Circle())
            stripes.clipShape(RoundedRectangle(cornerRadius: 16))
            // The two overlap: each of them fades by itself, so the navy one shines through the orange one.
            ZStack(alignment: .topLeading) {
                Circle().fill(navy).frame(width: 40, height: 40)
                Circle().fill(Color.orange).frame(width: 40, height: 40).offset(x: 20, y: 20)
            }
            .frame(width: 60, height: 60, alignment: .topLeading)
            .opacity(0.5)
            Text("opacity 0.3").opacity(0.3)
        }
    }

    private var stripes: some View {
        VStack(spacing: 0) {
            navy
            Color.white
            Color.orange
        }
        .frame(width: 60, height: 60)
    }

    private var pictures: some View {
        HStack(spacing: 16) {
            Image(systemName: "star.fill").foregroundStyle(Color.orange)
            Image(systemName: "heart").font(.title)
            Image(systemName: "trash").font(.system(size: 28, weight: .bold)).foregroundStyle(Color.red)
            Image("flag")
            Image("flag").resizable().frame(width: 80, height: 30)
        }
        .frame(height: 44)
    }

    private var buttons: some View {
        HStack(spacing: 20) {
            Button("Taps \(taps)") { taps += 1 }
            Button("Delete", role: .destructive) { taps = 0 }
            Button {} label: { Label("Off", systemImage: "gearshape") }.disabled(true)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(0..<100) { row in
                    HStack {
                        Circle().fill(row.isMultiple(of: 2) ? navy : Color.orange).frame(width: 12, height: 12)
                        Text("Row \(row)")
                        Spacer()
                        Button("Tap") { taps += 1 }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                }
            }
        }
        .frame(height: 200)
        .background(Color(.sRGB, red: 0.95, green: 0.95, blue: 0.97))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
