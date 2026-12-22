import InklingCore
import SwiftUI

/// The reader: the item's text in reading's face on its paper, the place kept as it scrolls, and
/// how far through at the foot.
struct ReaderView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    /// The app's own Light or Dark, which a Night reader's override of its tab never changes, so
    /// Auto chosen on Night goes straight to the paper it will stay on.
    @Environment(\.appColorScheme) private var appColorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: Item
    /// The tab the reader was pushed in, which owns its paper, its bars and the Ask bar's place.
    let slot: TabSlot
    @State private var model: ReaderModel?
    @State private var failed: String?
    @State private var choosing = false
    @State private var listing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @AppStorage("inkling.readerControls") private var controls = ReaderControls.automatic
    @AppStorage("inkling.readerMargin") private var margin = ReaderMargin.standard
    @AppStorage("inkling.readerProgress") private var showsProgress = true
    @AppStorage("inkling.compactReader") private var compactReader = true
    @State private var details = false
    @State private var screenWidth: CGFloat = ReaderView.initialPhoneWidth
    /// The cache, pictures and text all use the same available column width.
    private var width: CGFloat { screenWidth - 2 * CGFloat(margin.rawValue) }
    #else
    @State private var width: CGFloat = 0
    /// How tall the Ask bar's dock is under the reader, which the foot's fade runs down behind.
    @State private var dock: CGFloat = 0
    #endif
    /// The paper the text on screen is drawn on. A new one takes over only with the text redrawn in
    /// it, so the screen never shows the text in one paper on another.
    @State private var drawn: Drawn?
    /// The page as it was before the last change of paper, still washing away. Only one: a new
    /// paper chosen mid-wash snapshots the page with the wash on it and takes over from there.
    @State private var spread: Spread?
    /// The item as the bridge opened it, kept so a new look redraws it without reading it again.
    @State private var opened: Book?
    /// The look the text on screen was laid out in, but for its paper.
    @State private var measure: Measure?
    /// The exact setting already drawn in `model`, so tab re-appearances never re-render or flitter.
    @State private var loadedSetting: Setting?
    /// The look changed while this reader's tab was hidden, so it catches up without a wash when
    /// the tab shows again: the page under the wash was never on screen.
    @State private var behind = false
    /// The swatch just tapped in Appearance's sheet and its centre in the window, where the wash
    /// to that paper starts.
    @State private var washFrom: (tone: Tone, point: CGPoint)?
    #if os(iOS)
    /// The paper the bars and the status bar show: `drawn`'s, once its wash has finished.
    @State private var chrome: Drawn?
    #endif

    init(item: Item, slot: TabSlot = .section(.inbox)) {
        self.item = item
        self.slot = slot
    }

    init(item: Item, section: Section) {
        self.init(item: item, slot: .section(section))
    }

    #if os(iOS)
    /// Seeds `model` and `drawn` synchronously on frame 0 when the cache already holds `item` in
    /// the wanted paper, so warm pushes mount `ReaderText` and the full toolbar without a mid-push
    /// second pass.
    init(item: Item, shelf: Shelf, scheme: ColorScheme, scale: CGFloat, slot: TabSlot, typeSize: DynamicTypeSize) {
        self.item = item
        self.slot = slot
        let width = Self.initialPhoneWidth - 2 * CGFloat(margin.rawValue)
        let look = shelf.look.scaled(for: typeSize)
        let palette = Self.palette(look.tone, shelf: shelf, scheme: scheme)
        if width > 0,
           let rendered = shelf.cachedRendered(itemId: item.id, width: width, look: look, palette: palette, scale: scale) {
            let reader = ReaderModel(item: item, rendered: rendered, shelf: shelf, at: nil)
            _model = State(initialValue: reader)
            _drawn = State(initialValue: Drawn(tone: look.tone, palette: palette))
            _opened = State(initialValue: shelf.readerCache.book(for: item.id))
            _measure = State(initialValue: Self.measure(of: look, width: width, scale: scale))
            _loadedSetting = State(initialValue: Setting(id: item.id, measure: Self.measure(of: look, width: width, scale: scale), tone: look.tone, dark: palette.isDark))
        }
    }
    #endif

    private func page(column: CGFloat, palette: Palette, isActive: Bool) -> some View {
        ZStack(alignment: .bottom) {
            Color(palette.ground).ignoresSafeArea()
            if let model {
                text(model, palette: palette, column: column, isActive: isActive)
                    .id(ObjectIdentifier(model))
                    #if os(iOS)
                    .ignoresSafeArea()
                    #else
                    .ignoresSafeArea(edges: .bottom)
                    #endif
                    .transition(.opacity)
            } else if let failed {
                Text(failed)
                    .font(.inter(14))
                    .foregroundStyle(Color(palette.muted))
                    .padding(40)
                    .frame(maxHeight: .infinity)
            }
        }
        .overlay(alignment: .top) { TopFade(ground: Color(palette.ground)) }
        #if os(iOS)
        .overlay(alignment: .bottom) {
            PhonePageFooter(place: compactReader ? nil : model.map(AskPlace.reading))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            screenWidth = $0
            if $0 > 0 { Self.lastPhoneWidth = $0 }
        }
        #else
        .overlay(alignment: .bottom) { FootFade(ground: Color(palette.ground), dock: dock) }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { dock = $0 }
        #endif
        .overlay { Loading(model: model, failed: failed != nil, palette: palette) }
        .overlay(alignment: .top) {
            #if os(iOS)
            if showsProgress, let model { ProgressLine(model: model, palette: palette) }
            #else
            if let model { ProgressLine(model: model, palette: palette) }
            #endif
        }
        .overlay {
            if let spread {
                SpreadOverlay(spread: spread, model: model) { if self.spread?.id == spread.id { self.spread = nil } }
                    .id(spread.id)
                    .ignoresSafeArea()
            }
        }
        #if os(iOS)
        .overlay {
            // Appearance leaves the page undimmed, so the paper shows as it is, and a tap on the
            // page still puts the panel away.
            if choosing {
                Color.clear
                    .contentShape(.rect)
                    .ignoresSafeArea()
                    .onTapGesture { choosing = false }
            }
        }
        #endif
        .animation(reduceMotion ? InklingMotion.reduced : .snappy(duration: 0.16, extraBounce: 0), value: model.map(ObjectIdentifier.init))
        .environment(\.palette, palette)
    }

    private func reader(look: Look, palette: Palette, isActive: Bool) -> some View {
        page(column: CGFloat(look.pageWidth), palette: palette, isActive: isActive)
        .toolbar {
            #if os(iOS)
            // The push starts before a cold page finishes parsing. Keep the toolbar
            // at its final width from the first frame, including the second button.
            ToolbarItem(placement: .principal) {
                Place(item: item, model: model, palette: chrome?.palette ?? palette) { details = true }
            }
            if (model?.chapters ?? Int(item.chapters)) > 1 {
                ToolbarItem(placement: .topBarLeading) { contentsButton.disabled(model == nil) }
            }
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 0) {
                    appearanceButton
                    if compactReader {
                        Button {
                            guard let model else { return }
                            claimAsk(model)
                            shelf.asker.openComposer()
                        } label: {
                            Image(systemName: "text.bubble")
                                .foregroundStyle(Color((chrome?.palette ?? palette).ask))
                                .frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .disabled(model == nil)
                        .accessibilityLabel("Ask about \(item.title)")
                        .accessibilityIdentifier("reader-ask")
                    } else {
                        Button { details = true } label: {
                            Image(systemName: "highlighter").frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .disabled(model == nil)
                        .accessibilityLabel("Highlights")
                        .accessibilityIdentifier("highlights")
                    }
                }
                .buttonStyle(InklingPressStyle())
                .foregroundStyle(Color((chrome?.palette ?? palette).ink))
            }
            #else
            if let model {
                if model.chapters > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        contentsButton
                            .foregroundStyle(Color(palette.ink))
                            .environment(\.colorScheme, palette.isDark ? .dark : .light)
                            .popover(isPresented: $listing, arrowEdge: .bottom) {
                                ContentsPanel(model: model)
                                    .environment(\.palette, palette)
                                    .preferredColorScheme(palette.isDark ? .dark : .light)
                                    .frame(height: min(420, 64 + CGFloat(model.chapters) * 44))
                            }
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    playback(model)
                        .foregroundStyle(Color(palette.ink))
                        .environment(\.colorScheme, palette.isDark ? .dark : .light)
                }
                ToolbarItem(placement: .primaryAction) {
                    appearanceButton
                        .foregroundStyle(Color(palette.ink))
                        .environment(\.colorScheme, palette.isDark ? .dark : .light)
                        .popover(isPresented: $choosing, arrowEdge: .bottom) { AppearancePanel() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Highlights(model: model)
                        .foregroundStyle(Color(palette.ink))
                        .environment(\.colorScheme, palette.isDark ? .dark : .light)
                }
            }
            #endif
        }
        #if os(iOS)
        .modifier(ChromeVisibility(model: model))
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
        .toolbarColorScheme(Self.scheme(of: (chrome ?? drawn)?.tone ?? look.tone, palette: chrome?.palette ?? palette), for: .navigationBar)
        #else
        .navigationTitle(item.title)
        .modifier(Subtitle(model: model))
        .toolbarColorScheme(Self.scheme(of: drawn?.tone ?? look.tone, palette: palette), for: .windowToolbar)
        #endif
        #if os(iOS)
        .sheet(isPresented: $choosing) {
            Self.appearanceSheet(palette: palette, height: Self.appearanceHeight, typeSize: typeSize) {
                AppearancePanel(choseTone: { washFrom = ($0, $1) })
            }
        }
        .onChange(of: choosing) { if !choosing { washFrom = nil } }
        .sheet(isPresented: $details) {
            if let model {
                let extraRows: CGFloat = (item.kind == .article && shelf.isLibraryItem(item) && opened?.source?.url != nil) ? 44 : 0
                let base: CGFloat = (model.chapters > 1 ? 325 : (item.kind == .article ? 278 : 284)) + extraRows
                let height = min(460, base + 56 * CGFloat(model.highlights.count))
                ReadingDetails(model: model, source: opened?.source?.url)
                    .environment(\.palette, palette)
                    .preferredColorScheme(palette.isDark ? .dark : .light)
                    .presentationBackground(Self.sheetBackground(palette))
                    .presentationDragIndicator(.visible)
                    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
                    .tint(Color(palette.ink))
            }
        }
        .sheet(item: Binding(get: { model?.reference }, set: { model?.reference = $0 })) { reference in
            ReferenceSheet(reference: reference, book: opened)
                .environment(\.palette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
                .presentationBackground(Self.sheetBackground(palette))
                .presentationDragIndicator(.visible)
                .tint(Color(palette.navigation))
        }
        .background {
            if let model {
                ReadingTracker(model: model, slot: slot, covered: choosing || listing || details || model.reference != nil)
            }
        }
        .sheet(isPresented: $listing) {
            if let model {
                ContentsPanel(model: model)
                    .environment(\.palette, palette)
                    .preferredColorScheme(palette.isDark ? .dark : .light)
                    .presentationBackground(Self.sheetBackground(palette))
                    .presentationDragIndicator(.visible)
                    .presentationDetents([.height(min(340, max(172, 68 + CGFloat(model.chapters) * 46))), .large])
                    .tint(Color(palette.ink))
            }
        }
        #endif
    }

    var body: some View {
        let look = shelf.look.scaled(for: typeSize)
        let wanted = Self.palette(look.tone, shelf: shelf, scheme: appColorScheme)
        let palette = drawn?.palette ?? wanted
        let currentSetting = setting(look: look, palette: wanted)
        #if os(iOS)
        let isActive = navigator.isActiveSlot(slot)
        #else
        let isActive = true
        #endif
        reader(look: look, palette: palette, isActive: isActive)
        #if os(macOS)
        .onChange(of: palette, initial: true) { navigator.macDetailPalette = palette }
        .onDisappear {
            // Another item's reader taking this one's place sets its own paper; only a reader
            // leaving the detail empty clears it.
            if navigator.selection == nil || navigator.selection == item.id || navigator.section == .writing {
                navigator.macDetailPalette = nil
            }
        }
        #endif
        .task(id: ActiveSetting(setting: currentSetting, active: isActive)) {
            await load(setting: currentSetting, look: look, palette: wanted, active: isActive)
        }
        #if os(iOS)
        .onChange(of: drawn, initial: true) {
            // A new Light or Dark re-traits the tab, the window and the status bar, so it waits
            // for the wash to finish rather than stalling its first frames. The front reaches the
            // bars last anyway.
            if spread == nil { showPaperInChrome() }
        }
        .onChange(of: spread == nil) {
            if spread == nil { showPaperInChrome() }
        }
        .onChange(of: controls, initial: true) {
            if controls == .visible { model?.chromeHidden = false }
        }
        .onChange(of: model?.chromeHidden) { updateReaderBars() }
        .onChange(of: navigator.activeTabSlot) {
            guard navigator.isActiveSlot(slot), let model else { return }
            claimAsk(model)
            showPassage()
        }
        .onDisappear {
            navigator.dismissReader(item.id, in: slot)
        }
        #else
        .onChange(of: scenePhase) { if scenePhase == .background { model?.narration.stop() } }
        .onChange(of: item.id) { model?.narration.stop() }
        .onDisappear { model?.narration.stop() }
        #endif
        .onDisappear {
            // After the pop's slide, so the list it lands on isn't re-diffed halfway through it.
            Task { [shelf] in
                try? await Task.sleep(for: .milliseconds(350))
                shelf.flushPlacesAsync()
            }
        }
        .onAppear {
            let shown = model ?? seed(look: look, palette: wanted)
            #if os(iOS)
            updateReaderBars()
            #endif
            guard let shown else { return }
            if shown.done == nil || shown.finish == nil { wire(shown) }
            claimAsk(shown)
        }
        .onChange(of: navigator.passage?.passage) { showPassage() }
        #if os(macOS)
        .focusedSceneValue(\.reader, model)
        #endif
    }

    #if os(iOS)
    private func showPaperInChrome() {
        if chrome != drawn { chrome = drawn }
        updateReaderBars()
    }

    private func updateReaderBars() {
        let current = chrome ?? drawn
        let tone = current?.tone ?? shelf.look.tone
        let paper = current?.palette ?? Self.palette(tone, shelf: shelf, scheme: appColorScheme)
        navigator.showReader(item.id, in: slot, hidden: model?.chromeHidden == true,
                             scheme: Self.scheme(of: tone, palette: paper),
                             palette: Self.paperOverride(of: tone, palette: paper))
    }
    #endif

    /// Goes to the passage a citation or a highlight elsewhere asked for, once this item is open.
    private func showPassage() {
        #if os(iOS)
        // A reader kept on a hidden tab leaves the passage to the one showing.
        guard navigator.isActiveSlot(slot) else { return }
        #endif
        guard let model, let wanted = navigator.passage, wanted.id == item.id else { return }
        navigator.passage = nil
        model.motion = .fade
        model.go(to: wanted.passage)
    }

    private func text(_ model: ReaderModel, palette: Palette, column: CGFloat, isActive: Bool) -> ReaderText {
        #if os(iOS)
        // While a new layout is prepared, leave the visible text on its old measure.
        ReaderText(model: model, palette: palette, column: min(column, measure?.width ?? width),
                   isActive: isActive, controls: controls, compactReader: compactReader)
        #else
        ReaderText(model: model, palette: palette, column: column)
        #endif
    }

    #if os(macOS)
    @ViewBuilder private func playback(_ model: ReaderModel) -> some View {
        let voice = model.narration
        switch voice.state {
        case .idle:
            Button("Listen from here", systemImage: "headphones", action: model.listen)
                .accessibilityIdentifier("listen")
                .help("Listen from the selection or the top of the page")
        case .playing, .paused:
            let paused = voice.state == .paused
            Button(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                if paused { voice.resume() } else { voice.pause() }
            }
            .accessibilityIdentifier(paused ? "resume-listening" : "pause-listening")
            .help(paused ? "Resume" : "Pause")
            Button("Stop listening", systemImage: "stop.fill", action: voice.stop)
                .accessibilityIdentifier("stop-listening")
                .help("Stop listening")
        }
    }
    #endif

    private var contentsButton: some View {
        Button("Contents", systemImage: "list.bullet") { listing = true }
            .accessibilityIdentifier("contents")
    }

    private var appearanceButton: some View {
        #if os(iOS)
        Button { choosing = true } label: {
            Image(systemName: "textformat.size").frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Appearance")
        .accessibilityIdentifier("appearance")
        #else
        Button("Appearance", systemImage: "textformat.size") { choosing = true }
            .accessibilityIdentifier("appearance")
        #endif
    }

    /// Puts a page the cache already holds on screen in the frame the reader appears in, so a push
    /// never inserts the text view halfway through its slide. Anything else waits for `load`.
    private func seed(look: Look, palette: Palette) -> ReaderModel? {
        #if os(iOS)
        guard width > 0 else { return nil }
        guard model == nil,
              let rendered = shelf.cachedRendered(itemId: item.id, width: width, look: look, palette: palette, scale: displayScale) else {
            return nil
        }
        if opened?.id != item.id { opened = shelf.readerCache.book(for: item.id) }
        measure = measure(of: look)
        let reader = reader(for: rendered, at: nil)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            drawn = Drawn(tone: look.tone, palette: palette)
            model = reader
        }
        loadedSetting = setting(look: look, palette: palette)
        return reader
        #else
        return nil
        #endif
    }

    private func load(setting: Setting, look: Look, palette: Palette, active: Bool) async {
        // A margin change can arrive while rendering off-main. Store this result
        // only against the width it was made for, even if a new task has started.
        let nextMeasure = setting.measure
        let width = nextMeasure.width
        #if os(iOS)
        guard width > 0 else { return }
        #endif
        if loadedSetting == setting, let model, model.item.id == item.id {
            claimAsk(model)
            showPassage()
            return
        }
        // A page already drawn on a hidden tab waits for the tab to show, so it never snapshots or
        // recolours off screen.
        if !active, model != nil {
            behind = true
            return
        }
        let washes = !behind

        // Only the paper (or tone mapping to the same paper) changed on a page already drawn:
        // keep the existing model and swap colours in place, with nothing parsed or laid out again.
        if let old = model, old.item.id == item.id, nextMeasure == self.measure,
           let before = drawn {
            if before.palette == palette {
                drawn = Drawn(tone: look.tone, palette: palette)
                loadedSetting = setting
                behind = false
                return
            }
            let recoloured: Rendered
            if let cached = shelf.cachedRendered(itemId: item.id, width: width, look: look, palette: palette, scale: displayScale) {
                recoloured = cached
            } else {
                guard let fresh = try? await recolour(old.rendered, from: before.palette, to: palette, look: look, width: width) else { return }
                recoloured = fresh
            }
            guard !Task.isCancelled else { return }
            if washes, let snapshot = old.snapshot?() { spread = Spread(snapshot: snapshot, origin: washOrigin(for: look.tone)) }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                drawn = Drawn(tone: look.tone, palette: palette)
                old.recolour(recoloured)
            }
            loadedSetting = setting
            behind = false
            return
        }

        do {
            let rendered: Rendered
            if let cached = shelf.cachedRendered(itemId: item.id, width: width, look: look, palette: palette, scale: displayScale) {
                rendered = cached
                if opened?.id != item.id {
                    opened = shelf.readerCache.book(for: item.id)
                }
            } else if let base = shelf.cachedRenderedLayout(itemId: item.id, width: width, look: look, scale: displayScale) {
                // Laid out already in another paper: only its colours change, off the main actor.
                rendered = try await recolour(base.rendered, from: base.palette, to: palette, look: look, width: width)
                if opened?.id != item.id {
                    opened = shelf.readerCache.book(for: item.id)
                }
            } else {
                let book: Book
                if let opened, opened.id == item.id {
                    book = opened
                } else {
                    book = try await shelf.open(item.id)
                    opened = book
                }
                #if os(macOS)
                let column = CGFloat(look.pageWidth)
                #else
                let column = min(CGFloat(look.pageWidth), width)
                #endif
                let type = PageTypography(look)
                let set = Typesetting(
                    face: look.face,
                    size: type.size,
                    lineHeight: type.lineHeight,
                    titleSize: type.titleSize,
                    palette: palette,
                    column: column,
                    scale: displayScale
                )
                let byline = item.kind == .article ? [item.author, item.site, item.minutes.map { "\($0) min" }].compactMap(\.self).joined(separator: "  ·  ") : nil
                let folder = shelf.libraryFolder
                rendered = try await Shelf.offMain { Renderer.render(book, set: set, folder: folder, byline: byline) }
                shelf.storeRendered(rendered, itemId: item.id, width: width, look: look, palette: palette, scale: displayScale)
            }
            guard !Task.isCancelled else { return }
            let old = model
            #if os(macOS)
            old?.narration.stop()
            #endif
            self.measure = nextMeasure
            let reader = reader(for: rendered, at: old?.item.id == item.id ? old?.anchor : nil)
            let now = Drawn(tone: look.tone, palette: palette)
            if washes, let before = drawn, before.palette != palette, let snapshot = old?.snapshot?() {
                spread = Spread(snapshot: snapshot, origin: washOrigin(for: look.tone))
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    drawn = now
                    model = reader
                }
            } else {
                var change = Transaction()
                #if os(iOS)
                // The navigation push already animates the first page into view.
                change.disablesAnimations = old == nil
                #endif
                withTransaction(change) {
                    drawn = now
                    model = reader
                }
            }
            loadedSetting = setting
            behind = false
            claimAsk(reader)
            showPassage()
        } catch {
            failed = Shelf.words(error)
        }
    }

    /// The text as laid out, in a new paper, recoloured off the main actor and kept for next time.
    private func recolour(_ source: Rendered, from old: Palette, to new: Palette, look: Look, width: CGFloat) async throws -> Rendered {
        let recoloured = try await Shelf.offMain { source.recoloured(from: old, to: new) }
        shelf.storeRendered(recoloured, itemId: item.id, width: width, look: look, palette: new, scale: displayScale)
        return recoloured
    }

    private func setting(look: Look, palette: Palette) -> Setting {
        Setting(id: item.id, measure: measure(of: look), tone: look.tone, dark: palette.isDark)
    }

    /// The tapped swatch's centre, once, when it is the paper being washed to.
    private func washOrigin(for tone: Tone) -> CGPoint? {
        defer { washFrom = nil }
        return washFrom?.tone == tone ? washFrom?.point : nil
    }

    private func measure(of look: Look) -> Measure {
        Self.measure(of: look, width: width, scale: displayScale)
    }

    private static func measure(of look: Look, width: CGFloat, scale: CGFloat) -> Measure {
        Measure(face: look.face, textSize: look.textSize, lineSpacing: look.lineSpacing, pageWidth: look.pageWidth, width: width, scale: scale)
    }

    /// The model alone, without `done`, so `init` can build it before the view has a `dismiss`.
    private static func makeModel(item: Item, rendered: Rendered, shelf: Shelf, at anchor: ReaderModel.Anchor?) -> ReaderModel {
        ReaderModel(item: shelf.item(item.id) ?? item, rendered: rendered, shelf: shelf, at: anchor)
    }

    private func reader(for rendered: Rendered, at anchor: ReaderModel.Anchor?) -> ReaderModel {
        let reader = Self.makeModel(item: item, rendered: rendered, shelf: shelf, at: anchor)
        wire(reader)
        return reader
    }

    /// Short articles can fit entirely on screen, so a finish may be the
    /// only event that ever advances their saved position.
    private func wire(_ reader: ReaderModel) {
        reader.done = { [item, shelf, navigator, dismiss] in
            shelf.setArchived(item, true)
            #if os(iOS)
            shelf.keepPlace(item.id, chapter: max(0, Int(item.chapters) - 1), fraction: 1)
            shelf.finishReading(item.id)
            dismiss()
            #else
            navigator.selection = nil
            #endif
        }
        reader.finish = { [weak reader, item, shelf, dismiss] in
            #if os(iOS)
            if let reader {
                reader.setFinished(true)
            } else {
                shelf.setFinished(item, true)
                shelf.finishReading(item.id)
            }
            dismiss()
            #endif
        }
    }

    /// Gives the Ask bar this reader's place, on iPhone only while its tab is the one showing.
    private func claimAsk(_ reader: ReaderModel) {
        #if os(iOS)
        guard navigator.isActiveSlot(slot), navigator.isTopReader(item.id, in: slot) else { return }
        #endif
        shelf.asker.place = .reading(reader)
    }

    /// Everything about the look that moves the text. Not the paper, which only recolours it, nor
    /// the lists' density, which never reaches it.
    private struct Measure: Equatable {
        let face: String
        let textSize: UInt16
        let lineSpacing: UInt16
        let pageWidth: UInt16
        let width: CGFloat
        let scale: CGFloat
    }

    private struct Drawn: Equatable {
        let tone: Tone
        let palette: Palette
    }

    /// What the text is drawn from: a new look, Light and Dark changing, or on iPhone the reader's
    /// width, redraws it at the place.
    private struct Setting: Equatable {
        let id: String
        let measure: Measure
        let tone: Tone
        let dark: Bool
    }

    /// The setting and whether the reader's tab is showing, so a look chosen while it was hidden
    /// is drawn the moment it shows.
    private struct ActiveSetting: Equatable {
        let setting: Setting
        let active: Bool
    }

    /// The Light or Dark a paper tone asks of the bars around it. Auto asks nothing: its paper
    /// follows the app's own Light or Dark, so it must never decide that.
    static func scheme(of tone: Tone, palette: Palette) -> ColorScheme? {
        switch tone {
        case .light, .dark: nil
        default: palette.isDark ? .dark : .light
        }
    }

    /// A custom paper's palette for the dock; nil for Auto, which already matches the app chrome
    /// so opening or leaving a reader in Auto triggers zero dock invalidation.
    static func paperOverride(of tone: Tone, palette: Palette) -> Palette? {
        switch tone {
        case .light, .dark: nil
        default: palette
        }
    }

    #if os(iOS)
    /// The width the last reader had, so the next one starts at it without walking the scenes.
    private static var lastPhoneWidth: CGFloat?

    /// The width the reader will have: its window's, since it fills it on iPhone.
    static var initialPhoneWidth: CGFloat {
        if let lastPhoneWidth { return lastPhoneWidth }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow?.bounds.width ?? scene?.screen.bounds.width ?? 393
    }

    /// The scale the reader will be drawn at, before it has an environment to read it from.
    static var initialDisplayScale: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.screen.scale ?? 3
    }

    /// A panel's sheet on the paper's raised surface, so on Night's black it still stands apart.
    static func sheetBackground(_ palette: Palette) -> Color {
        Color(palette.surface).opacity(palette.isDark ? 0.96 : 0.95)
    }

    /// Appearance's sheet, the reader's and the writer's: on the paper, leaving the page live above
    /// it, and scrolling once a large Dynamic Type size outgrows its height.
    static func appearanceSheet<Content: View>(palette: Palette, height: CGFloat = 357, typeSize: DynamicTypeSize, @ViewBuilder content: () -> Content) -> some View {
        let compact = PresentationDetent.height(height + (typeSize > .large ? 12 : 0))
        return ScrollView { content() }
            .scrollBounceBehavior(.basedOnSize)
            .environment(\.palette, palette)
            .preferredColorScheme(palette.isDark ? .dark : .light)
            .presentationDetents(typeSize >= .xxxLarge ? [.large] : [compact, .large])
            .presentationBackground(sheetBackground(palette))
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.enabled(upThrough: compact))
    }

    static let appearanceHeight: CGFloat = 404
    #endif

    /// Reading's look: Light and Dark follow the system's appearance; a paper tone is its own.
    static func palette(_ tone: Tone, shelf: Shelf, scheme: ColorScheme) -> Palette {
        switch tone {
        case .light, .dark: shelf.palette(for: scheme == .dark ? .dark : .light)
        default: shelf.palette(for: tone)
        }
    }
}

