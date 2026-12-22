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

#if os(iOS)
enum ReaderMargin: Int, CaseIterable {
    case narrow = 16, standard = 24, wide = 36

    var title: String {
        switch self {
        case .narrow: "Narrow"
        case .standard: "Standard"
        case .wide: "Wide"
        }
    }
}
#endif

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

    var body: some View {
        panel
            .environment(\.palette, palette)
            .selectionFeedback(trigger: "\(currentLook.tone)-\(currentLook.face)")
    }

    @ViewBuilder private var panel: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 0) {
            palette.heading("App appearance")
            appearancePicker
            if includeListDensity { densityRow }

            palette.heading(target == .reading ? "Reading paper" : "Writing paper")
                .padding(.top, Space.inset)
                .padding(.bottom, Space.near)
            papers
                .padding(.bottom, Space.row)

            typography
            if target == .reading {
                marginPicker
                SettingsRule()
                ReaderOptions()
                paperLink
            }
        }
        .font(.inter(.body))
        .foregroundStyle(Color(palette.ink))
        .frame(maxWidth: .infinity)
        .monospacedDigit()
        .padding(.horizontal, Space.page)
        .padding(.top, includeListDensity ? Space.near : Space.group)
        .padding(.bottom, Space.inset)
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
        // Drawn off the main thread before the first paper is tapped.
        .task { if choseTone != nil { await Task.detached { _ = (InkBlot.landed, InkBlot.spread) }.value } }
        #else
        VStack(alignment: .leading, spacing: 20) {
            appearancePicker
            papers
            VStack(spacing: 14) {
                typography
                if includeListDensity { densityRow }
            }
            .font(.inter(.body))
            .monospacedDigit()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(minWidth: 320, idealWidth: 360)
        #endif
    }

    #if os(iOS)
    @AppStorage("inkling.readerMargin") private var margin = ReaderMargin.standard

    private var marginPicker: some View {
        settingsMenu("Margins", value: margin.title, palette: palette) {
            Picker("Margins", selection: $margin) {
                ForEach(ReaderMargin.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
        .accessibilityIdentifier("reader-margin")
    }
    #endif

    private var appearancePicker: some View {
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
    }

    @ViewBuilder private var papers: some View {
        if dynamicTypeSize.isAccessibilitySize {
            toneGrid
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(Self.tones, id: \.self) { tone in
                        swatch(tone).frame(minWidth: 50, maxWidth: .infinity)
                    }
                }
                toneGrid
            }
        }
    }

    @ViewBuilder private var typography: some View {
        #if os(macOS)
        HStack {
            Text("Face")
                .foregroundStyle(Color(palette.ink))
            Spacer()
            Picker("Face", selection: binding(\.face)) {
                ForEach(faces(), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .accessibilityLabel("Face")
            .accessibilityValue(currentLook.face)
        }
        #else
        settingsMenu("Face", value: currentLook.face, palette: palette) {
            Picker("Face", selection: binding(\.face)) {
                ForEach(faces(), id: \.self) { Text($0).tag($0) }
            }
        }
        #endif
        InklingStepper(
            label: "Size",
            valueText: PageTypography(currentLook.scaled(for: dynamicTypeSize)).sizeLabel,
            value: binding(\.textSize),
            range: 15...32,
            step: 1
        )
        .accessibilityIdentifier("size")
        InklingStepper(
            label: "Line height",
            valueText: PageTypography(currentLook).lineHeightLabel,
            value: binding(\.lineSpacing),
            range: 120...220,
            step: 5
        )
        .accessibilityIdentifier("line-height")
    }

    private var densityRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.row) {
                Text("List density").fixedSize()
                Spacer()
                densityPicker.frame(maxWidth: 210)
            }
            VStack(alignment: .leading, spacing: Space.near.mac(6)) {
                Text("List density")
                densityPicker
            }
        }
        .foregroundStyle(Color(palette.ink))
    }

    private var toneGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.near), count: 3), spacing: Space.row) {
            ForEach(Self.tones, id: \.self) { tone in
                swatch(tone)
            }
        }
    }

    private var densityPicker: some View {
        InklingSegmentedControl(
            selection: binding(\.density),
            options: [ListDensity.compact, .comfortable],
            title: { $0 == .compact ? "Compact" : "Comfortable" },
            compact: true
        )
        .accessibilityIdentifier("list-density")
    }

    #if os(iOS)
    private var paperLink: some View {
        @Bindable var shelf = shelf
        return Toggle("Match tabs to reading paper", isOn: $shelf.matchReadingPaper)
            .tint(palette.switchTint)
            .settingsRow()
            .accessibilityIdentifier("match-paper")
    }
    #endif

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
            VStack(spacing: Space.tight.mac(6)) {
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
                            .font(.serif(.body))
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())
                    } else {
                        sample(light)
                    }
                }
                // A picture of the paper, not words to read.
                .dynamicTypeSize(.large)
                .overlay {
                    Circle()
                        .strokeBorder(
                            tone == .light
                                ? (palette.isDark ? Color.white.opacity(0.22) : Color(light.hairline))
                                : Color(light.hairline),
                            lineWidth: 1
                        )
                }
                .padding(Space.tight.mac(3))
                .overlay {
                    Circle()
                        .strokeBorder(selected ? Color(palette.navigation) : .clear, lineWidth: 2)
                        .animation(InklingMotion.touch, value: selected)
                }
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { centres.points[tone] = $0 }
                Text(name)
                    .font(.inter(.caption, weight: selected ? .semibold : .medium, mac: 11))
                    .foregroundStyle(Color(selected ? palette.navigation : palette.muted))
            }
            .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle(scale: 0.92))
        .accessibilityLabel(name)
        .accessibilityIdentifier("tone-\(name.lowercased())")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// "Aa" on a tone's paper, as the swatch shows it.
    private func sample(_ palette: Palette) -> some View {
        Text("Aa")
            .font(.serif(.body))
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

#if os(iOS)
/// The same controls in Profile and over a live page.
private struct ReaderOptions: View {
    @Environment(\.palette) private var palette
    @AppStorage("inkling.readerControls") private var controls = ReaderControls.automatic
    @AppStorage("inkling.readerProgress") private var showsProgress = true
    @AppStorage("inkling.compactReader") private var compactReader = true

    var body: some View {
        settingsMenu("Reader controls", value: controls.title, palette: palette) {
            Picker("Reader controls", selection: $controls) {
                ForEach(ReaderControls.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
        .accessibilityIdentifier("reader-controls")
        Group {
            Toggle("Compact toolbar", isOn: $compactReader)
                .accessibilityIdentifier("compact-reader")
            Toggle("Progress line", isOn: $showsProgress)
                .accessibilityIdentifier("reader-progress")
        }
        .tint(palette.switchTint)
        .settingsRow()
    }
}
#endif
