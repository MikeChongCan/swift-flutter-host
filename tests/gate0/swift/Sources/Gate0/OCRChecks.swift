#if os(Android)
import CHost
import Foundation
import ImageIO
import Vision
import _SwiftUICore

func checkOCR() async {
    var passed = 0, total = 0
    func check(_ name: String, _ value: Bool) {
        total += 1
        if value { passed += 1 }
        sf_log("GATE ocr \(name) \(value ? "PASS" : "FAIL")")
    }
    defer { sf_log("GATE ocr DONE \(passed)/\(total)") }

    func picture(_ encoded: String) -> CGImage? {
        guard let bytes = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              let source = CGImageSourceCreateWithData(bytes, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
    guard let latin = picture(latinSample), let chinese = picture(chineseSample) else {
        check("input", false)
        return
    }

    let cornerNote = "VNRecognizedTextObservation: Android returns axis-aligned text line boxes"
    _ = UnsupportedNotes.shared.take()
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["en-US", "fr-FR"]
    request.usesLanguageCorrection = false
    request.minimumTextHeight = 0
    let handler = VNImageRequestHandler(cgImage: latin, options: [:])
    do {
        try handler.perform([request])
        guard let line = request.results?.first, let best = line.topCandidates(1).first else {
            check("latin-line", false)
            return
        }
        check("english", best.string.contains("OPEN") && best.string.contains("824"))
        check("confidence", best.confidence > 0 && best.confidence <= 1)
        check("ordinary-box", line.boundingBox.width > 0 && !UnsupportedNotes.shared.take().contains(cornerNote))
        check("bounds", line.topLeft.x < 0.1 && line.topLeft.y > 0.8 && line.bottomRight.y > 0.6
              && line.bottomRight.x > 0.8 && line.topRight.y > line.bottomLeft.y && line.boundingBox.height > 0.15)
        check("corner-limit", UnsupportedNotes.shared.take().contains(cornerNote))
        request.recognitionLanguages = ["fr-FR"]
        request.usesLanguageCorrection = true
        try handler.perform([request])
        check("french", request.results?.first?.topCandidates(1).first?.string.contains("CAFÉ") == true)

        var callbacks = 0
        var bottomLine = false
        let second = VNRecognizeTextRequest { finished, error in
            callbacks += 1
            guard error == nil, let line = finished.results?.first, let text = line.topCandidates(1).first else { return }
            bottomLine = text.string.replacingOccurrences(of: " ", with: "").contains("中文")
                && line.topRight.y < 0.5 && line.bottomLeft.y > 0.1
        }
        second.recognitionLanguages = ["zh-Hans", "en-US"]
        second.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: chinese).perform([second])
        check("chinese-completion", callbacks == 1 && bottomLine)

        request.minimumTextHeight = 0.6
        try handler.perform([request])
        check("height-filter", request.results?.isEmpty == true)
        request.recognitionLanguages = ["zz"]
        do {
            try handler.perform([request])
            check("unavailable-language", false)
        } catch {
            check("unavailable-language", request.results == nil)
        }
    } catch {
        check("recognition", false)
    }
}

// Synthetic 500 × 200 monochrome PNGs. "OPEN CAFÉ 824" near the top, "中文文字识别" near the bottom.
private let latinSample = """
iVBORw0KGgoAAAANSUhEUgAAAfQAAADIAQAAAAA2Yi5FAAADH0lEQVR42u2XPY7bRhTHfzNLLFkEEMvtyCPkBKZyEx8hB7BXk42Q
2gdIsUUOQgE5wB5h3KWcDVxQBs1/ClISv5Q1oC6ZAQSBI/7eezPvU0bcsl4tt63IRz7yb65jeaP+G/nm1vNvr+yb76s/n4vb6o+5
0f6rr5n/RP38ZcU9n8vvEiBJLaka2AkovBQkiTupSyVgBxSSjBQ2kjY6rWABvvAV4FMv0QHwjW+LJJDj5e8V+wPqxQBQMzw4unYa
xM9sBZrzz5VzQDd+ORR1PdMfCILt9D1JMvJVUwmlknyhIKneNYWaOylV/5HqD2mb+krN7PyyPPiz4QQADi4J8G6s6vAE2YNfnj8h
CUDpJj/Yedpb07Z5Mk1mC3RZLyYf57qDhmYW3Y7ShsHAkf58IrO/8wRz9uWwklNkzfi2nOSnA1AG7dmkaR2xK/H/4bJ1ds/vhKkB
cA/w57/nT3US8n5WNlowbnYoCzTblVKbA/isXsmYbEV/N7+AlfWOPXT55FLssr7mF502GUeLPmYAXXnl/KFXnF2YqfU/7nNoaa/V
H8/RmO3c40djh/2M99CUk+sa8z8N0CW+nA2T/K0hbBf3P2THyVn2WrMKvIB3r9fsX8ZCZsayfNtAjb/G/0Aq1ZjzBQkgVdfvc7hr
4depmvHDz8P346U9TALwNx5RMgnfEV9pLW7aWfZ8zabhZVc8XbESlEPcNjlH8+oW/PgcpzrkFyIKQrms32tJYgP80Vaa/+S3b/e/
vL7erg5und+Pve4v9zWfO55W+mfi0SzQMA3sm+W0kIC0cfP+RTavk+0g8/KqafBdtqLfNtNrticuuEmtaKkXBdUCpqXN58NSx0LX
I09tuTY/dPy1GBYq9yWf+VYfEw4mX/K77XPv1qMx+WB7+fxSnhtFv7/dr8yhkuRBTSUJ2HiplhRgd5CaIh32JU8RYLOcP/KV+TAD
V196FsDDyhRt+8S/X3SAe+6w524OQGrq9flJrtJi1YXeXsHE/++Rj3zkIx/5yEc+8pGPfOQjH/nIRz7ykY985CMf+chHPvKRj3zk
Ix/5yEc+8v9r/h8AYZEPdSafWQAAAABJRU5ErkJggg==
"""
private let chineseSample = """
iVBORw0KGgoAAAANSUhEUgAAAfQAAADIAQAAAAA2Yi5FAAACvklEQVR42u2awW7aQBCGvzFusFSk7DGHSrhSHyDHnIrVp+iRR0hv
rZQ0Js0D8ARVHsXkCfIAPZhbjhD1YBBhejAOBhHbwKGX2ctilm9ndnbm37WEKMe0qcdxzXjjjTfeeOONN95444033njjjTfeeOON
N95444033njjjTd+i78FQGMAnvKHCFg05PPuOQHgAwDz9VQA3B3i/+/1R7+eD/IuXwUp0GMgclj8fIAQgBeRqAm/cnH120nJl4b2
UwCWwFj8qTjcsfuftDSF3kKDWn4g/liCmUhPpHA7SLdiu6/9cNVLlf8DuZbtiVRVwU+OW39rj/jdjHTRzdqLro40PqT+wgMq0gNo
6y9N/r9+KIsQmPAAjEQCpqttG/lNeLe905PD/e9Wp81uPt+1DICeZuss0DfDu2k/i0pSlZ1xmu5jf1N+eOy/jsyiSpV5LdZvlDQ3
0j33z2cSA1Fe61rO/Wb21/KzHnoRtKF9jzFAuHRVirHD/ky4lmWRL7qRTgBTx7CBfckeANxVCAPxxuLtm3/lBCpUQbUxf+UDBMl2
tE8ny0b1/5KH7DE+sP4jB+ALcKPLri631lLH7xCwooRP6/jPu8f/zLmvEgIP4Pvq4f4JYF5W30R7l1UysFn/83z77ktfZWlWJHYd
P/M0Bobh+taiPh8XADKp55/exUPQ+OuspAmT6Cc8NDs/zqJneJa711MTXBpHVbeIEj+lf64e7qTFuJggDUco6jfhh8QdvBkBydqB
6JYwXgZN+H6LFv4J55wTrWQkufFxyV93+9YayuvvQBJAQod4pQyyDAjSxzDKpaWSd5dwgbShFRe1/GXhgDBq4n8rhvaQC+BHUQ2f
shAfFxO6oE4/OwB9EuCkkG83A8L3hMnU1evv5tUlBgKJ8BLoIrtzWGoOCZXj/n8o9v5kvPHGG2+88cYbv9H+AWsmwl4huDD/AAAA
AElFTkSuQmCC
"""
#endif
