// Cross-check child dimensions directly. A hosting controller rounds its
// own fitting size up again, including values just over a pixel boundary.
import SwiftUI
import UIKit

struct Verify: Layout {
    var name: String
    var size: CGFloat
    var weight: UIImage.SymbolWeight
    var scale: UIImage.SymbolScale

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let config = UIImage.SymbolConfiguration(pointSize: size, weight: weight, scale: scale)
        let image = UIImage(systemName: name, withConfiguration: config)!
        let d = subviews[0].dimensions(in: .unspecified)
        let baseline = image.size.height - image.baselineOffsetFromBottom!
        let expected = [image.size.width, image.size.height, image.size.height / 2, baseline, baseline]
        let actual = [d.width, d.height, d[VerticalAlignment.center],
                      d[VerticalAlignment.firstTextBaseline], d[VerticalAlignment.lastTextBaseline]]
        if zip(actual, expected).contains(where: { abs($0 - $1) > 0.001 }) {
            print("mismatch", name, size, weight.rawValue, scale.rawValue, actual, expected)
        }
        return image.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
}

DispatchQueue.main.async {
    let weights: [(Font.Weight, UIImage.SymbolWeight)] = [
        (.ultraLight, .ultraLight), (.thin, .thin), (.light, .light), (.regular, .regular),
        (.medium, .medium), (.semibold, .semibold), (.bold, .bold), (.heavy, .heavy), (.black, .black),
    ]
    let scales: [(Image.Scale, UIImage.SymbolScale)] = [(.small, .small), (.medium, .medium), (.large, .large)]
    var count = 0
    for name in CommandLine.arguments.dropFirst() {
        for (font, weight) in weights {
            for (symbolScale, scale) in scales {
                for size: CGFloat in [8, 17, 28, 40, 60] {
                    autoreleasepool {
                        let view = Verify(name: name, size: size, weight: weight, scale: scale) {
                            Image(systemName: name).font(.system(size: size, weight: font)).imageScale(symbolScale)
                        }
                        let host = UIHostingController(rootView: view)
                        _ = host.sizeThatFits(in: CGSize(width: 500, height: 500))
                        count += 1
                    }
                }
            }
        }
    }
    print("Checked", count)
    exit(0)
}
RunLoop.main.run()
