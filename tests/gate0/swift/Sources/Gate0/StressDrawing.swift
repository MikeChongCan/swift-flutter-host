import Foundation
import SwiftUICharts
import _SwiftUICore

struct StressGrid: View {
    private let photos = (0..<200).map { StressPhoto(id: $0) }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Field photographs").font(.headline)
                        Text("\(photos.count) local images").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("First") { proxy.scrollTo(0, anchor: .top) }
                    Button("Last") { proxy.scrollTo(199, anchor: .bottom) }
                }
                .padding(.horizontal, 12)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 10)], spacing: 12) {
                        ForEach(photos) { photo in
                            VStack(alignment: .leading, spacing: 4) {
                                GeometryReader { geometry in
                                    photo.image.resizable().scaledToFill()
                                        .frame(width: geometry.size.width, height: 104)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .frame(height: 104)
                                Text("Print \(photo.id + 1)").font(.caption).lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
            }
            .padding(.top, 10)
            .background(stressPaper)
        }
    }
}

private struct StressPhoto: Identifiable {
    let id: Int
    let image: Image

    @MainActor init(id: Int) {
        self.id = id
        let width = 176 + id % 20 * 12
        let height = 148 + id / 20 * 13 + id % 7 * 11
        let file = _EncodedImage(data: StressPNG.landscape(id, width: width, height: height))!
        image = Image(_platformImage: PlatformImage(object: file, size: file.size))
    }
}

// Indexed-color PNG fixtures with deterministic terrain, texture and dimensions.
// Store the scanlines in DEFLATE blocks so generation needs no platform codec.
private enum StressPNG {
    static func landscape(_ id: Int, width: Int, height: Int) -> Data {
        let phase = Double(id) * 0.59
        let ridges = (0..<width).map { x in
            let u = Double(x) / Double(width)
            let far = Int(Double(height) * (0.32 + 0.07 * sin(u * 7 + phase) + 0.04 * sin(u * 21 - phase)))
            let shore = Int(Double(height) * (0.57 + 0.08 * sin(u * 6 - phase)))
            let near = Int(Double(height) * (0.80 + 0.10 * sin(u * 9 + phase)))
            return (far: far, shore: shore, near: near)
        }
        let size = UInt16(width + 1), inverted = ~size
        let blockSize = [byte(size), byte(size >> 8), byte(inverted), byte(inverted >> 8)]
        var zlib: [UInt8] = [0x78, 0x01]
        zlib.reserveCapacity((width + 6) * height + 6)
        var a: UInt32 = 1, b: UInt32 = 0
        for y in 0..<height {
            zlib.append(y == height - 1 ? 1 : 0)
            zlib.append(contentsOf: blockSize)
            zlib.append(0) // PNG filter: none.
            b += a
            for x in 0..<width {
                let ridge = ridges[x]
                let grain = (x * 13 ^ y * 7 ^ id * 19) & 7
                let index: Int
                if y < ridge.far {
                    index = y * 32 / height + grain / 2
                } else if y < ridge.shore {
                    index = 32 + (y - ridge.far) * 23 / (ridge.shore - ridge.far) + grain
                } else if y < ridge.near {
                    index = 64 + (y - ridge.shore) * 23 / (ridge.near - ridge.shore) + grain
                } else {
                    index = 96 + (y - ridge.near) * 23 / (height - ridge.near) + grain
                }
                zlib.append(UInt8(index))
                a += UInt32(index)
                b += a
            }
            a %= 65_521
            b %= 65_521
        }
        zlib.append(contentsOf: bigEndian(b << 16 | a))

        let green = id % 9 * 5, warmth = id % 13 * 4
        let tones = [(136 + warmth, 174 + green, 220), (89 + warmth, 123 + green, 141),
                     (35 + warmth, 126 + green, 171), (93 + warmth, 112 + green, 62)]
        let palette = tones.flatMap { red, green, blue in
            (0..<32).flatMap { light in
                [red, green, blue].map { UInt8(clamping: $0 + light * 2 - 19) }
            }
        }
        var data = Data([137, 80, 78, 71, 13, 10, 26, 10])
        appendChunk("IHDR", bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + [8, 3, 0, 0, 0], to: &data)
        appendChunk("PLTE", palette, to: &data)
        appendChunk("IDAT", zlib, to: &data)
        appendChunk("IEND", [], to: &data)
        return data
    }

