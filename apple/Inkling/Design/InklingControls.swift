import SwiftUI

#if os(iOS)
import UIKit
#endif

/// Shared motion tokens for Inkling: snappy, interruptible springs and strong ease-out curves
/// tuned for perceived instant response (under 240 ms for UI chrome; accelerating 260 ms for
/// the full-screen paper wash).
enum InklingMotion {
    /// Instant touch-down press feedback on buttons, pills and tabs.
    static let press = Animation.spring(response: 0.16, dampingFraction: 0.78)
    /// Tabs, segmented control thumb, dock collapse/reveal and the Ask composer.
    static let snappy = Animation.spring(response: 0.22, dampingFraction: 0.88)
    /// Reader bars hiding and returning as the reader scrolls or taps.
    static let bars = Animation.spring(response: 0.20, dampingFraction: 0.90)
    /// Micro-transitions for badges, notices and subtle crossfades.
    static let quick = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)
    /// Paper tone wash: opens immediately via the mask's initial radius, then accelerates across the page.
    static let wash = Animation.timingCurve(0.36, 0.08, 0.78, 0.42, duration: 0.2)
    /// Gentler opacity fallback when Reduce Motion is enabled.
    static let reduced = Animation.easeOut(duration: 0.15)
}

// MARK: - Tactile Native Button Styles

/// Instant touch-down scale compression so every interactive element responds on frame 0.
struct InklingPressStyle: ButtonStyle {
    var scale: CGFloat = 0.965
    var pressedOpacity: Double = 0.88
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(reduceMotion ? .easeOut(duration: 0.1) : InklingMotion.press, value: configuration.isPressed)
    }
}

#if os(iOS)
/// A List can defer touch-down until the finger is already up. Keep the
/// selected row visible through the push, then clear it off screen.
struct InklingRowButton<Label: View>: View {
    @State private var opening = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button {
            opening = true
            action()
        } label: {
            label()
        }
        .buttonStyle(InklingRowPressStyle(opening: opening))
        .onDisappear { opening = false }
    }
}

/// A row responds to a press without installing a gesture that competes with
/// the list's scroll, swipe actions, or long-press menu.
struct InklingRowPressStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var opening = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed || opening
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(palette.ink).opacity(pressed ? 0.08 : 0))
                    .padding(.horizontal, -8)
                    .padding(.vertical, 2)
            }
            .scaleEffect(pressed && !reduceMotion ? 0.985 : 1)
            .animation(pressed || reduceMotion ? .easeOut(duration: 0.08) : InklingMotion.press, value: pressed)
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
        let minHeight: CGFloat = {
            #if os(iOS)
            compact ? 36 : 46
            #else
            compact ? 28 : 34
            #endif
        }()
        let hPad: CGFloat = compact ? 14 : 20
        let fontSize: CGFloat = compact ? 13.5 : 15

        configuration.label
            .font(.inter(fontSize, weight: .semibold, relativeTo: .body))
            .foregroundStyle(Color(isEnabled ? palette.surface : palette.muted))
            .padding(.horizontal, hPad)
            .frame(minHeight: minHeight)
            .background {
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
            }
            .opacity(isEnabled && configuration.isPressed ? 0.86 : 1)
            .scaleEffect(isEnabled && configuration.isPressed && !reduceMotion ? 0.968 : 1)
            #if os(iOS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
            .animation(reduceMotion ? .easeOut(duration: 0.1) : InklingMotion.press, value: configuration.isPressed)
    }
}

