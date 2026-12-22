import InklingCore
import SwiftUI

/// The native writing page: TextKit 2 live Markdown on Inkling's paper, and inline review over the
/// same column when the writer asks the Ask bar for changes.
struct WritingView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.appColorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let documentId: String
    @State private var model: WritingModel?
    @State private var readFailed = false
    @State private var attempt = 0
    @State private var showingAppearance = false
    #if os(iOS)
    @State private var editorFocused = false
    @State private var viewWidth: CGFloat = 390
    #endif

    init(documentId: String, initialModel: WritingModel? = nil) {
        self.documentId = documentId
        _model = State(initialValue: initialModel)
    }

    var body: some View {
        let look = shelf.writingLook.scaled(for: typeSize)
        let palette = Self.palette(look.tone, shelf: shelf, scheme: scheme)
        #if os(iOS)
        let column = min(CGFloat(look.pageWidth), max(280, viewWidth - 44))
        let style = WritingStyle.make(look: look, palette: palette, column: column, isPhone: true)
        #else
        let column = CGFloat(look.pageWidth)
        let style = WritingStyle.make(look: look, palette: palette, column: column, isPhone: false)
        #endif

        ZStack {
            Color(palette.ground).ignoresSafeArea()

            if readFailed {
                ContentUnavailableView {
                    Text("Couldn’t open this draft")
                        .font(.serif(.page, mac: 23))
                        .foregroundStyle(Color(palette.ink))
                } description: {
                    Text("Inkling couldn’t read the file. Your draft hasn’t been changed.")
                        .font(.inter(.body))
                        .foregroundStyle(Color(palette.muted))
                } actions: {
                    Button("Retry") { attempt += 1 }
                        .buttonStyle(InklingPrimaryButtonStyle())
                        .accessibilityIdentifier("retry-draft")
                }
            } else if let model {
                VStack(spacing: 0) {
                    if let snapshot = model.snapshot, model.isAsking || model.isReviewing {
                        VersionBar(model: model, snapshot: snapshot, palette: palette, column: column)
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }

                    ZStack(alignment: .bottom) {
                        if case .reviewing(_, let segments) = model.snapshot?.state {
                            InlineReviewView(
                                model: model,
                                segments: segments,
                                nextPending: model.nextPendingId,
                                style: style
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            #if os(macOS)
                            WritingTextView(model: model, style: style, editable: !model.isAsking)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            #else
                            WritingTextView(model: model, style: style, editable: !model.isAsking, isFocused: $editorFocused)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            #endif
                        }

                        #if os(macOS)
                        LinearGradient(
                            colors: [Color(palette.ground).opacity(0), Color(palette.ground)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 48)
                        .allowsHitTesting(false)
                        #endif
                    }

                    #if os(iOS)
                    if case .reviewing(_, let segments) = model.snapshot?.state {
                        PhoneReviewSheet(model: model, segments: segments, palette: palette)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                    #endif

                    if !model.isReviewing, let notice = model.notice {
                        Notice(words: notice, missingKey: model.missingKeyProvider != nil, palette: palette, column: column) {
                            shelf.asker.choosingProvider = true
                        }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.place, value: model?.isReviewing)
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.place, value: model?.isAsking)
        #if os(iOS)
        .overlay(alignment: .bottom) { PhonePageFooter(place: model.map(AskPlace.writing)) }
        #endif
        .environment(\.palette, palette)
        #if os(iOS)
        .overlay {
            if showingAppearance {
                Color.clear
                    .contentShape(.rect)
                    .ignoresSafeArea()
                    .onTapGesture { showingAppearance = false }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewWidth = $0 }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
        .toolbarColorScheme(ReaderView.scheme(of: look.tone, palette: palette), for: .navigationBar)
        // Writing keeps its own paper even when Home follows the reader.
        .onChange(of: palette, initial: true) {
            navigator.setReaderScheme(palette.isDark ? .dark : .light, for: .writing)
            navigator.setPaperPalette(palette, for: .writing)
        }
        .onChange(of: model?.isReviewing, initial: true) { navigator.setReviewing(model?.isReviewing == true, for: .writing) }
        .onChange(of: editorFocused, initial: true) { navigator.editingText = editorFocused }
        .onChange(of: navigator.activeTabSlot) {
            if navigator.isActiveSlot(.section(.writing)), let model {
                shelf.asker.place = .writing(model)
            } else {
                model?.saveNow()
                editorFocused = false
            }
        }
        // Back on top without having left: a close turned round.
        .onChange(of: navigator.path(for: .section(.writing)).last == .document(documentId)) { _, top in
            if top, let model { shelf.asker.place = .writing(model) }
        }
        .onDisappear {
            // A draft opened in its place has set its own by now.
            let drafting = navigator.path(for: .section(.writing)).contains { if case .document = $0 { true } else { false } }
            if !drafting {
                navigator.setReaderScheme(nil, for: .writing)
                navigator.setPaperPalette(nil, for: .writing)
                navigator.setReviewing(false, for: .writing)
                navigator.editingText = false
            }
        }
        #else
        .navigationTitle(model?.title ?? "Writing")
        .navigationSubtitle(subtitle)
        .onChange(of: palette, initial: true) {
            navigator.macDetailPalette = palette
        }
        .onDisappear {
            if (navigator.section == .writing && navigator.document == nil)
                || (navigator.section != .writing && navigator.selection == nil)
            {
                navigator.macDetailPalette = nil
            }
        }
        #endif
        .toolbar {
            #if os(iOS)
            PageBack()
            ToolbarItem(placement: .principal) {
                if let model {
                    Text(statusLine(for: model))
                        .font(.inter(.small, weight: .medium))
                        .foregroundStyle(Color(palette.muted))
                        .monospacedDigit()
                        .accessibilityIdentifier("writing-status")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if editorFocused {
                    Button("Done") { editorFocused = false }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("done-typing")
                } else if model != nil {
                    Button("Appearance", systemImage: "textformat.size") { showingAppearance = true }
                        .accessibilityIdentifier("writing-appearance")
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                Button("Appearance", systemImage: "textformat.size") { showingAppearance = true }
                    .popover(isPresented: $showingAppearance, arrowEdge: .bottom) {
                        AppearancePanel(target: .writing)
                    }
                    .accessibilityIdentifier("writing-appearance")
            }
            #endif
        }
        #if os(iOS)
        .sheet(isPresented: $showingAppearance) {
            ReaderView.appearanceSheet(palette: palette, typeSize: typeSize) {
                AppearancePanel(target: .writing)
            }
        }
        #endif
        .task(id: OpenDraft(id: documentId, attempt: attempt)) {
            readFailed = false
            if let existing = model, existing.id == documentId {
                shelf.activeWriter = existing
                #if os(iOS)
                if navigator.isActiveSlot(.section(.writing)) { shelf.asker.place = .writing(existing) }
                #else
                shelf.asker.place = .writing(existing)
                #endif
                return
            }
            model?.saveNow()
            if shelf.activeWriter === model { shelf.activeWriter = nil }
            if case .writing(let previous) = shelf.asker.place, previous === model {
                shelf.asker.place = .screen(.writing)
            }
            model = nil
            let documents = shelf.documents
            let id = documentId
            let loaded: String
            do {
                loaded = try await Shelf.offMain { try documents.read(id: id) }
            } catch {
                if !Task.isCancelled { readFailed = true }
                return
            }
            guard !Task.isCancelled else { return }
            shelf.setLastOpenDocument(id)
            let created = WritingModel(id: id, text: loaded, shelf: shelf)
            model = created
            shelf.activeWriter = created
            #if os(iOS)
            if navigator.isActiveSlot(.section(.writing)) { shelf.asker.place = .writing(created) }
            #else
            shelf.asker.place = .writing(created)
            #endif
        }
        .onAppear {
            if let model {
                #if os(iOS)
                if navigator.isActiveSlot(.section(.writing)) { shelf.asker.place = .writing(model) }
                #else
                shelf.asker.place = .writing(model)
                #endif
            }
        }
        .onChange(of: phase) {
            if phase != .active { model?.saveNow() }
        }
        .onDisappear {
            model?.saveNow()
            if shelf.activeWriter === model {
                shelf.activeWriter = nil
            }
        }
    }

    private var subtitle: String {
        guard let model else { return "" }
        return statusLine(for: model)
    }

    private struct OpenDraft: Equatable {
        let id: String
        let attempt: Int
    }

    private func statusLine(for model: WritingModel) -> String {
        let words = model.wordCount == 1 ? "1 word" : "\(model.wordCount) words"
        return "\(model.saved.label) · \(words)"
    }

    static func palette(_ tone: Tone, shelf: Shelf, scheme: ColorScheme) -> Palette {
        switch tone {
        case .light, .dark: shelf.palette(for: scheme == .dark ? .dark : .light)
        default: shelf.palette(for: tone)
        }
    }
}

/// The top bar shown while asking a provider or reviewing a version.
struct VersionBar: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: WritingModel
    let snapshot: RevisionSnapshot
    let palette: Palette
    let column: CGFloat

    var body: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.tight))
                             : AnyLayout(HStackLayout(spacing: Space.near.mac(10)))
        layout {
            switch snapshot.state {
            case .asking(let words):
                Text("Version \(model.versionNumber)")
                    .font(.inter(.small, weight: .semibold, mac: 13))
                    .foregroundStyle(Color(palette.ink))
                ProgressView()
                    .controlSize(.small)
                Text(progressText(words: words))
                    .font(.inter(.small, mac: 13))
                    .foregroundStyle(Color(palette.muted))
                    .lineLimit(1)
                if !stacked { Spacer(minLength: 4) }
                Button("Cancel") { model.cancelReview() }
                    .font(.inter(.small, weight: .medium, mac: 13))
                    .foregroundStyle(Color(palette.muted))
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("cancel-review")

            case .reviewing(let stats, _):
                VStack(alignment: .leading, spacing: Space.tight.mac(2)) {
                    Text("Version \(model.versionNumber)")
                        .font(.inter(.small, weight: .semibold, mac: 13))
                        .foregroundStyle(Color(palette.ink))
                    let changes = HStack(spacing: Space.tight) {
                        Text(snapshot.providerLabel)
                        Text("+\(stats.wordsAdded)").foregroundStyle(Color(palette.addedCount))
                        Text("−\(stats.wordsRemoved)").foregroundStyle(Color(palette.removedLine))
                    }
                    let accepted = Text("\(stats.accepted)/\(stats.total) accepted")
                        .accessibilityLabel("\(stats.accepted) of \(stats.total) accepted")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.tight) { changes; Text("·"); accepted }.fixedSize()
                        VStack(alignment: .leading, spacing: Space.tight.mac(2)) { changes; accepted }
                    }
                    .foregroundStyle(Color(palette.muted))
                    .font(.inter(.small, weight: .medium, mac: 11.5))
                    .monospacedDigit()
                }
                if !stacked { Spacer(minLength: 4) }
                #if os(macOS)
                Button("Back to draft") { model.finishReview() }
                    .font(.inter(13, weight: .medium, relativeTo: .callout))
                    .foregroundStyle(Color(palette.muted))
                    .buttonStyle(InklingPressStyle(scale: 0.96))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("back-to-draft")
                #endif
                Button("Accept the rest") { model.acceptRest() }
                    .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                    .fixedSize()
                    .accessibilityIdentifier("accept-rest")

            default:
                EmptyView()
            }
        }
        .padding(.horizontal, Space.row.mac(14))
        .padding(.vertical, Space.near.mac(10))
        .background(
            RoundedRectangle(cornerRadius: Corner.card)
                .fill(Color(palette.surface))
                .overlay { RoundedRectangle(cornerRadius: Corner.card).strokeBorder(Color(palette.hairline), lineWidth: 1) }
        )
        .frame(maxWidth: column)
        .padding(.horizontal, Space.page)
        .padding(.top, Space.row)
        .padding(.bottom, Space.near.mac(6))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("version-bar")
    }

    private func progressText(words: UInt32) -> String {
        switch words {
        case 0: "asking \(snapshot.providerLabel)…"
        case 1: "asking \(snapshot.providerLabel)… 1 word so far"
        default: "asking \(snapshot.providerLabel)… \(words) words so far"
        }
    }
}

/// What became of the last ask, when it brought no review: no changes, a failure, or a missing key.
private struct Notice: View {
    let words: String
    let missingKey: Bool
    let palette: Palette
    let column: CGFloat
    let addKey: () -> Void

    var body: some View {
        HStack(spacing: Space.near) {
            Text(words)
                .font(.inter(.small, weight: .medium, mac: 13))
                .foregroundStyle(Color(palette.muted))
                .lineLimit(2)
            if missingKey {
                Button("Add key…", action: addKey)
                    .font(.inter(.small, weight: .semibold, mac: 13))
                    .foregroundStyle(Color(palette.link))
                    .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: column)
        .padding(.horizontal, Space.group)
        .padding(.vertical, Space.near.mac(10))
        .accessibilityIdentifier("writing-notice")
    }
}

/// Provider choice, Keychain API key entry and optional model override.
struct ProviderPanel: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @State private var selected: AiProvider = .claude
    @State private var apiKey = ""
    @State private var modelName = ""
    @State private var loadedModelName = ""
    @State private var hasKey = false
    @State private var statusMessage: String?
    @State private var saveTask: Task<Void, Never>?
    @State private var keyCheckTask: Task<Void, Never>?
    @State private var keyOpTask: Task<Void, Never>?
    @State private var keyGeneration: UInt64 = 0
    @State private var modelWriteTask: Task<Void, Never>?

    var body: some View {
        Form {
            SettingsCard {
                InklingSegmentedControl(
                    selection: $selected,
                    options: [AiProvider.claude, .gemini, .chatGpt],
                    title: { providerLabel(provider: $0) }
                )
                .padding(.vertical, Space.tight)
            }

            SwiftUI.Section {
                SettingsCard {
                    HStack {
                        SecureField("", text: $apiKey, prompt: palette.prompt(hasKey ? "Saved in Keychain" : "Paste your \(providerLabel(provider: selected)) key"))
                            .accessibilityIdentifier("provider-key-field")
                        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Save") { saveKey() }
                                .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                        }
                    }
                    if hasKey {
                        HStack {
                            Label("Key saved", systemImage: "checkmark.circle.fill")
                                .font(.inter(.small, weight: .medium, mac: 12))
                                .foregroundStyle(Color(palette.muted))
                            Spacer()
                            Button("Remove") { removeKey() }
                                .font(.inter(.small, mac: 12))
                        }
                    }
                }
            } header: {
                palette.caption("API Key")
            }

            SwiftUI.Section {
                SettingsCard {
                    TextField("", text: $modelName, prompt: palette.prompt(providerDefaultModel(provider: selected)))
                        .onSubmit {
                            saveTask?.cancel()
                            saveTask = nil
                            saveModel(provider: selected, model: modelName)
                        }
                        .accessibilityIdentifier("provider-model-field")
                }
            } header: {
                palette.caption("Model")
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.inter(.small, mac: 12))
                    .foregroundStyle(Color(palette.muted))
            }
        }
        .settingsForm(palette)
        #if os(iOS)
        .contentMargins(.bottom, PhoneTabDock.reservedHeight + Space.row, for: .scrollContent)
        #endif
        .onAppear { load() }
        .onDisappear {
            keyCheckTask?.cancel()
            keyCheckTask = nil
            flushPendingModelSave(for: selected)
        }
        .onChange(of: selected) { oldProvider, newProvider in
            flushPendingModelSave(for: oldProvider)
            shelf.setProvider(newProvider)
            loadForProvider(newProvider)
        }
        .onChange(of: modelName) {
            scheduleSaveModel()
        }
    }

    private func load() {
        selected = shelf.ai.provider()
        loadForProvider(selected)
    }

    private func loadForProvider(_ provider: AiProvider) {
        hasKey = false
        let saved = shelf.ai.typedModel(provider: provider) ?? ""
        loadedModelName = saved
        modelName = saved
        apiKey = ""
        statusMessage = nil
        keyCheckTask?.cancel()
        keyGeneration &+= 1
        let generation = keyGeneration
        let ai = shelf.ai
        let pendingOp = keyOpTask
        keyCheckTask = Task {
            await pendingOp?.value
            guard !Task.isCancelled, generation == keyGeneration, selected == provider else { return }
            let present = (try? await Shelf.offMain { ai.hasKey(provider: provider) }) ?? false
            guard !Task.isCancelled, generation == keyGeneration, selected == provider else { return }
            hasKey = present
        }
    }

    private func saveKey() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let provider = selected
        let ai = shelf.ai
        apiKey = ""
        hasKey = true
        statusMessage = "Saved \(providerLabel(provider: provider)) key."
        keyCheckTask?.cancel()
        keyGeneration &+= 1
        let generation = keyGeneration
        let previous = keyOpTask
        keyOpTask = Task {
            await previous?.value
            do {
                let present = try await Shelf.offMain {
                    try ai.setKey(provider: provider, key: trimmed)
                    return ai.hasKey(provider: provider)
                }
                guard generation == keyGeneration, selected == provider else { return }
                hasKey = present
            } catch {
                let present = (try? await Shelf.offMain { ai.hasKey(provider: provider) }) ?? false
                guard generation == keyGeneration, selected == provider else { return }
                hasKey = present
                statusMessage = Shelf.words(error)
            }
        }
    }

    private func removeKey() {
        let provider = selected
        let ai = shelf.ai
        hasKey = false
        statusMessage = "Removed \(providerLabel(provider: provider)) key."
        keyCheckTask?.cancel()
        keyGeneration &+= 1
        let generation = keyGeneration
        let previous = keyOpTask
        keyOpTask = Task {
            await previous?.value
            do {
                let present = try await Shelf.offMain {
                    try ai.removeKey(provider: provider)
                    return ai.hasKey(provider: provider)
                }
                guard generation == keyGeneration, selected == provider else { return }
                hasKey = present
            } catch {
                let present = (try? await Shelf.offMain { ai.hasKey(provider: provider) }) ?? false
                guard generation == keyGeneration, selected == provider else { return }
                hasKey = present
                statusMessage = Shelf.words(error)
            }
        }
    }

    private func scheduleSaveModel() {
        saveTask?.cancel()
        guard modelName != loadedModelName else {
            saveTask = nil
            return
        }
        let provider = selected
        let value = modelName
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            saveModel(provider: provider, model: value)
        }
    }

    private func flushPendingModelSave(for provider: AiProvider) {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        saveModel(provider: provider, model: modelName)
    }

    private func saveModel(provider: AiProvider, model: String) {
        if provider == selected {
            loadedModelName = model
        }
        saveTask = nil
        let ai = shelf.ai
        let previous = modelWriteTask
        modelWriteTask = Task {
            await previous?.value
            _ = try? await Shelf.offMain {
                try ai.setModel(provider: provider, model: model)
            }
        }
    }
}