    private static func byte(_ value: some FixedWidthInteger) -> UInt8 { UInt8(truncatingIfNeeded: value) }
    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [byte(value >> 24), byte(value >> 16), byte(value >> 8), byte(value)]
    }

    private static let crcTable = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { crc, _ in
            (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb88320)
        }
    }

    private static func appendChunk(_ type: String, _ payload: [UInt8], to data: inout Data) {
        func update(_ crc: UInt32, _ value: UInt8) -> UInt32 {
            (crc >> 8) ^ crcTable[Int(byte(crc) ^ value)]
        }
        let crc = payload.reduce(type.utf8.reduce(UInt32.max, update), update)
        data.append(contentsOf: bigEndian(UInt32(payload.count)))
        data.append(contentsOf: type.utf8)
        data.append(contentsOf: payload)
        data.append(contentsOf: bigEndian(~crc))
    }
}

private let stressPaper = Color(red: 241.0 / 255, green: 244.0 / 255, blue: 245.0 / 255)

struct StressChart: View {
    @State private var recent = false

    private struct Reading: Identifiable {
        let id: Int, minute: Int, station: String
        let passengers: Double
    }

    private static let stations = ["Harbor", "Market", "Museum", "Station"]
    private static let colors = [0x0b72c8, 0x008571, 0xca6a1f, 0x9047b8].map(stressColor)
    private static let readings = stations.enumerated().flatMap { series, station in
        (0..<240).map { minute in
            let t = Double(minute), phase = Double(series) * 1.7
            let trend = Double(20 + 24 * series) + 6 * sin(t / 18 + phase) + 4 * sin(t / 7.7 - phase)
            let noise = Double((minute * 23 + series * 17) % 15 - 7) * 0.37
            return Reading(id: series * 240 + minute, minute: minute, station: station, passengers: trend + noise)
        }
    }

    var body: some View {
        let visible = recent ? Self.readings.filter { $0.minute >= 160 } : Self.readings
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Transit boardings").font(.title2.bold())
                    Text("\(visible.count) readings").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(recent ? "Full range" : "Recent") { recent.toggle() }
            }
            Chart(visible) { reading in
                LineMark(x: .value("Minute", reading.minute), y: .value("Boardings", reading.passengers),
                         series: .value("Stop", reading.station))
                    .foregroundStyle(by: .value("Stop", reading.station))
                    .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }
            .chartForegroundStyleScale(domain: Self.stations, range: Self.colors)
            .chartXScale(domain: (recent ? 160 : 0)...239)
            .chartYScale(domain: 0...110)
            .frame(height: 300)
            .padding(12)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            Text("Boardings per minute at four stops").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(stressPaper)
    }
}

private func stressColor(_ rgb: Int) -> Color {
    Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
}

struct StressMap: View {
    @State private var selected: Int?
    @State private var transit = false

