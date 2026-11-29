import InklingCore
import SwiftUI

/// The app's own Light or Dark: the system's, or one of them whatever the system says.
enum Appearance: String, CaseIterable {
    case system, light, dark

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// `INKLING_APPEARANCE`, which wins for the snapshot tests: the Simulator's own setting doesn't
    /// reach apps on a Simulator booted headless.
    static var forced: ColorScheme? {
        ProcessInfo.processInfo.environment["INKLING_APPEARANCE"].flatMap(Appearance.init(rawValue:))?.scheme
    }
}

/// How reading or writing looks: the app's Light or Dark, the paper, the face, the size and the
/// line height. It opens from the reader or writing page, which redraws behind it, and is in the
/// Mac's Settings.
struct AppearancePanel: View {
    enum Target { case reading, writing }

    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var environmentPalette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("appearance") private var appearance = Appearance.system
    var target: Target = .reading
    var includeListDensity: Bool = false
    /// Hears a paper chosen and its swatch's centre in the window, where the reader's wash starts.
    var choseTone: ((Tone, CGPoint) -> Void)?
    @State private var centres = Centres()

    /// Each swatch's centre, kept out of observation so a sheet dragged between its heights never
    /// redraws the panel.
    private final class Centres {
        var points: [Tone: CGPoint] = [:]
    }

    private var palette: Palette {
        #if os(macOS)
        shelf.chromePalette(colorScheme)
        #else
        environmentPalette
        #endif
    }

    /// Auto (Light or Dark, as the app is) and the paper tones. Custom is the writer's own and
    /// waits for a custom colour picker.
    private static let tones: [Tone] = [.light, .paper, .sepia, .sage, .dusk, .night]

    private var currentLook: Look {
        target == .writing ? shelf.writingLook : shelf.look
    }

    private func updateLook(_ look: Look) {
        if target == .writing {
            shelf.setWritingLook(look)
        } else {
            shelf.setLook(look)
        }
    }

    private var rowSpacing: CGFloat {
        #if os(iOS)
        6
        #else
        14
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            InklingSegmentedControl(
                selection: $appearance,
                options: Appearance.allCases,
                title: { $0.rawValue.capitalized }
            )
            #if os(macOS)
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
            #endif
            .accessibilityIdentifier("appearance-mode")

            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                    ForEach(Self.tones, id: \.self) { tone in
                        swatch(tone)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(Self.tones, id: \.self) { tone in
                        swatch(tone).frame(maxWidth: .infinity)
                    }
                }
            }

