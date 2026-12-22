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
        HStack(spacing: 4) {
            Button {
                shelf.asker.openAdd()
            } label: {
                Image(systemName: "paperclip")
                    .foregroundStyle(Color(palette.ask))
                    #if os(iOS)
                    .font(.system(size: 16, weight: .regular))
                    .frame(width: 30, height: 30)
                    .background(Color(palette.ask).opacity(0.10), in: Circle())
                    .frame(width: 44, height: Self.height)
                    .contentShape(Rectangle())
                    #else
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
                    #endif
            }
            .buttonStyle(InklingPressStyle(scale: 0.90, pressedOpacity: 0.8))
            .accessibilityLabel("Add to question")
            .accessibilityIdentifier("ask-add")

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

/// A page keeps its own prompt while it slides out under the next one.
private struct AskPromptLabel: View {
    let prompt: String
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let asker = shelf.asker
        let words = asker.busy ? "Answering…" : prompt
        HStack(spacing: 8) {
            Text(words)
                .font(.inter(15, relativeTo: .body))
                #if os(macOS)
                .foregroundStyle(Color(palette.ink).opacity(0.78))
                #else
                .contentTransition(.opacity)
                .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.quick, value: words)
                .foregroundStyle(Color(palette.ask))
                #endif
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 0)
            if asker.busy {
                ProgressView()
                    .controlSize(.small)
            } else if !asker.turns.isEmpty {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 13, weight: .medium))
                    #if os(iOS)
                    .foregroundStyle(Color(palette.ask))
                    #else
                    .foregroundStyle(Color(palette.muted).opacity(0.75))
                    #endif
            }
            #if os(iOS)
            if !asker.busy && asker.turns.isEmpty {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color(palette.ask))
            }
            #endif
        }
        #if os(iOS)
        .padding(.trailing, 12)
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

    var body: some View {
        let asker = shelf.asker
        let empty = asker.turns.isEmpty && asker.pending == nil && asker.problem == nil
        VStack(spacing: 0) {
            if !empty {
                transcript(asker)
                Rectangle()
                    .fill(Color(palette.hairline))
                    .frame(height: 0.5)
            }
            Composer(focused: $focused)
        }
        #if os(macOS)
        .background(Color(palette.surface))
        #endif
        .onAppear {
            #if os(iOS)
            if case .reading = asker.place { return }
            focused = !asker.busy
            #else
            focused = !asker.busy && asker.turns.isEmpty
            #endif
        }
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
        let visibleHeight = min(max(height, 1), limit)
        let overflows = height > limit
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(asker.turns.enumerated()), id: \.offset) { index, turn in
                        // Keep the new answer below the scroll fade when it
                        // lands at the top of an overflowing conversation.
                        TurnView(turn: turn, streaming: false, open: open)
                            .padding(.top, 22)
                            .id(index)
                    }
                    if let pending = asker.pending {
                        TurnView(turn: pending, streaming: true, open: open)
                            .padding(.top, 22)
                    }
                    if let problem = asker.problem {
                        HStack(spacing: 10) {
                            Text(problem)
                                .font(.inter(13, relativeTo: .footnote))
                                .foregroundStyle(Color(palette.muted))
                            if asker.missingKey {
                                Button("Add key…") { asker.choosingProvider = true }
                                    .font(.inter(13, weight: .semibold, relativeTo: .footnote))
                                    .foregroundStyle(Color(palette.link))
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 22)
                        .accessibilityIdentifier("ask-problem")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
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
    #endif
    var focused: FocusState<Bool>.Binding

    var body: some View {
        @Bindable var asker = shelf.asker
        #if os(iOS)
        let offerShortcuts = focused.wrappedValue ? asker.draft.isEmpty : !answeredHere
        VStack(alignment: .leading, spacing: 6) {
            if asker.selected != nil || !asker.attached.isEmpty {
                chips(asker)
            }
            if offerShortcuts && !asker.busy && !asker.readingShortcuts.isEmpty {
                ReadingShortcuts(asker: asker) { suggestion in
                    asker.run(suggestion)
                    focused.wrappedValue = false
                }
            }
            HStack(spacing: 4) {
                field(asker).padding(.leading, 6)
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
                }
            }
            .frame(minHeight: 44)
            HStack(spacing: 4) {
                add
                provider
                Spacer(minLength: 0)
                Button {
                    asker.composing = false
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .medium))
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
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 4)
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
                        .font(.system(size: 11, weight: .semibold))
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
            HStack(spacing: 6) {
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
        return TextField("", text: $asker.draft, prompt: palette.prompt(prompt), axis: vertical ? .vertical : .horizontal)
            .lineLimit(1...5)
            .textFieldStyle(.plain)
            .font(.inter(16, relativeTo: .body))
            .foregroundStyle(Color(palette.ink))
            .focused(focused)
            .onSubmit { submit(asker) }
            .submitLabel(.send)
            .accessibilityLabel(asker.place.prompt)
            .accessibilityIdentifier("ask-field")
    }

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

    private var provider: some View {
        Button {
            shelf.asker.choosingProvider = true
        } label: {
            HStack(spacing: 4) {
                Text(providerLabel(provider: shelf.currentProvider))
                    .font(.inter(13, weight: .medium, relativeTo: .footnote))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Color(palette.muted))
            .padding(.horizontal, 11)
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
                .font(.system(size: asker.busy ? 11 : 14, weight: .bold))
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
            HStack(spacing: 8) { actions }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { actions }
        }
        .padding(.horizontal, 3)
    }

    private var actions: some View {
        ForEach(asker.readingShortcuts) { choice in
            Button { run(choice) } label: {
                Label(asker.shortcutTitle(choice), systemImage: choice.symbol)
                    .font(.inter(13, weight: .medium, relativeTo: .footnote))
                    .foregroundStyle(Color(palette.ask))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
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
        let label = HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
            Text(words)
                .font(.inter(12, weight: .medium, relativeTo: .caption))
                .lineLimit(1)
            if let on {
                Image(systemName: on ? "xmark" : "plus")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(palette.muted))
            }
        }
        .foregroundStyle(Color(on == false ? palette.muted : palette.ink))
        .padding(.horizontal, 9)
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
        VStack(alignment: .leading, spacing: 8) {
            Text(turn.context)
                .font(.inter(12, weight: .medium, relativeTo: .caption))
                .foregroundStyle(Color(palette.muted))
                .lineLimit(1)
            Text(turn.asked)
                .font(.inter(15, weight: .semibold, relativeTo: .body))
                .foregroundStyle(Color(palette.ink))
                .fixedSize(horizontal: false, vertical: true)
            if turn.edit {
                Text(turn.answer)
                    .font(.inter(14, relativeTo: .callout))
                    .foregroundStyle(Color(palette.muted))
            } else if streaming && turn.answer.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .padding(.vertical, 4)
            } else {
                Text(Self.marked(turn.answer, palette: palette))
                    .font(.serif(17, relativeTo: .body))
                    .lineSpacing(5)
                    .foregroundStyle(Color(palette.ink))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            if !turn.citations.isEmpty {
                VStack(spacing: 6) {
                    ForEach(turn.citations, id: \.n) { citation in
                        CitationRow(citation: citation) { open(citation) }
                    }
                }
                .padding(.top, 6)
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
            mark.font = .inter(11, weight: .semibold, relativeTo: .caption)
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
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(citation.n)")
                    .font(.inter(12, weight: .semibold, relativeTo: .caption))
                    .foregroundStyle(Color(palette.link))
                    .frame(width: 14, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(citation.place.isEmpty ? citation.title : "\(citation.title) · \(citation.place)")
                        .font(.inter(13, weight: .medium, relativeTo: .footnote))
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
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(palette.muted))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(palette.segment)))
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
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Add to question")
                    .font(.inter(15, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color(palette.ink))
                Spacer()
                Button {
                    asker.adding = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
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
            .padding(.bottom, -8)

            if !asker.suggestions.isEmpty {
                HStack(spacing: 10) {
                    ForEach(asker.suggestions) { suggestion in
                        Button {
                            asker.run(suggestion)
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: suggestion.symbol)
                                    .font(.system(size: 18, weight: .regular))
                                    .frame(width: 28, height: 28)
                                Text(suggestion.title)
                                    .font(.inter(13, weight: .medium, relativeTo: .footnote))
                            }
                            .foregroundStyle(Color(palette.ink))
                            .frame(maxWidth: .infinity, minHeight: 78)
                            .background {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(palette.segment))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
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
                    Divider().overlay(Color(palette.hairline)).padding(.leading, 44)
                }
                row(symbol: "book.closed", words: "A book or article", trailing: "chevron.right") { choosing = true }
                    .accessibilityIdentifier("attach-item")
            }
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(palette.segment))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color(palette.hairline), lineWidth: 0.5)
                    }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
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
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .frame(width: 22)
                Text(words)
                    .font(.inter(15, relativeTo: .body))
                Spacer()
                if let trailing {
                    Image(systemName: trailing)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(palette.muted))
                }
            }
            .foregroundStyle(Color(palette.ink))
            .padding(.horizontal, 14)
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.serif(16, weight: .semibold, relativeTo: .body))
                                .foregroundStyle(Color(palette.ink))
                            if let by = item.author ?? item.site {
                                Text(by)
                                    .font(.inter(12, relativeTo: .caption))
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
        .animation(still ? InklingMotion.reduced : InklingMotion.snappy, value: navigator.askFolded)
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
        .animation(still ? InklingMotion.reduced : InklingMotion.snappy, value: asker.composing)
        .animation(still ? InklingMotion.reduced : InklingMotion.snappy, value: asker.adding)
        .sheet(isPresented: Binding(get: { asker.choosingProvider }, set: { asker.choosingProvider = $0 })) {
            ProviderPanel()
                .frame(width: 420, height: 300)
        }
    }
}
#endif

