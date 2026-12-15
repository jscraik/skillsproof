import AppKit
import SwiftUI

struct StatusBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    enum Prominence { case standard, strong }

    let text: String
    let tone: StatusTone
    var prominence: Prominence = .standard

    private var ink: Color {
        guard colorScheme == .light else { return tone.color }
        switch tone {
        case .warning: return .focusWarningInk
        case .advisory: return .focusInfoInk
        case .positive: return Color(red: 0.08, green: 0.46, blue: 0.20)
        case .danger: return Color(red: 0.72, green: 0.12, blue: 0.10)
        case .pending: return .secondary
        }
    }

    var body: some View {
        Text(text)
            .releaseFont(
                prominence == .strong ? 13 : 11,
                weight: .medium,
                design: .default,
                relativeTo: prominence == .strong ? .caption : .caption2
            )
            .foregroundStyle(ink)
            .monospacedDigit()
            .padding(.horizontal, prominence == .strong ? 8 : 6)
            .padding(.vertical, prominence == .strong ? 4 : 2)
            .background(tone.color.opacity(prominence == .strong ? 0.12 : 0.08))
            .clipShape(prominence == .strong ? AnyShape(RoundedRectangle(cornerRadius: 6)) : AnyShape(Capsule()))
            .overlay {
                if prominence == .strong {
                    RoundedRectangle(cornerRadius: 6).stroke(tone.color.opacity(0.75), lineWidth: 1)
                } else {
                    Capsule().stroke(tone.color.opacity(0.46), lineWidth: 1)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
    }
}

private struct ReleaseScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    init(_ size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension View {
    func releaseFont(
        _ size: CGFloat,
        weight: Font.Weight,
        design: Font.Design = .default,
        relativeTo style: Font.TextStyle
    ) -> some View {
        modifier(ReleaseScaledFont(size, weight: weight, design: design, relativeTo: style))
    }
}
