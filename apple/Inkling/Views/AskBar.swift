import InklingCore
import SwiftUI

/// The contextual prompt above the phone tabs or at the foot of the Mac window.
struct AskBar: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette

    let place: AskPlace

    #if os(iOS)
    static let height: CGFloat = 48
    #endif

    var body: some View {
        HStack(spacing: Space.tight) {
            #if os(iOS)
            AskClip().accessibilityIdentifier("ask-add")
            #else
            Button {
                shelf.asker.openAdd()
            } label: {
                Image(systemName: "paperclip")
                    .foregroundStyle(Color(palette.ask))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
            }
            .buttonStyle(InklingPressStyle(scale: 0.90, pressedOpacity: 0.8))
            .accessibilityLabel("Add to question")
            .accessibilityIdentifier("ask-add")
            #endif

            Button {
                shelf.asker.openComposer()
            } label: {
                AskPromptLabel(prompt: place.prompt)
            }
            .buttonStyle(InklingPressStyle(scale: 0.985, pressedOpacity: 0.85))
            .accessibilityIdentifier("ask-bar")
        }
        #if os(macOS)
        .padding(.leading, 4)
        .padding(.trailing, 14)
        #endif
    }
}

#if os(iOS)
/// The same paperclip in the bar and the composer, so it holds still as one becomes the other.
private struct AskClip: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette

    var body: some View {
        Button {
            shelf.asker.openAdd()
        } label: {
            Image(systemName: "paperclip")
                .foregroundStyle(Color(palette.ask))
                .symbol(.reading, mac: 16)
                .frame(width: 30, height: 30)
                .background(Color(palette.ask).opacity(0.10), in: Circle())
                .frame(width: 44, height: AskBar.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: 0.90, pressedOpacity: 0.8))
        .accessibilityLabel("Add to question")
    }
}

/// The composer shows from the line down, but for the prompt, which starts just above it.
private nonisolated struct BelowTheLine: Shape {
    /// From the foot of the bar to the top of the prompt.
    let prompt: CGFloat

    func path(in rect: CGRect) -> Path {
        let top = min(rect.minY, rect.maxY - prompt)
        return Path(CGRect(x: rect.minX, y: top, width: rect.width, height: rect.maxY - top))
    }
}

/// How far Ask has come out of the bar, for the parts of the composer that weren't in it.
private struct AskRise: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let open: Bool
    /// The parts farther from the bar wait for the line to pass them.
    let wait: Double

    func body(content: Content) -> some View {
        content
            .opacity(open ? 1 : 0)
            .animation(still ? InklingMotion.reduced : open ? InklingMotion.place.delay(wait) : InklingMotion.touch, value: open)
    }
}
#endif

/// At the end of the prompt: an answer on its way, a conversation to go back to, or a way in.
private struct AskPromptMark: View {
    @Environment(\.palette) private var palette
    let asker: Asker

    var body: some View {
        if asker.busy {
            ProgressView()
                .controlSize(.small)
        } else if !asker.turns.isEmpty {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .symbol(.body, weight: .medium, mac: 13)
                #if os(iOS)
                .foregroundStyle(Color(palette.ask))
                #else
                .foregroundStyle(Color(palette.muted).opacity(0.75))
                #endif
        } else {
            #if os(iOS)
            Image(systemName: "arrow.up.right")
                .symbol(.body, weight: .medium, mac: 14)
                .foregroundStyle(Color(palette.ask))
            #endif
        }
    }
}

/// A page keeps its own prompt while it slides out under the next one.
private struct AskPromptLabel: View {
    let prompt: String
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let asker = shelf.asker
        let words = asker.busy ? "Answering…" : prompt
        HStack(spacing: Space.near) {
            Text(words)
                .font(.inter(.body))
                #if os(macOS)
                .foregroundStyle(Color(palette.ink).opacity(0.78))
                #else
                .contentTransition(.opacity)
                .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.touch, value: words)
                .foregroundStyle(Color(palette.ask))
                #endif
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 0)
            AskPromptMark(asker: asker)
        }
        #if os(iOS)
        .padding(.trailing, Space.row)
        .frame(minWidth: 44, maxWidth: .infinity)
        .frame(height: AskBar.height)
        #else
        .frame(maxWidth: .infinity, minHeight: 44)
        #endif
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(prompt)
    }
}

