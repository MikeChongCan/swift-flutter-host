#if os(Android)
import AndroidMedia
import CoreGraphics
import Foundation
import _SwiftUICore

public typealias VNConfidence = Float
public typealias VNRequestCompletionHandler = (VNRequest, (any Error)?) -> Void
public enum VNRequestTextRecognitionLevel: Int, Sendable { case accurate, fast }

public struct VNImageOption: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public final class VNRecognizedText: Sendable {
    public let string: String
    public let confidence: VNConfidence

    fileprivate init(_ text: String, confidence: VNConfidence) {
        self.string = text
        self.confidence = confidence
    }
}

public class VNObservation {
    public let confidence: VNConfidence

    fileprivate init(confidence: VNConfidence) { self.confidence = confidence }
}

public final class VNRecognizedTextObservation: VNObservation {
    public let boundingBox: CGRect
    private func corner(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        UnsupportedNotes.shared.add("VNRecognizedTextObservation: Android returns axis-aligned text line boxes")
        return CGPoint(x: x, y: y)
    }
    public var topLeft: CGPoint { corner(boundingBox.minX, boundingBox.maxY) }
    public var topRight: CGPoint { corner(boundingBox.maxX, boundingBox.maxY) }
    public var bottomLeft: CGPoint { corner(boundingBox.minX, boundingBox.minY) }
    public var bottomRight: CGPoint { corner(boundingBox.maxX, boundingBox.minY) }
    private let candidate: VNRecognizedText

    fileprivate init(_ candidate: VNRecognizedText, box: CGRect) {
        self.candidate = candidate
        self.boundingBox = box
        super.init(confidence: candidate.confidence)
    }

    public func topCandidates(_ maxCandidateCount: Int) -> [VNRecognizedText] {
        if maxCandidateCount > 1 {
            UnsupportedNotes.shared.add("VNRecognizedTextObservation.topCandidates: Android returns one candidate per line")
        }
        return maxCandidateCount > 0 ? [candidate] : []
    }
}

public class VNRequest {
    public let completionHandler: VNRequestCompletionHandler?
    // Only text requests can be constructed in this module.
    public fileprivate(set) var results: [VNRecognizedTextObservation]?

    fileprivate init(_ completionHandler: VNRequestCompletionHandler?) { self.completionHandler = completionHandler }
}

public final class VNRecognizeTextRequest: VNRequest {
    public var recognitionLevel: VNRequestTextRecognitionLevel = .accurate
    public var recognitionLanguages = ["en-US"]
    public var usesLanguageCorrection = true
    public var minimumTextHeight: Float = 1.0 / 32

    public init(completionHandler: VNRequestCompletionHandler? = nil) { super.init(completionHandler) }

    public func supportedRecognitionLanguages() throws -> [String] { ["en-US", "fr-FR", "zh-Hans"] }

    private func models() throws -> String {
        var models: [String] = []
        for language in recognitionLanguages {
            let name: String
            switch language.lowercased().replacingOccurrences(of: "_", with: "-") {
            case "en", "en-us", "en-gb", "en-ca": name = "eng"
            case "fr", "fr-fr", "fr-ca": name = "fra"
            case "zh", "zh-hans", "zh-cn", "zh-hans-cn", "zh-sg": name = "chi_sim"
            default: throw failure("language unavailable in offline models")
            }
            if !models.contains(name) { models.append(name) }
        }
        return models.isEmpty ? "eng" : models.joined(separator: "+")
    }

    private struct Line: Decodable {
        let text: String
        let confidence: Float
        let left, top, right, bottom: Int
    }

    fileprivate func read(_ image: CGImage) throws -> [VNRecognizedTextObservation] {
        guard (0...1).contains(minimumTextHeight) else { throw failure("minimumTextHeight outside 0...1") }
        if recognitionLevel == .fast {
            UnsupportedNotes.shared.add("VNRecognizeTextRequest.fast: Android uses one recognition model per language")
        }
        let (width, height, data) = image._textRaster()
        if width != image.width || height != image.height {
            UnsupportedNotes.shared.add("VNRecognizeTextRequest: large image sampled to 4 MiPixels or 8192 pixels per side")
        }
        let options: [String: Any] = ["width": width, "height": height, "languages": try models(),
                                      "correction": usesLanguageCorrection]
        guard let bytes = AndroidMedia.call("ocr.read", options, data: data),
              let lines = try? JSONDecoder().decode([Line].self, from: bytes) else {
            throw failure("offline recognition failed or models unavailable")
        }
        var found: [VNRecognizedTextObservation] = []
        for line in lines {
            guard line.left >= 0, line.top >= 0, line.right <= width, line.bottom <= height,
                  line.right > line.left, line.bottom > line.top, (0...100).contains(line.confidence) else {
                throw failure("invalid offline observation")
            }
            // The input is the exact crop supplied by the caller. Vision's origin is lower left.
            let box = CGRect(x: CGFloat(line.left) / CGFloat(width), y: CGFloat(height - line.bottom) / CGFloat(height),
                             width: CGFloat(line.right - line.left) / CGFloat(width),
                             height: CGFloat(line.bottom - line.top) / CGFloat(height))
            guard box.height >= CGFloat(minimumTextHeight) else { continue }
            let candidate = VNRecognizedText(line.text, confidence: line.confidence / 100)
            found.append(VNRecognizedTextObservation(candidate, box: box))
        }
        return found
    }
}

private func failure(_ message: String) -> NSError {
    UnsupportedNotes.shared.add("VNRecognizeTextRequest: \(message)")
    return NSError(domain: "Vision", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

public final class VNImageRequestHandler {
    private let image: CGImage

    public init(cgImage: CGImage, options: [VNImageOption: Any] = [:]) {
        image = cgImage
        if !options.isEmpty { UnsupportedNotes.shared.add("VNImageRequestHandler: Android ignores image options") }
    }

    /// Synchronous. Each request reports its error once, through its completion if provided.
    public func perform(_ requests: [VNRequest]) throws {
        var firstError: (any Error)?
        for request in requests {
            request.results = nil
            do {
                guard let text = request as? VNRecognizeTextRequest else { throw failure("unsupported request") }
                request.results = try text.read(image)
                request.completionHandler?(request, nil)
            } catch {
                if let complete = request.completionHandler { complete(request, error) }
                else if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }
}
#endif
