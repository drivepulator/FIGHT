import SwiftUI
import UIKit

// The family look, shared by LIFT, FIGHT and FEAST. This file is identical in all three apps:
// LIFT holds the original, and scripts/sync-family-ui.sh copies it into FIGHT and FEAST.
// Never edit the copies. Each app supplies its own `Brand` (accent colour, storage prefix)
// in its Theme.swift; everything else here is the same everywhere.

// MARK: - Surfaces and type

enum FamilyTheme {
    /// Page background: dark grey (not pure black) in dark mode.
    static let canvas = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 18 / 255.0, green: 18 / 255.0, blue: 18 / 255.0, alpha: 1)
            : .systemGroupedBackground
    })
    /// Cards sitting on the canvas.
    static let card = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 30 / 255.0, green: 30 / 255.0, blue: 30 / 255.0, alpha: 1)
            : .secondarySystemGroupedBackground
    })
    /// Controls sitting on a card or a sheet.
    static let raised = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 38 / 255.0, green: 38 / 255.0, blue: 38 / 255.0, alpha: 1)
            : .tertiarySystemGroupedBackground
    })

    static let cardRadius: CGFloat = 18
    static let controlRadius: CGFloat = 14
    /// Height of the tab bar above the home indicator, for content margins.
    static let tabBarHeight: CGFloat = 62

    /// Big numbers: rounded, heavy, fixed-width digits so clocks don't jitter.
    static func number(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy, design: .rounded).monospacedDigit()
    }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: - Buttons

/// The one main action on a screen: full width, accent, at least 52 pt tall.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Brand.accent

    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, tint: tint)
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(tint.opacity(configuration.isPressed ? 0.8 : 1),
                            in: RoundedRectangle(cornerRadius: FamilyTheme.controlRadius, style: .continuous))
                .opacity(isEnabled ? 1 : 0.5)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .contentShape(Rectangle())
        }
    }
}

/// A quieter full-width button for the second choice on a screen.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(FamilyTheme.raised.opacity(configuration.isPressed ? 0.7 : 1),
                        in: RoundedRectangle(cornerRadius: FamilyTheme.controlRadius, style: .continuous))
    }
}

/// Press and hold to end, so a sweaty hand or a glove can't stop a session by accident.
/// `height` of 90 or more gives the tall version with a hint under the countdown.
struct HoldToEndButton: View {
    var title = "Hold to finish"
    var icon = "flag.checkered"
    var height: CGFloat = 56
    var tint: Color = Brand.accent
    var accessibilityName = "Finish workout"
    let action: () -> Void

    /// The countdown lives outside the looks, so redraws can't reset it.
    @StateObject private var hold = HoldCountdown(seconds: 3)
    /// True while a finger is on the button. Resets by itself when the touch ends or is cancelled.
    @GestureState private var pressing = false
    @State private var progress: CGFloat = 0

    private var tall: Bool { height >= 90 }

    var body: some View {
        // Every piece is always there; holding only fades between them, so nothing is created
        // or removed under your finger (that cancels the touch).
        ZStack {
            Group {
                if tall {
                    VStack(spacing: 10) {
                        Image(systemName: icon).font(.system(size: 32, weight: .bold))
                        Text(title).font(.title3.weight(.bold))
                    }
                } else {
                    Label(title, systemImage: icon).font(.headline)
                }
            }
            .opacity(hold.isHolding ? 0 : 1)

            VStack(spacing: 2) {
                Text("\(hold.remaining ?? hold.seconds)")
                    .font(FamilyTheme.number(tall ? 48 : 28))
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.default, value: hold.remaining)
                Text("Let go to keep going")
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .opacity(tall ? 1 : 0)
                    .frame(height: tall ? nil : 0)
            }
            .opacity(hold.isHolding ? 1 : 0)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        // The fill sits behind the label at the label's own size, so the button never grows.
        .background(alignment: .leading) {
            GeometryReader { g in
                tint.opacity(0.4).frame(width: g.size.width * progress)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(tint, lineWidth: 2.5))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // A fixed touch layer on top: the press lands here and this layer never changes.
        .overlay {
            Color.clear
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($pressing) { _, state, _ in state = true })
        }
        .onChange(of: pressing) { _, isPressing in
            if isPressing {
                hold.onComplete = action
                hold.press()
                withAnimation(.linear(duration: Double(hold.seconds))) { progress = 1 }
            } else {
                hold.release()
                withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
            }
        }
        .onChange(of: hold.completions) { _, _ in progress = 0 }
        // A firm tap on every second of the countdown, and a success buzz when it ends.
        .sensoryFeedback(trigger: hold.remaining) { _, new in
            guard let new else { return nil }
            return .impact(weight: .heavy, intensity: new == 1 ? 1.0 : 0.75)
        }
        .sensoryFeedback(.success, trigger: hold.completions)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityHint("Press and hold for \(hold.seconds) seconds")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

// MARK: - Cards and sections

/// The standard rounded card used across the app.
struct CardBackground: ViewModifier {
    var tint: Color? = nil
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((tint ?? FamilyTheme.card).opacity(tint == nil ? 1 : 0.12),
                        in: RoundedRectangle(cornerRadius: FamilyTheme.cardRadius, style: .continuous))
    }
}

extension View {
    func card(tint: Color? = nil) -> some View { modifier(CardBackground(tint: tint)) }
}

/// A card with its content stacked: `Card { SectionTitle("Sets"); … }`.
struct Card<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }.card()
    }
}