            VStack(spacing: rowSpacing) {
                HStack {
                    Text("Face")
                        .foregroundStyle(Color(palette.ink))
                    Spacer()
                    #if os(macOS)
                    Picker("Face", selection: binding(\.face)) {
                        ForEach(faces(), id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .accessibilityLabel("Face")
                    .accessibilityValue(currentLook.face)
                    #else
                    Menu {
                        Picker("Face", selection: binding(\.face)) {
                            ForEach(faces(), id: \.self) { Text($0).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(currentLook.face)
                                .font(.inter(15, weight: .medium, relativeTo: .body))
                                .foregroundStyle(Color(palette.ink))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(palette.muted))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Face")
                    .accessibilityValue(currentLook.face)
                    #endif
                }
                InklingStepper(
                    label: "Size",
                    valueText: "\(currentLook.textSize)",
                    value: binding(\.textSize),
                    range: 15...32,
                    step: 1
                )
                .accessibilityIdentifier("size")
                InklingStepper(
                    label: "Line height",
                    valueText: (Double(currentLook.lineSpacing) / 100).formatted(.number.precision(.fractionLength(2))),
                    value: binding(\.lineSpacing),
                    range: 120...220,
                    step: 5
                )
                .accessibilityIdentifier("line-height")
                if includeListDensity {
                    HStack(spacing: 12) {
                        Text("List density")
                            .foregroundStyle(Color(palette.ink))
                        Spacer()
                        InklingSegmentedControl(
                            selection: binding(\.density),
                            options: [ListDensity.compact, .comfortable],
                            title: { $0 == .compact ? "Compact" : "Comfortable" },
                            compact: true
                        )
                        .frame(maxWidth: 210)
                        .accessibilityIdentifier("list-density")
                    }
                }
            }
            .font(.inter(15, relativeTo: .body))
            .monospacedDigit()
        }
        .padding(.horizontal, 20)
        #if os(iOS)
        .padding(.top, 20)
        .padding(.bottom, 12)
        #else
        .padding(.vertical, 16)
        #endif
        .frame(minWidth: 320, idealWidth: 360)
        .environment(\.palette, palette)
        .sensoryFeedback(.selection, trigger: "\(currentLook.tone)-\(currentLook.face)")
    }

    private func swatch(_ tone: Tone) -> some View {
        let selected = tone == .light ? [.light, .dark].contains(currentLook.tone) : currentLook.tone == tone
        let name = tone == .light ? "Auto" : String(describing: tone).capitalized
        let light = shelf.palette(for: tone)
        let dark = shelf.palette(for: tone == .light ? .dark : tone)
        return Button {
            if let choseTone, let point = centres.points[tone] { choseTone(tone, point) }
            var look = currentLook
            look.tone = tone
            updateLook(look)
        } label: {
            VStack(spacing: 6) {
                Group {
                    if tone == .light {
                        ZStack {
                            Circle()
                                .fill(Color(light.ground))
                                .clipShape(VerticalHalf(leading: true))
                            Circle()
                                .fill(Color(dark.ground))
                                .clipShape(VerticalHalf(leading: false))
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text("A")
                                    .foregroundStyle(Color(light.ink))
                                    .frame(width: 22, alignment: .trailing)
                                Text("a")
                                    .foregroundStyle(Color(dark.ink))
                                    .frame(width: 22, alignment: .leading)
                            }
                            .font(.serif(15, relativeTo: .body))
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())
                    } else {
                        sample(light)
                    }
                }
                .overlay {
                    Circle()
                        .strokeBorder(
                            tone == .light
                                ? (palette.isDark ? Color.white.opacity(0.22) : Color(light.hairline))
                                : Color(light.hairline),
                            lineWidth: 1
                        )
                }
                .padding(3)
                .overlay {
                    Circle()
                        .strokeBorder(selected ? Color(palette.ink) : .clear, lineWidth: 2)
                        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy, value: selected)
                }
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { centres.points[tone] = $0 }
                Text(name)
                    .font(.inter(11, weight: selected ? .semibold : .medium, relativeTo: .caption))
                    .foregroundStyle(Color(selected ? palette.ink : palette.muted))
            }
            .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle(scale: 0.92, pressedOpacity: 0.88))
        .accessibilityLabel(name)
        .accessibilityIdentifier("tone-\(name.lowercased())")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// "Aa" on a tone's paper, as the swatch shows it.
    private func sample(_ palette: Palette) -> some View {
        Text("Aa")
            .font(.serif(15, relativeTo: .body))
            .foregroundStyle(Color(palette.ink))
            .frame(width: 44, height: 44)
            .background(Circle().fill(Color(palette.ground)))
    }

    /// Exact vertical 50/50 split used for the Auto swatch so Light "A" and Dark "a" meet cleanly at center.
    private nonisolated struct VerticalHalf: Shape {
        let leading: Bool

        func path(in rect: CGRect) -> Path {
            let half = CGRect(
                x: leading ? rect.minX : rect.midX,
                y: rect.minY,
                width: rect.width / 2,
                height: rect.height
            )
            return Path(half)
        }
    }

    private func binding<Value>(_ key: WritableKeyPath<Look, Value>) -> Binding<Value> {
        Binding {
            currentLook[keyPath: key]
        } set: {
            var look = currentLook
            look[keyPath: key] = $0
            updateLook(look)
        }
    }
}