/// The conversation and the composer under it: the bar grown upward, above the keyboard on iPhone
/// and at the foot of the page on the Mac. With no conversation yet it is the composer alone.
struct AskPanel: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @FocusState private var focused: Bool
    /// How tall the conversation is, so the Mac's panel grows only as tall as it needs.
    @State private var height: CGFloat = 0
    /// Optional vertical cap for the transcript (passed by `PhoneAskDock` from container height).
    var maxTranscriptHeight: CGFloat? = nil
    #if os(iOS)
    /// Out of the bar, or on its way.
    var open = true
    /// The page has a prompt of its own, which the composer's field takes over in place.
    var fromBar = false
    /// Laid out at its full height, so the line can rise to its top.
    var ready: () -> Void = {}
    #endif

    var body: some View {
        let asker = shelf.asker
        let empty = asker.turns.isEmpty && asker.pending == nil && asker.problem == nil
        VStack(spacing: 0) {
            if !empty {
                VStack(spacing: 0) {
                    transcript(asker)
                    Rectangle()
                        .fill(Color(palette.hairline))
                        .frame(height: 0.5)
                }
                #if os(iOS)
                .modifier(AskRise(open: open, wait: 0.1))
                #endif
            }
            #if os(iOS)
            Composer(focused: $focused, open: open, fromBar: fromBar)
            #else
            Composer(focused: $focused)
            #endif
        }
        #if os(macOS)
        .background(Color(palette.surface))
        #endif
        #if os(iOS)
        // It stays while it goes back into the bar, so opening isn't the same as appearing.
        .onChange(of: asker.composing, initial: true) {
            guard asker.composing else { return focused = false }
            if case .reading = asker.place { return }
            focused = !asker.busy
        }
        .onChange(of: empty || height > 0, initial: true) { _, laidOut in
            if laidOut { ready() }
        }
        #else
        .onAppear { focused = !asker.busy && asker.turns.isEmpty }
        #endif
        .onChange(of: focused) {
            if isPhone, !focused, empty, asker.draft.isEmpty { asker.composing = false }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask-panel")
    }

    private var isPhone: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    private func transcript(_ asker: Asker) -> some View {
        let limit = maxTranscriptHeight ?? (isPhone ? 340 : 440)
        #if os(iOS)
        // Given all its room until it is measured, or the lazy rows only guess at their height.
        let visibleHeight = height == 0 && !open ? limit : min(max(height, 1), limit)
        #else
        let visibleHeight = min(max(height, 1), limit)
        #endif
        let overflows = height > limit
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.near) {
                    ForEach(Array(asker.turns.enumerated()), id: \.offset) { index, turn in
                        // Keep the new answer below the scroll fade when it
                        // lands at the top of an overflowing conversation.
                        TurnView(turn: turn, streaming: false, open: open)
                            .padding(.top, Space.page.mac(22))
                            .id(index)
                    }
                    if let pending = asker.pending {
                        TurnView(turn: pending, streaming: true, open: open)
                            .padding(.top, Space.page.mac(22))
                    }
                    if let problem = asker.problem {
                        HStack(spacing: Space.near.mac(10)) {
                            Text(problem)
                                .font(.inter(.small, mac: 13))
                                .foregroundStyle(Color(palette.muted))
                            if asker.missingKey {
                                Button("Add key…") { asker.choosingProvider = true }
                                    .font(.inter(.small, weight: .semibold, mac: 13))
                                    .foregroundStyle(Color(palette.link))
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, Space.page.mac(22))
                        .accessibilityIdentifier("ask-problem")
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.row)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .defaultScrollAnchor(.bottom)
            #if os(iOS)
            .onChange(of: asker.turns.count) { _, count in
                if count > 0 { proxy.scrollTo(count - 1, anchor: .top) }
            }
            #endif
            .scrollDismissesKeyboard(.interactively)
            .frame(height: visibleHeight)
            .mask {
                VStack(spacing: 0) {
                    if overflows {
                        LinearGradient(
                            colors: [.clear, .black],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 14)
                    }
                    Color.black
                }
            }
        }
    }

    private func open(_ citation: Citation) {
        guard let item = shelf.item(citation.item) else { return }
        shelf.asker.composing = false
        navigator.open(item, at: Passage(chapter: citation.chapter, start: citation.start, end: citation.end, words: citation.words, made: 0))
    }
}