/// Small heavy caps over a card's content.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.heavy))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A big tappable choice row used in setup and settings.
struct ChoiceRow: View {
    let title: String
    var detail: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(selected ? Brand.accent : Color.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(FamilyTheme.card, in: RoundedRectangle(cornerRadius: FamilyTheme.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: FamilyTheme.controlRadius, style: .continuous)
                .stroke(selected ? Brand.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Tucks advanced content away. Each screen passes a unique key; open/closed is remembered.
struct MoreSection<Content: View>: View {
    let title: String
    let subtitle: String?
    @AppStorage private var open: Bool
    private let content: Content

    init(_ title: String = "More", subtitle: String? = nil, key: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self._open = AppStorage(wrappedValue: false, Brand.moreKeyPrefix + key)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { open.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        if let subtitle, !open {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 0 : -90))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: FamilyTheme.controlRadius))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityHint(open ? "Hides extra options" : "Shows extra options")
            if open { content.transition(.opacity.combined(with: .move(edge: .top))) }
        }
    }
}

// MARK: - Numbers

/// A big number with a small label under it.
struct BigNumber: View {
    let value: String
    let label: String
    var size: CGFloat = 26

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(FamilyTheme.number(size))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// A small unit switch next to a number: tap it or swipe it up/down to roll between two units.
/// The value is stored in one unit, so switching never changes the number underneath.
struct UnitChip: View {
    let metric: String
    let imperial: String
    @Binding var isImperial: Bool
    var accessibilityName = "Unit"

    @State private var direction: Edge = .bottom

    var body: some View {
        let label = isImperial ? imperial : metric
        HStack(spacing: 3) {
            Text(label)
                .font(.subheadline.weight(.bold))
                .id(label)
                .transition(.asymmetric(insertion: .move(edge: direction).combined(with: .opacity),
                                        removal: .move(edge: direction == .bottom ? .top : .bottom).combined(with: .opacity)))
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 52, minHeight: 32)
        .padding(.horizontal, 6)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onTapGesture { flip(up: true) }
        .gesture(DragGesture(minimumDistance: 8).onEnded { v in
            if abs(v.translation.height) > abs(v.translation.width) { flip(up: v.translation.height < 0) }
        })
        .sensoryFeedback(.selection, trigger: isImperial)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(label)
        .accessibilityHint("Swipe up or down to change unit")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { _ in flip(up: true) }
        .accessibilityAction { flip(up: true) }
    }

    private func flip(up: Bool) {
        direction = up ? .bottom : .top
        withAnimation(.snappy(duration: 0.22)) { isImperial.toggle() }
    }
}

// MARK: - Heart rate

/// Heart-rate zones by % of max, with the family's names and colours.
struct HRZone {
    let number: Int
    let name: String
    let color: Color

    static func of(_ bpm: Int, maxHR: Int) -> HRZone {
        let pct = Double(bpm) / Double(max(maxHR, 1))
        switch pct {
        case ..<0.60: return HRZone(number: 1, name: "Zone 1 • Recovery", color: .blue)
        case ..<0.70: return HRZone(number: 2, name: "Zone 2 • Aerobic Base", color: .green)
        case ..<0.80: return HRZone(number: 3, name: "Zone 3 • Tempo", color: .yellow)
        case ..<0.90: return HRZone(number: 4, name: "Zone 4 • Threshold", color: .orange)
        default: return HRZone(number: 5, name: "Zone 5 • Anaerobic Peak", color: .red)
        }
    }
}

/// Live heart rate in a band tinted by the zone you're in.
/// `compact` is the one-line version that leaves room for the rest of a workout screen.
struct LiveZoneBand: View {
    let bpm: Int
    let zoneName: String
    let color: Color
    /// "Z3" in the compact band; nil shows the zone name instead.
    var zoneNumber: Int? = nil
    let average: Int
    let maximum: Int
    /// An optional third number, e.g. calories.
    var extra: (value: String, label: String)? = nil
    var compact = false
    /// Off when idle (no workout running), so there's no empty avg/max.
    var showStats = true
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 72