    private static let places = ["Elm Library", "Old Harbor", "North Market", "Cedar Park", "Rail Museum", "Canal Gate",
        "Ferry Pier", "Hill Square", "Birch School", "South Promenade", "Foundry Hall", "East Depot",
        "Garden Court", "Mill Bridge", "Maple Baths", "River Steps", "Town Hall", "Oak Workshop",
        "Swan Point", "Archive", "West Pier", "Quarry Park", "Gallery", "Observatory"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Harbor district").font(.title2.bold())
                    Text("Offline illustration").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(transit ? "Hide routes" : "Show routes") { transit.toggle() }
            }
            GeometryReader { geometry in
                let size = geometry.size
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in drawDistrict(&context, size: size) }
                    ForEach(Self.places.indices, id: \.self) { id in
                        Button { selected = id } label: {
                            Circle().fill(stressColor(id == selected ? 0xa33c2b : 0x285b72))
                                .overlay { Circle().stroke(.white, lineWidth: 2) }
                                .frame(width: 13, height: 13)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Self.places[id])
                        .accessibilityIdentifier("district-pin-\(id)")
                        .position(pin(id, size: size))
                    }
                    if let selected {
                        let anchor = pin(selected, size: size)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Self.places[selected]).font(.subheadline.bold())
                            Text("District landmark").font(.caption).foregroundStyle(.secondary)
                            Button("Close details") { self.selected = nil }
                        }
                        .padding(8)
                        .frame(width: 142, alignment: .leading)
                        .background(.white, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(stressColor(0xb8c7c9)) }
                        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                        .opacity(0.96)
                        .position(x: min(max(anchor.x, 75), size.width - 75), y: anchor.y < 105 ? anchor.y + 67 : anchor.y - 67)
                    }
                }
            }
            .frame(maxWidth: 760)
            .frame(height: 344)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            Text("Select a landmark to see its details").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(stressPaper)
    }

    private func pin(_ id: Int, size: CGSize) -> CGPoint {
        let column = Double(id % 5), row = Double(id / 5)
        let x = 0.11 + 0.19 * column + 0.016 * Double(id % 3 - 1)
        let y = 0.14 + 0.18 * row + 0.021 * Double(id % 4 - 1)
        return CGPoint(x: size.width * x, y: size.height * y)
    }

    private func drawDistrict(_ context: inout GraphicsContext, size: CGSize) {
        func path(_ coordinates: [(Double, Double)], closed: Bool = false) -> Path {
            var path = Path()
            for (index, (x, y)) in coordinates.enumerated() {
                let point = CGPoint(x: x * size.width, y: y * size.height)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            if closed { path.closeSubpath() }
            return path
        }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(stressColor(0xece8db)))
        for row in 0..<19 {
            for column in 0..<15 {
                let x = Double(column) / 15, y = Double(row) / 19
                let park = (row * 17 + column * 19) % 13 < 2
                let tile = path([(x + 0.004, y + 0.004), (x + 0.062, y + 0.006),
                                 (x + 0.060, y + 0.048), (x + 0.006, y + 0.049)], closed: true)
                let tint = park ? 0xb4cf9c : ((row + column).isMultiple(of: 3) ? 0xded7c7 : 0xe5dfd1)
                context.fill(tile, with: .color(stressColor(tint)))
            }
        }
        let river = path([(0.52, 0), (0.67, 0), (0.61, 0.23), (0.65, 0.40), (0.75, 0.58),
                          (0.72, 0.77), (0.64, 1), (0.51, 1), (0.61, 0.76), (0.62, 0.60),
                          (0.52, 0.42), (0.48, 0.25)], closed: true)
        context.fill(river, with: .color(stressColor(0x76b5d0)))
        let roads: [[(Double, Double)]] = [[(0, 0.31), (0.26, 0.34), (0.64, 0.31), (1, 0.25)],
            [(0, 0.70), (0.28, 0.64), (0.56, 0.68), (1, 0.73)], [(0.27, 0), (0.32, 0.36), (0.24, 1)],
            [(0.84, 0), (0.80, 0.41), (0.86, 0.73), (0.82, 1)]]
        for route in roads {
            let road = path(route)
            context.stroke(road, with: .color(stressColor(0xc6ad79)), lineWidth: 6)
            context.stroke(road, with: .color(stressColor(0xffe5a8)), lineWidth: 4)
        }
        if transit {
            let route = path([(0.08, 0.31), (0.31, 0.34), (0.34, 0.51), (0.46, 0.66), (0.84, 0.72), (0.85, 0.90)])
            context.stroke(route, with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            context.stroke(route, with: .color(stressColor(0x7f3c98)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
        context.draw(Text("NORTH BANK").font(.caption2.bold()).foregroundStyle(stressColor(0x45644a)),
                     at: CGPoint(x: size.width * 0.23, y: size.height * 0.07))
        context.draw(Text("HARBOR").font(.caption2.bold()).foregroundStyle(stressColor(0x295e76)),
                     at: CGPoint(x: size.width * 0.63, y: size.height * 0.94))
    }
}