/// The question, its sources, the provider and Send.
private struct Composer: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @State private var answeredHere = false
    @Environment(\.accessibilityReduceMotion) private var still
    #endif
    var focused: FocusState<Bool>.Binding
    #if os(iOS)
    let open: Bool
    let fromBar: Bool
    #endif

    var body: some View {
        @Bindable var asker = shelf.asker
        #if os(iOS)
        let offerShortcuts = focused.wrappedValue ? asker.draft.isEmpty : !answeredHere
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.near) {
                if asker.selected != nil || !asker.attached.isEmpty {
                    chips(asker)
                }
                if offerShortcuts && !asker.busy && !asker.readingShortcuts.isEmpty {
                    ReadingShortcuts(asker: asker) { suggestion in
                        asker.run(suggestion)
                        focused.wrappedValue = false
                    }
                }
            }
            .padding(.top, Space.near)
            .modifier(AskRise(open: open, wait: 0.1))
            // The bar's own row, in the bar's own place.
            HStack(alignment: .bottom, spacing: Space.tight) {
                AskClip()
                    .accessibilityIdentifier("ask-composer-add")
                field(asker)
                    .accessibilitySortPriority(1)
                if !asker.draft.isEmpty {
                    Button {
                        asker.draft = ""
                        focused.wrappedValue = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color(palette.muted))
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityLabel("Clear question")
                    .accessibilityIdentifier("ask-clear")
                    .frame(height: AskBar.height)
                    .modifier(AskRise(open: open, wait: 0.05))
                }
            }
            .overlay(alignment: .trailing) {
                if fromBar {
                    AskPromptMark(asker: asker).padding(.trailing, Space.row).modifier(AskRise(open: !open, wait: 0))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .modifier(AskRise(open: open || fromBar, wait: 0.05))
            HStack(spacing: Space.tight) {
                provider
                Spacer(minLength: 0)
                Button {
                    asker.composing = false
                } label: {
                    Image(systemName: "chevron.down")
                        .symbol(.body, weight: .medium, mac: 15)
                        .foregroundStyle(Color(palette.muted))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(InklingPressStyle())
                .accessibilityLabel("Close Ask")
                .accessibilityHint("Keeps your unsent question")
                .accessibilityIdentifier("ask-close")
                send(asker)
            }
            .padding(.leading, Space.near)
            .frame(height: PhoneTabDock.tabClearance)
            .modifier(AskRise(open: open, wait: 0.05))
        }
        .padding(.horizontal, Space.row)
        .frame(maxWidth: PhoneTabDock.maxWidth)
        .frame(maxWidth: .infinity)
        // Give the answer the space once it arrives. Opening Ask again always
        // offers the current page's actions, even with a previous conversation.
        .onChange(of: asker.turns.last?.made) { answeredHere = !asker.turns.isEmpty }
        #else
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                chips(asker)
                Button {
                    asker.composing = false
                } label: {
                    Image(systemName: "xmark")
                        .symbol(.small, weight: .semibold, mac: 11)
                        .foregroundStyle(Color(palette.muted))
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("ask-close")
            }
            field(asker)
            HStack(spacing: 8) {
                add
                provider
                Spacer(minLength: 0)
                send(asker)
            }
        }
        .padding(14)
        .background(Color(palette.surface))
        #endif
    }

    /// What goes with the question: the screen, the selection, attached books. On iPhone the
    /// field's own words name the screen, so the row shows only once there is more.
    private func chips(_ asker: Asker) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.near.mac(6)) {
                Chip(symbol: symbol(asker.place), words: asker.label)
                if asker.selected != nil {
                    Chip(symbol: "text.cursor", words: "Selection", on: asker.withSelection) { asker.withSelection.toggle() }
                        .accessibilityIdentifier("ask-selection")
                }
                ForEach(asker.attached, id: \.id) { item in
                    Chip(symbol: item.kind == .article ? "doc.text" : "book.closed", words: item.title, on: true) {
                        asker.attached.removeAll { $0.id == item.id }
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    /// One line to start, growing with the question up to a few.
    private func field(_ asker: Asker) -> some View {
        @Bindable var asker = asker
        let prompt = typeSize.isAccessibilitySize ? "Ask a question" : asker.place.prompt
        #if os(iOS)
        let hint: Text? = nil
        #else
        let hint = palette.prompt(prompt)
        #endif
        return TextField("", text: $asker.draft, prompt: hint, axis: vertical ? .vertical : .horizontal)
            .lineLimit(1...5)
            .textFieldStyle(.plain)
            .font(.inter(.reading, mac: 16))
            .foregroundStyle(Color(palette.ink))
            .focused(focused)
            .onSubmit { submit(asker) }
            .submitLabel(.send)
            .accessibilityLabel(asker.place.prompt)
            .accessibilityIdentifier("ask-field")
            #if os(iOS)
            .modifier(AskRise(open: open || !fromBar || asker.draft.isEmpty, wait: 0))
            .padding(.vertical, Space.row)
            .frame(minHeight: AskBar.height)
            .background(alignment: .leading) {
                // The bar's words, drawn here so they fade from violet as the field takes them over,
                // and come back in place of a question left unsent.
                if fromBar || asker.draft.isEmpty {
                    Text(prompt)
                        .font(.inter(.body))
                        .foregroundStyle(Color(open ? palette.muted : palette.ask))
                        .opacity(asker.draft.isEmpty || !open ? 1 : 0)
                        .animation(still ? InklingMotion.reduced : InklingMotion.place, value: open)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            #endif
    }

    #if os(macOS)
    private var add: some View {
        Button {
            shelf.asker.openAdd()
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(
                    Circle()
                        .fill(palette.isDark ? Color.white.opacity(0.13) : Color(palette.segment))
                )
                .frame(width: target, height: target)
                .contentShape(Circle())
        }
        .buttonStyle(InklingPressStyle(scale: 0.90, pressedOpacity: 0.8))
        .foregroundStyle(Color(palette.ask))
        .accessibilityLabel("Add to question")
        .accessibilityIdentifier("ask-composer-add")
    }
    #endif

    private var provider: some View {
        Button {
            shelf.asker.choosingProvider = true
        } label: {
            HStack(spacing: Space.tight) {
                Text(providerLabel(provider: shelf.currentProvider))
                    .font(.inter(.small, weight: .medium, mac: 13))
                Image(systemName: "chevron.down")
                    .symbol(.caption, weight: .semibold, mac: 9)
            }
            .foregroundStyle(Color(palette.muted))
            .padding(.horizontal, Space.row.mac(11))
            .frame(height: 32)
            .background(
                Capsule()
                    .fill(palette.isDark ? Color.white.opacity(0.10) : Color(palette.segment))
            )
            #if os(iOS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
        }
        .buttonStyle(InklingPressStyle(scale: 0.95, pressedOpacity: 0.82))
        .accessibilityIdentifier("ask-provider")
    }

    private func submit(_ asker: Asker) {
        guard !asker.busy, !asker.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        asker.send()
        #if os(iOS)
        focused.wrappedValue = false
        #endif
    }

    private func send(_ asker: Asker) -> some View {
        let empty = asker.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            if asker.busy { asker.cancel() } else { submit(asker) }
        } label: {
            Image(systemName: asker.busy ? "stop.fill" : "arrow.up")
                .symbol(asker.busy ? .small : .body, weight: .bold, mac: asker.busy ? 11 : 14)
                .foregroundStyle(Color(empty && !asker.busy ? palette.muted : palette.surface))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color(empty && !asker.busy ? palette.segment : palette.ask)))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: target, height: target)
                .contentShape(Circle())
        }
        .buttonStyle(InklingPressStyle(scale: 0.90, pressedOpacity: 0.82))
        .disabled(empty && !asker.busy)
        .accessibilityLabel(asker.busy ? "Stop" : "Send")
        .accessibilityIdentifier("ask-send")
    }

    /// No control on iPhone is under 44 pt; inline buttons are 32 on the Mac.
    private var target: CGFloat { vertical ? 44 : 32 }

    private var vertical: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    private func symbol(_ place: AskPlace) -> String {
        switch place {
        case .screen(let section): section.symbol
        case .reading(let model): model.item.kind == .article ? "doc.text" : "book.closed"
        case .writing: "pencil.line"
        }
    }
}

