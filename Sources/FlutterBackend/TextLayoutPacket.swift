import Foundation
import _SwiftUICore

enum LayoutMeasurePacket {
    static let selector: Float = -2
    static let maximumCodeUnits = 4096
    private static let headerWords = 3, lineWords = 6, clusterWords = 8

    static func capacity(codeUnits: Int) -> Int { headerWords + (codeUnits + 1) * lineWords + codeUnits * clusterWords }

    static func decode(_ data: UnsafeBufferPointer<Float>) -> TextLayoutMeasurement? {
        guard data.count >= headerWords, let lines = Int(exactly: data[0]), let clusters = Int(exactly: data[1]),
              lines >= 0, lines <= maximumCodeUnits + 1, clusters >= 0, clusters <= maximumCodeUnits,
              data[2] == 0 || data[2] == 1 else { return nil }
        let limit = headerWords + lines * lineWords + clusters * clusterWords
        guard limit <= data.count, data.prefix(limit).allSatisfy(\.isFinite) else { return nil }
        let measuredLines = (0..<lines).map { line in
            let index = headerWords + line * lineWords
            return TextLayoutMeasurement.Line(origin: CGPoint(x: CGFloat(data[index]), y: CGFloat(data[index + 1])),
                                              width: CGFloat(data[index + 5]), ascent: CGFloat(data[index + 2]),
                                              descent: CGFloat(data[index + 3]), leading: CGFloat(data[index + 4]))
        }
        var measuredClusters: [TextLayoutMeasurement.Cluster] = []
        for cluster in 0..<clusters {
            let index = headerWords + lines * lineWords + cluster * clusterWords
            guard let row = Int(exactly: data[index]), (0..<lines).contains(row),
                  let start = Int(exactly: data[index + 1]), let end = Int(exactly: data[index + 2]),
                  start >= 0, start < end, end <= maximumCodeUnits else { return nil }
            let bounds = CGRect(x: CGFloat(data[index + 4]), y: CGFloat(data[index + 5]),
                                width: CGFloat(data[index + 6]), height: CGFloat(data[index + 7]))
            measuredClusters.append(.init(line: row, range: start..<end, bounds: bounds,
                                          direction: data[index + 3] == 0 ? .leftToRight : .rightToLeft))
        }
        return TextLayoutMeasurement(lines: measuredLines, clusters: measuredClusters, isTruncated: data[2] != 0)
    }
}
