import SwiftUI

#if os(iOS)
import UIKit
#endif

// MARK: - Tactile Native Button Styles

/// Instant touch-down scale compression so every interactive element responds on frame 0.
struct InklingPressStyle: ButtonStyle {
    var scale: CGFloat = 0.965
    var pressedOpacity = Opacity.pressed
    /// Hears of a finger on the button before it has done anything.
    var pressed: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(InklingMotion.touch, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { pressed(configuration.isPressed) }
    }
}

#if os(iOS)
/// A row responds to a press without installing a gesture that competes with
/// the list's scroll, swipe actions, or long-press menu.
struct InklingRowPressStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: Corner.card, style: .continuous)
                    .fill(Color(palette.segment).opacity(pressed ? 1 : 0))
                    .padding(.horizontal, -Space.near)
            }
            .scaleEffect(pressed && !reduceMotion ? 0.985 : 1)
            // Down with the finger, then eased off as it lifts.
            .animation(pressed ? nil : InklingMotion.touch, value: pressed)
    }
}
#endif

/// Primary Ink-filled capsule CTA (Sign in, Save Link, Add Book, Accept the rest, Send).
struct InklingPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.inter(.body, weight: .semibold, mac: compact ? 13.5 : 15))
            .foregroundStyle(Color(isEnabled ? palette.surface : palette.muted))
            .padding(.horizontal, (compact ? Space.inset : Space.page).mac(compact ? 14 : 20))
            .padding(.vertical, Space.near.mac(0))
            .frame(minHeight: CGFloat(compact ? 36 : 48).mac(compact ? 28 : 34))
            .background {
                #if os(iOS)
                Capsule().fill(Color(isEnabled ? palette.ink : palette.segment))
                #else
                Capsule(style: .continuous)
                    .fill(
                        isEnabled
                            ? Color(palette.ink)
                            : (palette.isDark ? Color.white.opacity(0.11) : Color(palette.ink).opacity(0.09))
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isEnabled
                                    ? Color.white.opacity(palette.isDark ? 0.16 : 0.08)
                                    : Color(palette.hairline).opacity(0.65),
                                lineWidth: 0.5
                            )
                    }
                #endif
            }
            .opacity(isEnabled && configuration.isPressed ? Opacity.pressed : 1)
            .scaleEffect(isEnabled && configuration.isPressed && !reduceMotion ? 0.968 : 1)
            #if os(iOS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
            .animation(InklingMotion.touch, value: configuration.isPressed)
    }
}

/// Quiet Segment-filled pill for secondary actions.
struct InklingSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.inter(.body, weight: .medium, mac: compact ? 13 : 14.5))
            .foregroundStyle(Color(palette.ink))
            .padding(.horizontal, (compact ? Space.inset : Space.page).mac(compact ? 12 : 16))
            .padding(.vertical, Space.near.mac(0))
            .frame(minHeight: CGFloat(compact ? 36 : 48).mac(compact ? 26 : 32))
            .background {
                #if os(iOS)
                Capsule().fill(Color(configuration.isPressed ? palette.hairline : palette.segment))
                #else
                Capsule(style: .continuous)
                    .fill(Color(configuration.isPressed ? palette.hairline.withAlphaComponent(0.6) : palette.segment))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color(palette.hairline), lineWidth: 0.75)
                    }
                #endif
            }
            .opacity(isEnabled ? 1 : Opacity.disabled.mac(0.42))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.968 : 1)
            #if os(iOS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
            .animation(InklingMotion.touch, value: configuration.isPressed)
    }
}

// MARK: - Custom Native Segmented Control

