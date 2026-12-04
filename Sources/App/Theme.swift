import SwiftUI

/// FIGHT's brand: what makes the shared family look (Family/FamilyUI.swift) FIGHT rather than LIFT.
enum Brand {
    /// Fight red. LIFT's is blue; everything else is shared.
    static let accent = Color(red: 232 / 255.0, green: 38 / 255.0, blue: 46 / 255.0)
    /// Where "More" sections remember being open (kept from before, so nothing resets).
    static let moreKeyPrefix = "fight.advanced."
}

/// FIGHT's design system: one accent (red), dark-first surfaces, big rounded numbers.
/// Surfaces, type and components come from the shared family file.
enum Theme {
    /// The only accent colour: actions and "you" moments.
    static let red = Brand.accent
    static let canvas = FamilyTheme.canvas
    static let card = FamilyTheme.card
    static let raised = FamilyTheme.raised
    static let cardRadius = FamilyTheme.cardRadius

    static func number(_ size: CGFloat) -> Font { FamilyTheme.number(size) }
}

/// The old names, now the shared components.
typealias FightPrimaryButtonStyle = PrimaryButtonStyle
typealias AdvancedSection<Content: View> = MoreSection<Content>

/// One dot per round: filled when done, ringed for the current one.
struct RoundDots: View {
    let current: Int
    let total: Int?

    var body: some View {
        let count = min(max(total ?? current, current, 1), 12)
        HStack(spacing: 6) {
            ForEach(1...count, id: \.self) { i in
                Circle()
                    .fill(i < current ? Theme.red : Color.clear)
                    .overlay(Circle().strokeBorder(i <= current ? Theme.red : Color.secondary.opacity(0.4), lineWidth: 2))
                    .frame(width: 10, height: 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(total.map { "Round \(current) of \($0)" } ?? "Round \(current)")
    }
}