#if os(macOS)
/// How far through, under the title. Its own view, so only it redraws as the reader scrolls.
private struct Subtitle: ViewModifier {
    let model: ReaderModel?

    func body(content: Content) -> some View {
        content.navigationSubtitle(model?.placeText ?? "")
    }
}
#endif

#if os(iOS)
extension Animation {
    /// The reader's bars going and coming as it reads on and back.
    static let bars = InklingMotion.bars
}

/// Keeps `model.chromeHidden` out of `ReaderView.body` so hiding or showing the bars never
/// invalidates the text view around it.
private struct ChromeVisibility: ViewModifier {
    let model: ReaderModel?

    func body(content: Content) -> some View {
        content.toolbarVisibility(model?.chromeHidden == true ? .hidden : .visible, for: .navigationBar)
    }
}

#endif

/// The first line at rest stays clear of the fade under the progress rule.
private struct TopFade: View {
    let ground: Color

    var body: some View {
        #if os(iOS)
        LinearGradient(stops: [
            .init(color: ground, location: 0),
            .init(color: ground, location: 0.12),
            .init(color: ground.opacity(0.5), location: 0.42),
            .init(color: ground.opacity(0.08), location: 0.75),
            .init(color: ground.opacity(0), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: 24)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        #else
        LinearGradient(stops: [
            .init(color: ground, location: 0),
            .init(color: ground.opacity(0.7), location: 0.3),
            .init(color: ground.opacity(0.28), location: 0.62),
            .init(color: ground.opacity(0), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: 24)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        #endif
    }
}

#if os(macOS)
/// The text dims into the paper over 48 pt above the Ask bar, as the writer's does, and the paper
/// stays solid down behind the dock, so no line runs on beside or under the bar.
private struct FootFade: View {
    let ground: Color
    let dock: CGFloat

    private static let fade: CGFloat = 48

    var body: some View {
        LinearGradient(stops: [
            .init(color: ground.opacity(0), location: 0),
            .init(color: ground, location: Self.fade / (Self.fade + dock)),
            .init(color: ground, location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: Self.fade + dock)
        .padding(.bottom, -dock)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif

/// A quiet spinner in the paper's muted ink while a page is still coming, shown only once it has
/// taken longer than a glance, so a page the cache holds never flashes one.
private struct Loading: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: ReaderModel?
    let failed: Bool
    let palette: Palette
    @State private var shown = false

    var body: some View {
        // A text with no chapters is never laid out to a place, so it is never waiting for one.
        let waiting = !failed && (model.map { !$0.ready && !$0.rendered.chapters.isEmpty } ?? true)
        ZStack {
            if shown && waiting {
                ProgressView()
                    .tint(Color(palette.muted))
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? InklingMotion.reduced : .easeOut(duration: 0.2), value: shown && waiting)
        .task(id: waiting) {
            shown = false
            guard waiting else { return }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            shown = true
        }
    }
}

/// One change of paper: the page as it was, washing away over the text redrawn in the new one.
private struct Spread: Identifiable {
    let id = UUID()
    #if os(iOS)
    let snapshot: UIView
    #else
    let snapshot: PlatformImage
    /// The phases and drifts of the front's waves, new each time so no two spreads look alike.
    let seed = (0..<10).map { _ in Double.random(in: 0...(2 * .pi)) }
    #endif
    /// Where in the window the paper was chosen, on iPhone the swatch tapped; nil for the default.
    let origin: CGPoint?
}

#if os(iOS)
/// Hosts the GPU snapshot of the old page and washes it away with a CoreAnimation `CAGradientLayer`
/// radial mask, running entirely on the render server with zero SwiftUI per-frame work.
private struct WashHost: UIViewRepresentable {
    let snapshot: UIView
    let origin: CGPoint
    let size: CGSize
    let ready: Bool
    let reduceMotion: Bool
    let hurried: Bool
    let done: () -> Void

    final class Coordinator {
        var started = false
        var finished = false
        var hurried = false
        let maskLayer = CAGradientLayer()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: CGRect(origin: .zero, size: size))
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        snapshot.frame = container.bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        snapshot.isUserInteractionEnabled = false
        container.addSubview(snapshot)

        if !reduceMotion {
            let mask = context.coordinator.maskLayer
            mask.type = .radial
            mask.contentsScale = 0.25
            mask.startPoint = CGPoint(x: 0.5, y: 0.5)
            mask.endPoint = CGPoint(x: 1.0, y: 1.0)
            mask.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor, UIColor.black.cgColor]
            mask.locations = [0.0, 0.10, 0.14]
            Self.place(mask, origin: origin, in: size)
            container.layer.mask = mask
        }
        return container
    }

    /// Sizes the mask to reach every corner of the page from `origin`, with no implicit animation.
    private static func place(_ mask: CAGradientLayer, origin: CGPoint, in size: CGSize) {
        let corners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: size.width, y: 0),
            CGPoint(x: 0, y: size.height),
            CGPoint(x: size.width, y: size.height),
        ]
        let reach = max(1, corners.map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? 1)
        let side = reach * 2.2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        mask.position = origin
        CATransaction.commit()
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let coord = context.coordinator
        if hurried && !coord.hurried && !coord.finished {
            coord.hurried = true
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut]) {
                uiView.alpha = 0
            } completion: { _ in
                guard !coord.finished else { return }
                coord.finished = true
                done()
            }
            return
        }
        guard ready, !coord.started, !coord.finished else { return }
        coord.started = true
        DispatchQueue.main.async {
            guard !coord.finished, !coord.hurried else { return }
            if reduceMotion {
                UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut]) {
                    uiView.alpha = 0
                } completion: { _ in
                    guard !coord.finished else { return }
                    coord.finished = true
                    done()
                }
            } else {
                // The page's size as it stands now, so a first pass laid out at zero never washes
                // with a mask too small to reach the corners.
                let live = uiView.bounds.size
                Self.place(coord.maskLayer, origin: origin, in: live.width > 0 && live.height > 0 ? live : size)
                CATransaction.begin()
                CATransaction.setCompletionBlock {
                    guard !coord.finished else { return }
                    coord.finished = true
                    done()
                }
                let anim = CABasicAnimation(keyPath: "locations")
                anim.fromValue = [0.0, 0.10, 0.14] as [NSNumber]
                anim.toValue = [0.0, 0.96, 1.0] as [NSNumber]
                anim.duration = 0.2
                anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.36, 0.08, 0.78, 0.42)
                anim.fillMode = .forwards
                anim.isRemovedOnCompletion = false
                coord.maskLayer.locations = [0.0, 0.96, 1.0]
                coord.maskLayer.add(anim, forKey: "wash")
                CATransaction.commit()
            }
        }
    }
}
#endif