/// Quiet Segment-filled pill button with crisp hairline border for secondary actions.
struct InklingSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let minHeight: CGFloat = {
            #if os(iOS)
            compact ? 36 : 44
            #else
            compact ? 26 : 32
            #endif
        }()
        let hPad: CGFloat = compact ? 12 : 16
        let fontSize: CGFloat = compact ? 13 : 14.5

        configuration.label
            .font(.inter(fontSize, weight: .medium, relativeTo: .callout))
            .foregroundStyle(Color(palette.ink))
            .padding(.horizontal, hPad)
            .frame(minHeight: minHeight)
            .background {
                Capsule(style: .continuous)
                    .fill(Color(configuration.isPressed ? palette.hairline.withAlphaComponent(0.6) : palette.segment))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color(palette.hairline), lineWidth: 0.75)
                    }
            }
            .opacity(isEnabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.968 : 1)
            #if os(iOS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
            .animation(reduceMotion ? .easeOut(duration: 0.1) : InklingMotion.press, value: configuration.isPressed)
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
        let height: CGFloat = {
            #if os(iOS)
            compact ? 34 : 38
            #else
            compact ? 28 : 32
            #endif
        }()
        let fontSize: CGFloat = {
            #if os(iOS)
            compact ? 13 : 13.5
            #else
            compact ? 12 : 13
            #endif
        }()

        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    guard option != selection else { return }
                    withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                        selection = option
                    }
                } label: {
                    // A segment never narrows below its label, so every label keeps one size and
                    // the row's spare width is shared out evenly.
                    Text(title(option))
                        .font(.inter(fontSize, weight: .medium, relativeTo: .footnote))
                        .foregroundStyle(Color(selected ? palette.navigation : palette.muted))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, compact ? 10 : 8)
                        .frame(maxWidth: .infinity)
                        .frame(height: height - 6)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    #if os(iOS)
                                    .fill(palette.isDark
                                          ? Color(palette.surface).mix(with: Color(palette.navigation), by: 0.2)
                                          : Color(palette.surface))
                                    #else
                                    .fill(palette.isDark ? Color.white.opacity(0.18) : Color(palette.surface))
                                    #endif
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
                                    // Reduce Motion gives each segment its own thumb, which
                                    // crossfades in place instead of sliding.
                                    .matchedGeometryEffect(
                                        id: reduceMotion ? AnyHashable(option) : AnyHashable(SharedThumb()),
                                        in: thumb
                                    )
                            }
                        }
                        #if os(iOS)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        #else
                        .contentShape(Capsule())
                        #endif
                }
                .buttonStyle(InklingPressStyle(scale: 0.96, pressedOpacity: 0.9))
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        #if os(macOS)
        .frame(height: height)
        #endif
        .background {
            Capsule(style: .continuous)
                .fill(palette.isDark ? Color.white.opacity(0.08) : Color(palette.segment))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            palette.isDark ? Color.white.opacity(0.12) : Color(palette.hairline).opacity(0.65),
                            lineWidth: 0.5
                        )
                }
                #if os(iOS)
                .frame(height: height)
                #endif
        }
        .accessibilityElement(children: .contain)
        #if os(iOS)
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
        HStack(spacing: 12) {
            Text(label)
                .font(.inter(15, relativeTo: .body))
                .foregroundStyle(Color(palette.ink))
            Spacer(minLength: 8)
            Text(valueText)
                .font(.inter(14, weight: .medium, relativeTo: .callout))
                .monospacedDigit()
                .foregroundStyle(Color(palette.muted))
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : InklingMotion.quick, value: valueText)
                .frame(minWidth: 36, alignment: .trailing)

            HStack(spacing: 0) {
                stepButton(symbol: "minus", label: "Decrease \(label)", enabled: canDecrement) {
                    decrement()
                }
                Rectangle()
                    .fill(palette.isDark ? Color.white.opacity(0.18) : Color(palette.hairline))
                    .frame(width: 0.75, height: 18)
                stepButton(symbol: "plus", label: "Increase \(label)", enabled: canIncrement) {
                    increment()
                }
            }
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
                    #if os(iOS)
                    .frame(height: 36)
                    #endif
            }
        }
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
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color(enabled ? palette.ink : palette.muted).opacity(enabled ? 1 : 0.45))
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                #else
                .frame(width: 34, height: 28)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: 0.90, pressedOpacity: 0.75))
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