#if os(iOS)
private struct ReadingShortcuts: View {
    @Environment(\.palette) private var palette
    let asker: Asker
    let run: (AskSuggestion) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.near) { actions }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: Space.tight) { actions }
        }
        .padding(.horizontal, Space.tight)
    }

    private var actions: some View {
        ForEach(asker.readingShortcuts) { choice in
            Button { run(choice) } label: {
                Label(asker.shortcutTitle(choice), systemImage: choice.symbol)
                    .font(.inter(.small, weight: .medium))
                    .foregroundStyle(Color(palette.ask))
                    .padding(.horizontal, Space.row)
                    .padding(.vertical, Space.near)
                    .background(Color(palette.ask).opacity(0.09), in: .capsule)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(InklingPressStyle())
            .accessibilityHint("Asks your selected AI provider")
            .accessibilityIdentifier("suggest-\(choice.rawValue)")
        }
    }
}
#endif

/// What goes with a question: the screen it is asked from, the selection, an attached book.
private struct Chip: View {
    @Environment(\.palette) private var palette
    let symbol: String
    let words: String
    var on: Bool? = nil
    var toggle: (() -> Void)? = nil

    var body: some View {
        let label = HStack(spacing: Space.tight.mac(5)) {
            Image(systemName: symbol)
                .symbol(.small, weight: .medium, mac: 11)
            Text(words)
                .font(.inter(.small, weight: .medium, mac: 12))
                .lineLimit(1)
            if let on {
                Image(systemName: on ? "xmark" : "plus")
                    .symbol(.caption, weight: .bold, mac: 9)
                    .foregroundStyle(Color(palette.muted))
            }
        }
        .foregroundStyle(Color(on == false ? palette.muted : palette.ink))
        .padding(.horizontal, Space.near.mac(9))
        .frame(height: 26)
        .background(Capsule().fill(Color(palette.segment)))
        .frame(maxWidth: 240, alignment: .leading)

        if let toggle {
            Button(action: toggle) { label.frame(minHeight: 44).contentShape(.rect) }
                .buttonStyle(.plain)
        } else {
            label
                .accessibilityIdentifier("ask-context")
        }
    }
}