/// The page in its old paper over the new one, washed away from where the paper was chosen: from
/// the swatch tapped on iPhone, and from the toolbar on the Mac. The new paper shows
/// on the wash's first frame and its soft front speeds across the page. A finger on the text
/// hurries it away. Reduce Motion crossfades instead.
private struct SpreadOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let spread: Spread
    let model: ReaderModel?
    let done: () -> Void
    @State private var hurried = false
    #if os(macOS)
    @State private var progress: CGFloat = 0
    @State private var shown: CGFloat = 1
    /// Room around the page, so the blur softens only the front and never the page's own edges.
    private static let margin: CGFloat = 48
    #endif

    var body: some View {
        GeometryReader { space in
            #if os(iOS)
            WashHost(
                snapshot: spread.snapshot,
                origin: origin(in: space),
                size: space.size,
                ready: model?.ready == true,
                reduceMotion: reduceMotion,
                hurried: hurried,
                done: done
            )
            .frame(width: space.size.width, height: space.size.height)
            #else
            Image(nsImage: spread.snapshot)
                .resizable()
                .frame(width: space.size.width, height: space.size.height)
                .mask {
                    if reduceMotion { Color.black } else { macMask(in: space.size) }
                }
                .opacity(shown)
            #endif
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        #if os(iOS)
        .onChange(of: model?.touches) { hurried = true }
        #else
        // A turn later, so the text recoloured under it in this update doesn't eat the first frames.
        .onAppear { if model?.ready == true { DispatchQueue.main.async { wash() } } }
        .onChange(of: model?.ready) { if model?.ready == true { wash() } }
        .onChange(of: model?.touches) {
            withAnimation(.easeOut(duration: 0.12)) { shown = 0 } completion: { done() }
        }
        #endif
    }

    #if os(macOS)
    /// The old page that is left, at half size: all of it but the new paper's front.
    private func macMask(in size: CGSize) -> some View {
        let margin = Self.margin
        let origin = Self.origin(in: size)
        let half = CGSize(width: (size.width + margin * 2) / 2, height: (size.height + margin * 2) / 2)
        return Front(
            progress: progress,
            origin: CGPoint(x: (origin.x + margin) / 2, y: (origin.y + margin) / 2),
            seed: spread.seed
        )
        .fill(.black, style: FillStyle(eoFill: true))
        .blur(radius: 6)
        .frame(width: half.width, height: half.height)
        .drawingGroup()
        .scaleEffect(2)
        .frame(width: size.width, height: size.height)
    }

    /// Starts once the text under it stands at its place, so it never uncovers a page still being
    /// laid out.
    private func wash() {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.16)) { shown = 0 } completion: { done() }
        } else {
            withAnimation(InklingMotion.wash) { progress = 1 } completion: { done() }
        }
    }
    #endif

    #if os(iOS)
    private func origin(in space: GeometryProxy) -> CGPoint {
        let size = space.size
        guard let point = spread.origin else {
            // Just below the middle of Appearance's top edge, where its sheet meets the page.
            return CGPoint(x: size.width / 2, y: size.height - ReaderView.appearanceHeight + 16)
        }
        let frame = space.frame(in: .global)
        return CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    }
    #else
    private static func origin(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width - 40, y: -40)
    }
    #endif
}