#if os(iOS)
/// The composer on iPhone, as in Capy's: a card sitting on the keyboard that opens as one line and
/// grows with the question, with the conversation above it once there is one. It is never a
/// sheet and never dims the page. A tap above it closes it, and so does putting the keyboard away
/// before anything is asked.
struct PhoneAskDock: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var availableHeight: CGFloat = 0

    private var effectivePalette: Palette {
        navigator.activePalette ?? palette
    }

    private var transcriptLimit: CGFloat {
        guard availableHeight > 0 else { return 340 }
        return min(390, max(84, availableHeight - 228))
    }

    var body: some View {
        let asker = shelf.asker
        ZStack(alignment: .bottom) {
            if asker.composing {
                Color.clear
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { asker.composing = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                VStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: Color(effectivePalette.ground).opacity(0), location: 0.0),
                            .init(color: Color(effectivePalette.ground).opacity(0.85), location: 0.6),
                            .init(color: Color(effectivePalette.ground), location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 30)
                    Color(effectivePalette.ground)
                        .frame(height: 10)
                        .background(Color(effectivePalette.ground).ignoresSafeArea(.container, edges: .bottom))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
                AskPanel(maxTranscriptHeight: transcriptLimit)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .glassEffect(
                        .regular.tint(Color(effectivePalette.surface).opacity(effectivePalette.isDark ? 0.84 : 0.86)),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(
                                effectivePalette.isDark
                                    ? Color.white.opacity(0.11)
                                    : Color(effectivePalette.hairline).opacity(0.65),
                                lineWidth: 0.5
                            )
                    }
                    .shadow(color: .black.opacity(effectivePalette.isDark ? 0.28 : 0.08), radius: 18, y: 6)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    // The page fades out just above the card, so a large title passes under it
                    // instead of being cut across by its edge.
                    .background(alignment: .top) {
                        LinearGradient(
                            stops: [
                                .init(color: Color(effectivePalette.ground).opacity(0), location: 0.0),
                                .init(color: Color(effectivePalette.ground), location: 0.62),
                                .init(color: Color(effectivePalette.ground), location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 64)
                        .offset(y: -40)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .accessibilityAction(.escape) { asker.composing = false }
                    .transition(still ? .opacity : .offset(y: 14).combined(with: .opacity))
            }
        }
        .allowsHitTesting(asker.composing)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .environment(\.palette, effectivePalette)
        .environment(\.colorScheme, effectivePalette.isDark ? .dark : .light)
        .tint(Color(effectivePalette.ink))
        .animation(still ? InklingMotion.reduced : InklingMotion.snappy, value: asker.composing)
    }
}
#endif