/// One turn: where it was asked, the question, and the answer with its citations.
struct TurnView: View {
    @Environment(\.palette) private var palette
    let turn: Turn
    let streaming: Bool
    let open: (Citation) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.near) {
            Text(turn.context)
                .font(.inter(.small, weight: .medium, mac: 12))
                .foregroundStyle(Color(palette.muted))
                .lineLimit(1)
            Text(turn.asked)
                .font(.inter(.body, weight: .semibold))
                .foregroundStyle(Color(palette.ink))
                .fixedSize(horizontal: false, vertical: true)
            if turn.edit {
                Text(turn.answer)
                    .font(.inter(.body, mac: 14))
                    .foregroundStyle(Color(palette.muted))
            } else if streaming && turn.answer.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .padding(.vertical, Space.tight)
            } else {
                Text(Self.marked(turn.answer, palette: palette))
                    .font(.serif(.reading))
                    .lineSpacing(5)
                    .foregroundStyle(Color(palette.ink))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.tight.mac(2))
            }
            if !turn.citations.isEmpty {
                VStack(spacing: Space.near.mac(6)) {
                    ForEach(turn.citations, id: \.n) { citation in
                        CitationRow(citation: citation) { open(citation) }
                    }
                }
                .padding(.top, Space.near.mac(6))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(streaming ? "ask-pending" : "ask-turn")
    }

    /// The answer with each citation number raised and in Link.
    static func marked(_ answer: String, palette: Palette) -> AttributedString {
        var out = AttributedString(answer)
        for match in answer.matches(of: /\[(\d+)\]/).reversed() {
            guard let lower = AttributedString.Index(match.range.lowerBound, within: out),
                  let upper = AttributedString.Index(match.range.upperBound, within: out) else { continue }
            var mark = AttributedString(String(match.output.1))
            mark.font = .inter(.small, weight: .semibold, mac: 11)
            mark.foregroundColor = Color(palette.link)
            mark.baselineOffset = 6
            out.replaceSubrange(lower..<upper, with: mark)
        }
        return out
    }
}

/// A cited passage: its number, where it is, and its opening words. Choosing it opens it.
private struct CitationRow: View {
    @Environment(\.palette) private var palette
    let citation: Citation
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: Space.near.mac(10)) {
                Text("\(citation.n)")
                    .font(.inter(.small, weight: .semibold, mac: 12))
                    .foregroundStyle(Color(palette.link))
                    .frame(width: 14, alignment: .leading)
                VStack(alignment: .leading, spacing: Space.tight.mac(3)) {
                    Text(citation.place.isEmpty ? citation.title : "\(citation.title) · \(citation.place)")
                        .font(.inter(.small, weight: .medium, mac: 13))
                        .foregroundStyle(Color(palette.ink))
                        .lineLimit(1)
                    Text(citation.words)
                        .font(.custom(Fonts.serifItalic, size: 14, relativeTo: .callout))
                        .foregroundStyle(Color(palette.muted))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .symbol(.small, weight: .semibold, mac: 11)
                    .foregroundStyle(Color(palette.muted))
            }
            .padding(.horizontal, Space.row)
            .padding(.vertical, Space.near.mac(10))
            .background(RoundedRectangle(cornerRadius: Corner.card, style: .continuous).fill(Color(palette.segment)))
            .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: 0.975, pressedOpacity: 0.85))
        .accessibilityIdentifier("citation-\(citation.n)")
    }
}

