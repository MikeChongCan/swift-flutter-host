import FieldNotesCore
import SwiftUI

/// One place for the look. The colors are mid tones that hold on white and on black.
enum Theme {
    static let accent = Color(red: 0.16, green: 0.50, blue: 0.38)
    static let star = Color(red: 0.93, green: 0.64, blue: 0.16)
    static let corner: CGFloat = 16
}

extension Activity {
    var color: Color {
        switch self {
        case .hike: Theme.accent
        case .run: Color(red: 0.87, green: 0.42, blue: 0.22)
        case .ride: Color(red: 0.20, green: 0.47, blue: 0.80)
        case .paddle: Color(red: 0.10, green: 0.57, blue: 0.64)
        case .ski: Color(red: 0.42, green: 0.45, blue: 0.84)
        case .camp: Color(red: 0.68, green: 0.45, blue: 0.12)
        case .wildlife: Color(red: 0.62, green: 0.37, blue: 0.58)
        }
    }
}

extension TagColor {
    var color: Color {
        switch self {
        case .moss: Color(red: 0.36, green: 0.56, blue: 0.30)
        case .lake: Color(red: 0.18, green: 0.50, blue: 0.72)
        case .clay: Color(red: 0.76, green: 0.38, blue: 0.28)
        case .dusk: Color(red: 0.55, green: 0.40, blue: 0.72)
        case .sun: Color(red: 0.66, green: 0.46, blue: 0.06)
        case .stone: Color(red: 0.45, green: 0.48, blue: 0.52)
        }
    }
}

extension Appearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    /// The surface that Insights and the entry page put their numbers on.
    func card() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner))
    }
}