    var body: some View {
        let live = bpm > 0
        let tint = live ? color : Color.secondary
        Group {
            if compact {
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(tint)
                        .symbolEffect(.pulse, isActive: live)
                    Text(live ? "\(bpm)" : "--")
                        .font(FamilyTheme.number(30))
                        .contentTransition(.numericText())
                        .animation(.default, value: bpm)
                    Text(live ? zoneNumber.map { "Z\($0)" } ?? zoneName : "No signal")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.22), in: Capsule())
                        .foregroundStyle(tint)
                    Spacer()
                    BigNumber(value: average > 0 ? "\(average)" : "--", label: "avg", size: 17).frame(width: 44)
                    BigNumber(value: maximum > 0 ? "\(maximum)" : "--", label: "max", size: 17).frame(width: 44)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 14)
            } else {
                VStack(spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "heart.fill")
                            .font(.title2)
                            .foregroundStyle(tint)
                            .symbolEffect(.pulse, isActive: live)
                        Text(live ? "\(bpm)" : "--")
                            .font(FamilyTheme.number(size))
                            .contentTransition(.numericText())
                            .animation(.default, value: bpm)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text("bpm").font(.headline).foregroundStyle(.secondary)
                    }
                    Text(live ? zoneName : "No signal")
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.22), in: Capsule())
                        .foregroundStyle(tint)
                    if showStats {
                        HStack {
                            BigNumber(value: average > 0 ? "\(average)" : "--", label: "avg", size: 20)
                            BigNumber(value: maximum > 0 ? "\(maximum)" : "--", label: "max", size: 20)
                            if let extra { BigNumber(value: extra.value, label: extra.label, size: 20) }
                        }
                    }
                }
                .padding(.vertical, 18)
                .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: compact ? 16 : 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: compact ? 16 : 22, style: .continuous)
            .strokeBorder(tint.opacity(0.5), lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live ? "Heart rate \(bpm), \(zoneName). Average \(average), max \(maximum)." : "No heart-rate signal")
    }
}

extension LiveZoneBand {
    /// Zones worked out from max heart rate.
    init(bpm: Int, maxHR: Int, average: Int, maximum: Int, compact: Bool = false, showStats: Bool = true) {
        let z = HRZone.of(bpm, maxHR: maxHR)
        self.init(bpm: bpm, zoneName: z.name, color: z.color, zoneNumber: z.number, average: average, maximum: maximum,
                  compact: compact, showStats: showStats)
    }

    /// Zone from the app's own model, with calories as the third number.
    init(bpm: Int, zoneName: String, color: Color, average: Int, maximum: Int, calories: Int) {
        self.init(bpm: bpm, zoneName: zoneName, color: color, average: average, maximum: maximum,
                  extra: (value: "\(calories)", label: "kcal"))
    }
}

// MARK: - Tab bar

/// Two tabs with the round Start button between them (Today · START · Progress, Corner · START · Record,
/// Today · + · Progress in FEAST).
struct FamilyTabBar<Tab: Hashable>: View {
    struct Item {
        let tab: Tab
        let title: String
        let icon: String
    }

    let left: Item
    let right: Item
    @Binding var selection: Tab
    var startLabel = "Start workout"
    /// The symbol in the round button: play to start a workout, plus to log food.
    var startIcon = "play.fill"
    let onStart: () -> Void
    @State private var starts = 0

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            tab(left)
            Button {
                starts += 1
                onStart()
            } label: {
                ZStack {
                    Circle().fill(Brand.accent).frame(width: 64, height: 64)
                    Image(systemName: startIcon).font(.title2.weight(.bold)).foregroundStyle(.white)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .offset(y: -12)
            .frame(width: 96)
            .accessibilityLabel(startLabel)
            .sensoryFeedback(.impact(weight: .medium), trigger: starts)
            tab(right)
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func tab(_ item: Item) -> some View {
        let selected = selection == item.tab
        return Button {
            selection = item.tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon).font(.title3)
                Text(item.title).font(.caption2.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(selected ? Brand.accent : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