/// The + sheet: what fits the screen, as large tiles, then what can go with the question.
struct AskAddSheet: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @State private var choosing = false

    var body: some View {
        let asker = shelf.asker
        VStack(alignment: .leading, spacing: Space.inset.mac(18)) {
            HStack {
                Text("Add to question")
                    .font(.inter(.body, weight: .semibold))
                    .foregroundStyle(Color(palette.ink))
                Spacer()
                Button {
                    asker.adding = false
                } label: {
                    Image(systemName: "xmark")
                        .symbol(.small, weight: .semibold, mac: 13)
                        .foregroundStyle(Color(palette.muted))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color(palette.segment)))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(InklingPressStyle(scale: 0.90, pressedOpacity: 0.8))
                .accessibilityLabel("Close")
                .accessibilityIdentifier("ask-add-close")
            }
            .padding(.bottom, -Space.near)

            if !asker.suggestions.isEmpty {
                HStack(spacing: Space.near.mac(10)) {
                    ForEach(asker.suggestions) { suggestion in
                        Button {
                            asker.run(suggestion)
                        } label: {
                            VStack(spacing: Space.near) {
                                Image(systemName: suggestion.symbol)
                                    .symbol(.title, mac: 18)
                                    .frame(width: 28, height: 28)
                                Text(suggestion.title)
                                    .font(.inter(.small, weight: .medium, mac: 13))
                            }
                            .foregroundStyle(Color(palette.ink))
                            .frame(maxWidth: .infinity, minHeight: 78)
                            .background {
                                RoundedRectangle(cornerRadius: Corner.card.mac(14), style: .continuous)
                                    .fill(Color(palette.segment))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: Corner.card.mac(14), style: .continuous)
                                            .strokeBorder(Color(palette.hairline).opacity(0.6), lineWidth: 0.5)
                                    }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(InklingPressStyle(scale: 0.96, pressedOpacity: 0.85))
                        .accessibilityIdentifier("suggest-\(suggestion.rawValue)")
                    }
                }
            }

            VStack(spacing: 0) {
                if asker.selected != nil {
                    row(symbol: "text.cursor", words: "The selection", trailing: asker.withSelection ? "checkmark" : nil) {
                        asker.withSelection.toggle()
                    }
                    Divider().overlay(Color(palette.hairline)).padding(.leading, (Space.row + Space.group + Space.row).mac(44))
                }
                row(symbol: "book.closed", words: "A book or article", trailing: "chevron.right") { choosing = true }
                    .accessibilityIdentifier("attach-item")
            }
            .background {
                RoundedRectangle(cornerRadius: Corner.card.mac(16), style: .continuous)
                    .fill(Color(palette.segment))
                    .overlay {
                        RoundedRectangle(cornerRadius: Corner.card.mac(16), style: .continuous)
                            .strokeBorder(Color(palette.hairline), lineWidth: 0.5)
                    }
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.row.mac(14))
        .padding(.bottom, Space.near.mac(10))
        .frame(maxWidth: .infinity, alignment: .top)
        .background(Color(palette.ground))
        .sheet(isPresented: $choosing) {
            AttachList()
                .environment(\.palette, palette)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask-add-sheet")
    }

    private func row(symbol: String, words: String, trailing: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.row) {
                Image(systemName: symbol)
                    .symbol(.body, mac: 15)
                    .frame(width: Space.group.mac(22))
                Text(words)
                    .font(.inter(.body))
                Spacer()
                if let trailing {
                    Image(systemName: trailing)
                        .symbol(.small, weight: .semibold, mac: 12)
                        .foregroundStyle(Color(palette.muted))
                }
            }
            .foregroundStyle(Color(palette.ink))
            .padding(.horizontal, Space.row.mac(14))
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: 0.97, pressedOpacity: 0.86))
    }
}