/// Bespoke pill segmented control with a sliding `matchedGeometryEffect` thumb, tactile press
/// compression and Inkling's paper/ink palette.
struct InklingSegmentedControl<Option: Hashable>: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: Option
    let options: [Option]
    let title: (Option) -> String
    var compact: Bool = false
    @Namespace private var thumb

    var body: some View {
        #if os(macOS)
        let height: CGFloat = compact ? 28 : 32
        #endif

        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    guard option != selection else { return }
                    withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                        selection = option
                    }
                } label: {
                    // A segment never narrows below its label, so every label keeps one size and
                    // the row's spare width is shared out evenly.
                    Text(title(option))
                        .font(.inter(.small, weight: .medium, mac: compact ? 12 : 13))
                        .foregroundStyle(Color(selected ? palette.navigation : palette.muted))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, Space.near.mac(compact ? 10 : 8))
                        .frame(maxWidth: .infinity)
                        #if os(iOS)
                        .padding(.vertical, Space.tight)
                        .frame(minHeight: 30)
                        #else
                        .frame(height: height - 6)
                        #endif
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    #if os(iOS)
                                    .fill(palette.isDark
                                          ? Color(palette.surface).mix(with: Color(palette.navigation), by: 0.2)
                                          : Color(palette.surface))
                                    #else
                                    .fill(palette.isDark ? Color.white.opacity(0.18) : Color(palette.surface))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(
                                                palette.isDark ? Color.white.opacity(0.22) : Color(palette.hairline).opacity(0.75),
                                                lineWidth: 0.5
                                            )
                                    }
                                    .shadow(
                                        color: .black.opacity(palette.isDark ? 0.36 : 0.08),
                                        radius: 4,
                                        y: 1.5
                                    )
                                    #endif
                                    // Reduce Motion gives each segment its own thumb, which
                                    // crossfades in place instead of sliding.
                                    .matchedGeometryEffect(
                                        id: reduceMotion ? AnyHashable(option) : AnyHashable(SharedThumb()),
                                        in: thumb
                                    )
                            }
                        }
                        #if os(iOS)
                        // The track's edge and the room round it, up to a finger's 44.
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                        #else
                        .contentShape(Capsule())
                        #endif
                }
                .buttonStyle(InklingPressStyle(scale: 0.96))
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        #if os(macOS)
        .frame(height: height)
        #endif
        .background {
            #if os(iOS)
            Capsule().fill(Color(palette.segment)).padding(.vertical, Space.tight)
            #else
            Capsule(style: .continuous)
                .fill(palette.isDark ? Color.white.opacity(0.08) : Color(palette.segment))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            palette.isDark ? Color.white.opacity(0.12) : Color(palette.hairline).opacity(0.65),
                            lineWidth: 0.5
                        )
                }
            #endif
        }
        .accessibilityElement(children: .contain)
        #if os(iOS)
        // Past this a row of segments is wider than the phone.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .selectionFeedback(trigger: selection)
        #endif
    }
}

private struct SharedThumb: Hashable {}

// MARK: - Custom Native Stepper

/// Bespoke tactile stepper with animated monospaced readout and crisp `−` / `+` buttons.
struct InklingStepper<Value: Strideable & Equatable>: View where Value.Stride: SignedNumeric {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let valueText: String
    @Binding var value: Value
    let range: ClosedRange<Value>
    let step: Value.Stride

    private var canDecrement: Bool { value > range.lowerBound }
    private var canIncrement: Bool { value < range.upperBound }

    var body: some View {
        HStack(spacing: Space.row) {
            Text(label)
                .font(.inter(.body))
                .foregroundStyle(Color(palette.ink))
            Spacer(minLength: Space.near)
            Text(valueText)
                #if os(iOS)
                .font(.inter(.body))
                #else
                .font(.inter(14, weight: .medium, relativeTo: .callout))
                #endif
                .monospacedDigit()
                .foregroundStyle(Color(palette.muted))
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : InklingMotion.touch, value: valueText)
                .frame(minWidth: 36, alignment: .trailing)

            HStack(spacing: 0) {
                stepButton(symbol: "minus", label: "Decrease \(label)", enabled: canDecrement) {
                    decrement()
                }
                #if os(macOS)
                Rectangle()
                    .fill(palette.isDark ? Color.white.opacity(0.18) : Color(palette.hairline))
                    .frame(width: 0.75, height: 18)
                #endif
                stepButton(symbol: "plus", label: "Increase \(label)", enabled: canIncrement) {
                    increment()
                }
            }
            #if os(iOS)
            // The plus ends on the page's edge, in line with the chevrons above and below it, and a
            // finger's 44 leaves the row as tall as the others.
            .padding(.trailing, -Space.inset)
            .padding(.vertical, -Space.tight)
            #else
            .background {
                Capsule(style: .continuous)
                    .fill(palette.isDark ? Color.white.opacity(0.10) : Color(palette.segment))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                palette.isDark ? Color.white.opacity(0.18) : Color(palette.hairline).opacity(0.75),
                                lineWidth: 0.5
                            )
                    }
            }
            #endif
        }
        .settingsRow()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: increment()
            case .decrement: decrement()
            @unknown default: break
            }
        }
        #if os(iOS)
        .selectionFeedback(trigger: value)
        #endif
    }

    private func decrement() {
        guard canDecrement else { return }
        value = max(range.lowerBound, value.advanced(by: -step))
    }

    private func increment() {
        guard canIncrement else { return }
        value = min(range.upperBound, value.advanced(by: step))
    }

    private func stepButton(symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                #if os(iOS)
                .font(.inter(.body, weight: .medium))
                .foregroundStyle(Color(palette.ink).opacity(enabled ? 1 : Opacity.disabled))
                .frame(minWidth: 44, minHeight: 44)
                #else
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color(enabled ? palette.ink : palette.muted).opacity(enabled ? 1 : 0.45))
                .frame(width: 34, height: 28)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: 0.90))
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

private struct SelectionFeedback<Trigger: Equatable>: ViewModifier {
    @AppStorage("inkling.tabHaptics") private var enabled = true
    let trigger: Trigger

    func body(content: Content) -> some View {
        content.sensoryFeedback(.selection, trigger: trigger) { _, _ in enabled }
    }
}

extension View {
    func selectionFeedback(trigger: some Equatable) -> some View {
        modifier(SelectionFeedback(trigger: trigger))
    }
}
