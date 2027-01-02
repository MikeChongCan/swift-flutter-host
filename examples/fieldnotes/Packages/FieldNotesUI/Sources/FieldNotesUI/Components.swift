import FieldNotesCore
import SwiftUI

/// The activity as a colored tile, the anchor of every row.
struct ActivityTile: View {
    let activity: Activity
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: activity.symbolName)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [activity.color.opacity(0.78), activity.color], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: size * 0.27)
            )
            .accessibilityHidden(true)
    }
}

struct RatingLabel: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...Entry.ratingRange.upperBound, id: \.self) { star in
                Image(systemName: star <= rating ? "star.fill" : "star")
                    .foregroundStyle(star <= rating ? Theme.star : Color.secondary.opacity(0.4))
            }
        }
        .font(.caption2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("\(rating) of 5 stars"))
    }
}

/// Stars to tap. Tapping the current value takes the rating away.
struct RatingControl: View {
    @Binding var rating: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...Entry.ratingRange.upperBound, id: \.self) { star in
                Button {
                    rating = rating == star ? 0 : star
                } label: {
                    Image(systemName: star <= rating ? "star.fill" : "star")
                        .font(.title2)
                        .foregroundStyle(star <= rating ? Theme.star : Color.secondary.opacity(0.5))
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .sensoryFeedback(.selection, trigger: rating)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("Rating"))
        .accessibilityValue(rating == 0 ? localized("Not rated") : localized("\(rating) of 5 stars"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: rating = min(rating + 1, Entry.ratingRange.upperBound)
            case .decrement: rating = max(rating - 1, Entry.ratingRange.lowerBound)
            @unknown default: break
            }
        }
    }
}

struct TagLabel: View {
    let tag: FieldNotesCore.Tag

    var body: some View {
        Text(tag.name)
            .font(.caption)
            .fontWeight(.medium)
            .lineLimit(1)
            .foregroundStyle(tag.color.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tag.color.color.opacity(0.14), in: Capsule())
    }
}

/// A choice that is on or off: a filter above the journal, a tag in the editor.
struct Chip: View {
    let title: String
    var systemImage: String?
    let color: Color
    let isOn: Bool
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline)
            .fontWeight(.medium)
            .foregroundStyle(isOn ? Color.white : color)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(isOn ? color : color.opacity(0.13), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Puts views beside each other and starts a new line when one does not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            // A name longer than the line shortens itself instead of running out of the card.
            if size.width > width { size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + line))
    }
}

extension View {
    /// Says what went wrong. A system shows an alert only from the page in front, so each sheet has its own.
    func problemAlert(_ store: FieldNotesStore, isCovered: Bool = false) -> some View {
        alert(
            localized("That did not work"),
            isPresented: Binding { store.problem != nil && !isCovered } set: { if !$0, !isCovered { store.problem = nil } },
            presenting: store.problem
        ) { _ in
            Button(localized("OK")) {}
        } message: { problem in
            Text(problem.text)
        }
    }
}

/// A number with its name below.
struct Metric: View {
    let value: String
    let name: String
    let systemImage: String
    var color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(color)
                // Symbols differ in height. Without this the values of one row do not line up.
                .frame(minHeight: 22)
            Text(value)
                .font(.title3)
                .fontWeight(.semibold)
                .monospacedDigit()
                .lineLimit(1)
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}