/// Every book and article, to attach one or more to the question.
private struct AttachList: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let asker = shelf.asker
        let words = query.trimmingCharacters(in: .whitespaces)
        let items = (shelf.books + shelf.inbox).filter { words.isEmpty || $0.title.localizedStandardContains(words) || ($0.author ?? "").localizedStandardContains(words) }
        NavigationStack {
            List(items, id: \.id) { item in
                let on = asker.attached.contains { $0.id == item.id }
                Button {
                    if on { asker.attached.removeAll { $0.id == item.id } } else { asker.attached.append(item) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: Space.tight.mac(2)) {
                            Text(item.title)
                                .font(.serif(.reading, weight: .semibold, mac: 16))
                                .foregroundStyle(Color(palette.ink))
                            if let by = item.author ?? item.site {
                                Text(by)
                                    .font(.inter(.small, mac: 12))
                                    .foregroundStyle(Color(palette.muted))
                            }
                        }
                        Spacer()
                        if on { Image(systemName: "checkmark").foregroundStyle(Color(palette.ink)) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(palette.ground))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(palette.ground))
            .searchable(text: $query, prompt: "Titles and authors")
            .navigationTitle("Attach")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                        if !asker.attached.isEmpty && !asker.composing {
                            asker.adding = false
                            asker.composing = true
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 480)
        #endif
    }
}

#if os(macOS)
/// The Ask bar on the Mac, at the foot of the page: the pill, which grows into the conversation
/// and the composer, or the + sheet.
struct MacAskDock: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var still
    /// Only a live gesture can fold Ask. Reflow, restoration and other
    /// programmatic bounds changes leave it alone.
    @State private var scroll = LiveScroll()

    private final class LiveScroll {
        weak var view: NSScrollView?
        var y: CGFloat = 0
        var intent = ScrollIntent()
    }

    /// Grow from the bar at the foot of the page.
    private var grow: AnyTransition {
        still ? .opacity : .scale(scale: 0.96, anchor: .bottom).combined(with: .opacity)
    }

    var body: some View {
        let asker = shelf.asker
        let effectivePalette = navigator.macDetailPalette ?? palette
        Group {
            Group {
                if asker.adding {
                    AskAddSheet()
                        .fixedSize(horizontal: false, vertical: true)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color(effectivePalette.hairline), lineWidth: 1) }
                        .shadow(color: .black.opacity(effectivePalette.isDark ? 0.35 : 0.1), radius: 24, y: 10)
                        .onExitCommand { asker.adding = false }
                        .transition(grow)
                } else if asker.composing {
                    AskPanel()
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color(effectivePalette.hairline), lineWidth: 1) }
                        .shadow(color: .black.opacity(effectivePalette.isDark ? 0.35 : 0.1), radius: 24, y: 10)
                        .onExitCommand { asker.composing = false }
                        .transition(grow)
                } else {
                    AskBar(place: asker.place)
                        .frame(height: 44)
                        .glassEffect(
                            .regular.tint(Color(effectivePalette.surface).opacity(effectivePalette.isDark ? 0.82 : 0.50)),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Color(effectivePalette.hairline), lineWidth: 0.75)
                        }
                        .frame(maxWidth: navigator.askFolded ? 220 : .infinity)
                        .transition(.opacity)
                }
            }
            .environment(\.palette, effectivePalette)
            .environment(\.colorScheme, effectivePalette.isDark ? .dark : .light)
        }
        .frame(maxWidth: 620)
        .animation(still ? InklingMotion.reduced : InklingMotion.place, value: navigator.askFolded)
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.willStartLiveScrollNotification)) { note in
            guard let view = note.object as? NSScrollView else { return }
            scroll.view = view
            scroll.y = max(0, view.contentView.bounds.minY)
            scroll.intent = ScrollIntent()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didLiveScrollNotification)) { note in
            guard let view = note.object as? NSScrollView, view === scroll.view,
                  let page = view.documentView, page.isFlipped,
                  page.frame.height > view.contentView.bounds.height else { return }
            let y = max(0, view.contentView.bounds.minY)
            defer { scroll.y = y }
            guard !asker.composing, !asker.adding else { return }
            if case .reading(let reader) = asker.place, !reader.ready { return }
            let folded = y > 0 && scroll.intent.hidden(after: y - scroll.y, currently: navigator.askFolded)
            if navigator.askFolded != folded { navigator.askFolded = folded }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .animation(still ? InklingMotion.reduced : InklingMotion.place, value: asker.composing)
        .animation(still ? InklingMotion.reduced : InklingMotion.place, value: asker.adding)
        .sheet(isPresented: Binding(get: { asker.choosingProvider }, set: { asker.choosingProvider = $0 })) {
            ProviderPanel()
                .frame(width: 420, height: 300)
        }
    }
}
#endif