/// The old page left as the new paper spreads: the whole rect less a circle from `origin` whose
/// edge five organic waves push out and hold back, filled even-odd. The circle is already open a
/// seventh of the way to the farthest corner at `progress == 0`, so the wash's first frame shows
/// the new paper, and at `progress == 1` it has passed every corner, waves and blur included, so
/// the speeding front leaves the page rather than stopping at its edge.
private nonisolated struct Front: Shape {
    var progress: CGFloat
    let origin: CGPoint
    let seed: [Double]

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
        let reach = corners.map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? 0
        let least = reach * 0.14
        let most = reach * 1.35 + 28
        let radius = least + (most - least) * progress
        let count = 36
        var points: [CGPoint] = []
        points.reserveCapacity(count)
        for step in 0..<count {
            let angle = Double(step) / Double(count) * 2 * .pi
            var swell = 0.0
            for wave in 0..<5 {
                let k = Double(wave + 2)
                swell += sin(k * angle + seed[wave] + Double(progress) * (1.6 + seed[wave + 5])) * 0.075 / k.squareRoot()
            }
            let r = radius * (1 + swell)
            points.append(CGPoint(x: origin.x + r * cos(angle), y: origin.y + r * sin(angle)))
        }
        path.move(to: points[0])
        for i in 0..<count {
            let p0 = points[(i + count - 1) % count], p1 = points[i]
            let p2 = points[(i + 1) % count], p3 = points[(i + 2) % count]
            path.addCurve(to: p2,
                          control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                          control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        path.closeSubpath()
        return path
    }
}

/// How far through, as a hairline across the top of the reader. It moves with the text, frame by
/// frame, using a horizontal scale so scrolling triggers no layout pass.
private struct ProgressLine: View {
    let model: ReaderModel
    let palette: Palette

    var body: some View {
        Rectangle()
            .fill(Color(palette.hairline))
            .frame(height: 2)
            .overlay {
                Rectangle()
                    #if os(iOS)
                    .fill(Color(palette.progress))
                    #else
                    .fill(Color(palette.ink).opacity(0.55))
                    #endif
                    .scaleEffect(x: max(0, min(1, model.progress)), y: 1, anchor: .leading)
            }
            .accessibilityHidden(true)
    }
}

#if os(macOS)
/// The passages highlighted in the open item, each one a way back to where it is.
private struct Highlights: View {
    let model: ReaderModel

    var body: some View {
        Menu {
            if model.highlights.isEmpty {
                Text("Select a passage and choose Highlight")
            }
            ForEach(model.highlights, id: \.self) { passage in
                Button(passage.words.count > 80 ? String(passage.words.prefix(80)) + "…" : passage.words) { model.go(to: passage) }
                    .accessibilityIdentifier("passage")
            }
        } label: {
            Label("Highlights", systemImage: "highlighter")
        }
        .accessibilityIdentifier("highlights")
        .accessibilityValue("\(model.highlights.count)")
    }
}
#endif
