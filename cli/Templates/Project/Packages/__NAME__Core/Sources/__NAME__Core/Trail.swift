public struct Trail: Identifiable, Hashable, Sendable {
    public let name: String
    public let kilometers: Int
    public let description: String

    public var id: String { name }

    public static let all = [
        Trail(name: "Pine Ridge", kilometers: 6, description: "Follow the ridge to the lookout."),
        Trail(name: "Lake Loop", kilometers: 2, description: "Walk around the lake on a flat path."),
        Trail(name: "Creek Path", kilometers: 4, description: "Cross the footbridge and follow the creek.")
    ]

    public static func shortestFirst(_ trails: [Trail]) -> [Trail] {
        trails.sorted { $0.kilometers < $1.kilometers }
    }
}