#if os(iOS)
/// The paper under the tabs on iPhone, and Ask. The tab bar's line is the paper's top edge: Ask
/// lifts it into the top of the composer, which grows up around the prompt that was already
/// there, and reading folds it down to the foot of the screen. It is never a sheet and never dims
/// the page. A tap above it closes it, and so does putting the keyboard away before anything is
/// asked.
struct PhoneAskDock<Tabs: View>: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var still
    @AppStorage("inkling.compactReader") private var compactReader = true
    let folded: Bool
    let drop: CGFloat
    let line: TabLine
    /// Whether folding leaves the line at the foot of the page, or takes it away too.
    let keepsLine: Bool
    /// In the place of the composer's own buttons.
    @ViewBuilder let tabs: Tabs
    @State private var availableHeight: CGFloat = 0
    /// The composer stays until the line is back on the bar.
    @State private var mounted = false
    @State private var open = false

    private var transcriptLimit: CGFloat {
        guard availableHeight > 0 else { return 340 }
        return min(390, max(84, availableHeight - shelf.asker.keyboard - 228))
    }

    private var hasPrompt: Bool {
        guard !folded else { return false }
        if case .reading = shelf.asker.place { return !compactReader }
        return true
    }

    var body: some View {
        let asker = shelf.asker
        let down = folded && !open
        let move = still ? InklingMotion.reduced : InklingMotion.place
        ZStack(alignment: .bottom) {
            if asker.composing {
                Color.clear
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { asker.composing = false }
                    .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                if mounted {
                    AskPanel(maxTranscriptHeight: transcriptLimit, open: open, fromBar: hasPrompt, ready: rise)
                        .accessibilityAction(.escape) { asker.composing = false }
                        .accessibilityHidden(!asker.composing)
                        .allowsHitTesting(asker.composing)
                        .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: open ? nil : PhoneTabDock.tabClearance, alignment: .bottom)
            .clipShape(BelowTheLine(prompt: hasPrompt ? PhoneTabDock.reservedHeight : 0))
            .background(alignment: .bottom) { tabs }
            .background(alignment: .top) {
                paper(faded: open || down)
                    .opacity(down && !keepsLine ? 0 : 1)
                    .allowsHitTesting(asker.composing)
                    .id(still ? (open ? 1 : down ? 2 : 0) : 0)
                    .transition(.opacity)
            }
            .offset(y: down ? drop : 0)
            .animation(move, value: down)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .tint(Color(palette.ink))
        .onChange(of: asker.keyboard) { settle() }
        .onChange(of: navigator.editingText) { settle() }
        .onChange(of: asker.composing, initial: true) {
            if asker.composing {
                asker.raised = true
                if mounted { rise() } else { mounted = true }
            } else if mounted {
                // As a crossfade too: any shorter, and the page's prompt is back under paper still coming down.
                withAnimation(InklingMotion.place) { open = false } completion: {
                    guard !asker.composing else { return }
                    mounted = false
                    settle()
                }
            }
        }
    }

    /// Lets go of the keyboard once it has gone, or once the draft has taken it over.
    private func settle() {
        if !mounted, shelf.asker.keyboard == 0 || navigator.editingText { shelf.asker.raised = false }
    }

    private func rise() {
        withAnimation(still ? InklingMotion.reduced : InklingMotion.place) { open = shelf.asker.composing }
    }

    /// The paper from the line down, and the page fading out just above it once it has moved off
    /// the page's own footer.
    private func paper(faded: Bool) -> some View {
        // On past the home indicator, and behind the keyboard.
        let beyond: CGFloat = 400
        return Color(palette.ground)
            .animation(InklingMotion.touch, value: palette)
            .overlay(alignment: .top) {
                FooterFade(ground: Color(palette.ground)).opacity(faded ? 1 : 0)
            }
            .overlay(alignment: .top) { line.frame(height: TabLine.height) }
            .padding(.bottom, -beyond)
    }
}
#endif
