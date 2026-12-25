import SwiftUI

/// The whole window: a three-column split on the Mac, a tab bar on iPhone.
struct RootView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var navigator = navigator
        let palette = shelf.chromePalette(scheme)
        Group {
            #if os(macOS)
            MacRoot()
            #else
            PhoneRoot()
            #endif
        }
        .environment(\.palette, palette)
        .tint(Color(palette.ink))
        #if os(iOS)
        // The deck reads the system's scheme off the screen, which a forced Appearance never hides.
        .appColorScheme(system: navigator.systemScheme)
        #else
        .appColorScheme()
        #endif
        .sheet(isPresented: $navigator.savingLink) {
            SaveLinkSheet()
                .environment(\.palette, palette)
                .tint(Color(palette.ink))
        }
        .fileImporter(isPresented: $navigator.addingBook, allowedContentTypes: [.epub, .pdf], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { for url in urls { await shelf.addBook(at: url) } }
        }
        .task {
            shelf.account.startBackgroundSync()
            await shelf.finishArticles()
        }
        #if os(iOS)
        .onChange(of: phase, initial: true) {
            navigator.sources = shelf.sources
            shelf.foreground = phase == .active
            if shelf.foreground {
                Task { await shelf.sharedInbox.receive(in: shelf) }
                Task { await shelf.sources.refresh(automatically: true) }
            }
        }
        #endif
        .onChange(of: phase) {
            if phase == .active {
                shelf.account.syncOnReturn()
                Task { await shelf.finishArticles() }
            } else {
                shelf.flushPlaces()
                shelf.account.syncPlaceNow()
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { shelf.failure != nil }, set: { if !$0 { shelf.failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(shelf.failure ?? "")
        }
    }
}

extension EnvironmentValues {
    /// The app's own Light or Dark, which a reader's paper overriding the window's scheme never
    /// changes: what Auto paper resolves to.
    @Entry var appColorScheme: ColorScheme = .light
}

extension View {
    /// Gives `appColorScheme` the forced scheme, the one chosen in Appearance, or else `system`'s,
    /// which is the window's own when not given.
    func appColorScheme(system: ColorScheme? = nil) -> some View {
        modifier(AppColorScheme(system: system))
    }
}

private struct AppColorScheme: ViewModifier {
    let system: ColorScheme?
    @AppStorage("appearance") private var appearance = Appearance.system
    @Environment(\.colorScheme) private var windowScheme

    func body(content: Content) -> some View {
        content.environment(\.appColorScheme, Appearance.forced ?? appearance.scheme ?? system ?? windowScheme)
    }
}

#if os(macOS)
struct MacRoot: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var navigator = navigator
        NavigationSplitView {
            List(Section.sidebar, selection: Binding($navigator.section)) { section in
                Label(section.title, systemImage: section.symbol)
                    .badge(shelf.count(section) ?? 0)
                    .tag(section)
            }
            .safeAreaInset(edge: .bottom) {
                if shelf.account.syncStopped {
                    Button {
                        openSettings()
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(palette.ink))
                                .frame(width: 6, height: 6)
                            Text("Sync stopped")
                                .font(.inter(12, weight: .medium, relativeTo: .caption))
                                .foregroundStyle(Color(palette.ink))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sync-stopped-banner")
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
        } content: {
            SectionView(section: navigator.section)
                .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 520)
        } detail: {
            Group {
                if navigator.section == .writing {
                    if let docId = navigator.document {
                        WritingView(documentId: docId)
                            .id(docId)
                    } else {
                        NothingOpen(words: "Choose a document or start a new one", section: .writing)
                    }
                } else if let item = shelf.item(navigator.selection) {
                    ReaderView(item: item)
                        .id(item.id)
                } else {
                    NothingOpen(words: "Choose something to read", section: navigator.section)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { MacAskDock() }
        }
        .onChange(of: navigator.section) {
            let home: Section? = shelf.item(navigator.selection).map { $0.kind == .article ? .inbox : .library }
            if home != navigator.section { navigator.selection = nil }
            if navigator.section == .writing && navigator.document == nil {
                navigator.document = shelf.lastOpenDocumentId() ?? shelf.docs.first?.id
            }
        }
    }
}

private extension Binding where Value == Section? {
    init(_ section: Binding<Section>) {
        self.init(get: { section.wrappedValue }, set: { if let new = $0 { section.wrappedValue = new } })
    }
}

/// The reader's column before anything is chosen.
struct NothingOpen: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    let words: String
    let section: Section

    var body: some View {
        Text(words)
            .font(.serif(19, relativeTo: .title3))
            .foregroundStyle(Color(palette.muted))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(palette.ground))
            .onAppear {
                shelf.asker.place = .screen(section)
                navigator.macDetailPalette = nil
            }
            .onChange(of: section) {
                shelf.asker.place = .screen(section)
                navigator.macDetailPalette = nil
            }
    }
}
#else
/// Keeps each visited tab's stack alive under `PhoneTabDock` so switching back to an
/// open book or article doesn't remount the reader.
struct PhoneRoot: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        @Bindable var asker = shelf.asker
        ZStack(alignment: .bottom) {
            PhoneTabDeck(
                shelf: shelf,
                navigator: navigator,
                active: navigator.activeTabSlot,
                scheme: navigator.readerScheme,
                appScheme: shelf.homeScheme ?? Appearance.forced ?? appearance.scheme,
                slots: navigator.tabSlots,
                paper: (navigator.activePalette ?? palette).ground,
                onPage: navigator.onPage,
                still: reduceMotion
            )
            .ignoresSafeArea()

            DockHost(shelf: shelf, navigator: navigator)
                .ignoresSafeArea()
                .zIndex(10)
        }
        .overlay(alignment: .bottom) { ArchiveUndo() }
        .background { AskPlaceSync() }
        .sheet(isPresented: $asker.adding) { addSheet }
        .sheet(isPresented: $asker.choosingProvider) { providerSheet }
    }

    private var addSheet: some View {
        let paper = navigator.activePalette ?? palette
        return AskAddSheet()
            .environment(\.palette, paper)
            .preferredColorScheme(paper.isDark ? .dark : .light)
            .tint(Color(paper.ink))
            .presentationDetents([.height(shelf.asker.selected != nil ? 238 : 186), .large])
            .presentationBackground(Color(paper.ground))
    }

    private var providerSheet: some View {
        NavigationStack {
            ProviderPanel()
                .navigationTitle("AI Provider")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { shelf.asker.choosingProvider = false }
                    }
                }
        }
        .presentationDetents([.medium])
    }
}

/// Points Ask at the screen of a tab at its root. A tab with a reader pushed leaves the place to
/// that `ReaderView`, which owns it while its slot is active. Its own view, so stack pushes
/// re-run only this and never `PhoneRoot`.
private struct AskPlaceSync: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: navigator.activeTabSlot, initial: true) { sync() }
            .onChange(of: navigator.activePath) { sync() }
    }

    private func sync() {
        switch navigator.activePath.last {
        case .reader, .document:
            break
        case .profile, .destination, .newsletters, .sourceItems, .notebooks, .notebook:
            shelf.asker.place = .screen(.profile)
        case nil:
            shelf.asker.place = .screen(navigator.activeShortcut == nil ? navigator.section : .profile)
        }
    }
}

/// One tab. It reads the shelf and the navigator itself, so its hosting controller's root view is
/// set once and never rewritten, and only the tab whose state changed redraws.
private struct TabSlotView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.appColorScheme) private var appColorScheme
    let slot: TabSlot

    var body: some View {
        let scheme = shelf.homeScheme ?? appColorScheme
        PageStage(
            slot: slot,
            shelf: shelf,
            navigator: navigator,
            path: navigator.path(for: slot),
            listScheme: scheme,
            pageScheme: navigator.schemesBySlot[slot] ?? scheme,
            ground: shelf.chromePalette(scheme).ground
        )
        .ignoresSafeArea()
    }
}

/// The lists of one tab, which push and pop as UIKit does.
struct ListRoot: View {
    let slot: TabSlot
    let shelf: Shelf
    let navigator: Navigator

    var body: some View {
        NavigationStack(path: Binding(get: { navigator.lists(for: slot) }, set: { navigator.setLists($0, for: slot) })) {
            root.modifier(UnderAsk()).background { Pushes(slot: slot) }
        }
        .modifier(StageEnvironment(slot: slot, shelf: shelf, navigator: navigator, paper: nil))
    }

    @ViewBuilder private var root: some View {
        switch slot {
        case .section(let section): SectionView(section: section)
        case .shortcut(let shortcut): HubDestination(route: shortcut, pinned: true)
        }
    }
}

/// The page above them, and any page opened from that one.
struct PageRoot: View {
    @Bindable var routes: PageRoutes
    let slot: TabSlot
    let shelf: Shelf
    let navigator: Navigator

    var body: some View {
        NavigationStack(path: Binding(get: { routes.rest }, set: { navigator.setPath(navigator.lists(for: slot) + [routes.first] + $0, for: slot) })) {
            PhoneDestination(route: routes.first, slot: slot)
                .environment(\.pageBack, routes.back)
                .environment(\.pageEnd, routes.end)
                .background { Pushes(slot: slot) }
        }
        .modifier(StageEnvironment(slot: slot, shelf: shelf, navigator: navigator, paper: navigator.palettesBySlot[slot]))
    }
}

/// What a stack pushes. It goes beside the root: around it, a sheet the root shows would start over
/// each time the app went to the background and came back.
private struct Pushes: View {
    let slot: TabSlot

    var body: some View {
        Color.clear.navigationDestination(for: PhoneRoute.self) { PhoneDestination(route: $0, slot: slot) }
    }
}

/// What a controller made inside a representable doesn't inherit.
private struct StageEnvironment: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let slot: TabSlot
    let shelf: Shelf
    let navigator: Navigator
    let paper: Palette?

    func body(content: Content) -> some View {
        let palette = shelf.chromePalette(scheme)
        content
            .environment(\.phoneSlot, slot)
            .environment(\.palette, palette)
            .tint(Color((paper ?? palette).ink))
            .environment(shelf)
            .environment(navigator)
            .appColorScheme(system: navigator.systemScheme)
    }
}

private struct PhoneDestination: View {
    @Environment(Navigator.self) private var navigator
    let route: PhoneRoute
    let slot: TabSlot

    var body: some View { page.modifier(UnderAsk()) }

    @ViewBuilder private var page: some View {
        switch route {
        case .profile:
            ProfileView()
                .navigationTitle("Profile")
                .phoneListPage(root: nil, depth: 1)
        case .destination(let destination):
            HubDestination(route: destination)
        case .newsletters:
            // Opened from the Inbox or from Profile.
            NewslettersView()
                .phoneListPage(root: nil, depth: (navigator.lists(for: slot).firstIndex(of: .newsletters) ?? 1) + 1)
        case .sourceItems(let id):
            SourceItems(id: id)
                .phoneListPage(root: nil, depth: 3)
        case .notebooks:
            ImportedHighlights()
                .phoneListPage(root: nil, depth: 3)
        case .notebook(let id):
            NotebookView(id: id)
                .phoneListPage(root: nil, depth: 4)
        case .reader(let id):
            PhoneReader(id: id, slot: slot)
        case .document(let id):
            WritingView(documentId: id)
        }
    }
}

/// A page makes room for its own keyboard and stays put under Ask's.
private struct UnderAsk: ViewModifier {
    @Environment(Shelf.self) private var shelf

    func body(content: Content) -> some View {
        content.ignoresSafeArea(shelf.asker.raised ? .keyboard : [], edges: .bottom)
    }
}

extension EnvironmentValues {
    @Entry var phoneSlot: TabSlot = .section(.inbox)
    /// The title of the list under the page directly above it, whose own stack has nothing to pop.
    @Entry var pageBack: String?
}

/// A Profile destination, pushed from the hub or at the root of its pinned shortcut's tab.
private struct HubDestination: View {
    @Environment(\.palette) private var palette
    @Environment(Shelf.self) private var shelf
    let route: PinnedShortcut
    var pinned = false

    var body: some View {
        destination
            .phoneListPage(root: pinned ? .shortcut(route) : nil, depth: pinned ? 0 : 2)
    }

    @ViewBuilder private var destination: some View {
        switch route {
        case .highlights:
            if shelf.totalHighlightCount == 0 && shelf.sources.markCount > 0 {
                ImportedHighlights(title: "Highlights")
            } else {
                HighlightsView()
                    .safeAreaInset(edge: .top, spacing: 0) { ImportedHighlightLink() }
            }
        case .sources:
            SourcesView()
                .navigationTitle("Sources")
        case .archive:
            ArchiveView()
        case .activity:
            ReadingActivity()
        case .appearance:
            ScrollView {
                AppearancePanel(target: .reading, includeListDensity: true)
            }
            .contentMargins(.bottom, Space.end, for: .scrollContent)
            .background(Color(palette.ground))
            .navigationTitle("Appearance")
        case .provider:
            ProviderPanel()
                .navigationTitle("AI Provider")
        case .account:
            AccountSettingsView(includeFeeds: true)
                .navigationTitle("Account")
        }
    }
}

private struct PhoneReader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Shelf.self) private var shelf
    @Environment(\.appColorScheme) private var appColorScheme
    @Environment(\.displayScale) private var displayScale
    let id: String
    let slot: TabSlot

    var body: some View {
        if let item = shelf.item(id) {
            ReaderView(item: item, shelf: shelf, scheme: appColorScheme, scale: displayScale, slot: slot, typeSize: typeSize)
        }
    }
}

/// A tab's root view as its hosting controller holds it: the environment a controller made inside
/// a representable doesn't inherit, given once.
private struct SlotRoot: View {
    let slot: TabSlot
    let shelf: Shelf
    let navigator: Navigator

    var body: some View {
        TabSlotView(slot: slot)
            .environment(shelf)
            .environment(navigator)
            .appColorScheme(system: navigator.systemScheme)
    }
}

/// Build each tab at the deck's full size, then keep its stack mounted to preserve the
/// scroll position and the reader's TextKit layout when another tab comes forward.
private struct PhoneTabDeck: UIViewControllerRepresentable {
    let shelf: Shelf
    let navigator: Navigator
    let active: TabSlot
    let scheme: ColorScheme?
    /// The app's own Light or Dark, or nil to follow the system.
    let appScheme: ColorScheme?
    let slots: [TabSlot]
    /// The active tab's paper, there before its page has faded in.
    let paper: UIColor
    /// The active tab shows a page it opened, which comes in whole. A list brings in its own rows,
    /// so the buttons every list shares hold still.
    let onPage: Bool
    let still: Bool

    func makeUIViewController(context: Context) -> DeckController {
        let deck = DeckController { [shelf, navigator] slot in
            SlotHost(rootView: SlotRoot(slot: slot, shelf: shelf, navigator: navigator))
        } onSystemScheme: { [navigator] scheme in
            if navigator.systemScheme != scheme { navigator.systemScheme = scheme }
        }
        update(deck)
        return deck
    }

    func updateUIViewController(_ deck: DeckController, context: Context) { update(deck) }

    private func update(_ deck: DeckController) {
        deck.paper = paper
        deck.update(active: active, scheme: scheme, appScheme: appScheme, slots: slots, settles: onPage ? (still ? 0 : 16) : nil)
    }

    /// A tab's controller, always pinned to a resolved scheme: left unspecified, a tab shown as a
    /// tab would follow the window's scheme rather than its paper's. A reader's paper moves only its
    /// own tab and the deck's `StatusBarWindow`, never the window.
    final class SlotHost: UIHostingController<SlotRoot> {
        var scheme: ColorScheme? {
            didSet {
                guard scheme != oldValue else { return }
                overrideUserInterfaceStyle = switch scheme {
                case .dark: .dark
                case .light: .light
                default: .unspecified
                }
            }
        }
    }

    final class DeckController: UIViewController {
        private let make: (TabSlot) -> SlotHost
        private let onSystemScheme: (ColorScheme) -> Void
        private var watchingScene = false
        private var hosts: [TabSlot: SlotHost] = [:]
        private var active: TabSlot?
        private var scheme: ColorScheme?
        private var appScheme: ColorScheme?
        private weak var current: SlotHost?
        private var shown: TabSlot?
        private var slots: [TabSlot] = []
        /// How far to the side an opened page starts, or nil for a list.
        private var settles: CGFloat?
        private var statusBar: StatusBarWindow?

        var paper: UIColor? {
            get { view.backgroundColor }
            set { if view.backgroundColor != newValue { view.backgroundColor = newValue } }
        }

        init(make: @escaping (TabSlot) -> SlotHost, onSystemScheme: @escaping (ColorScheme) -> Void) {
            self.make = make
            self.onSystemScheme = onSystemScheme
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidLoad() {
            super.viewDidLoad()
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (deck: DeckController, _) in
                deck.attachActive()
                deck.onSystemScheme(deck.systemScheme)
            }
        }

        /// The scene's traits follow the system's even while the window is overridden, so the app's
        /// Auto scheme keeps up with a switch made under a Night reader.
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            onSystemScheme(systemScheme)
            guard !watchingScene, let scene = view.window?.windowScene else { return }
            watchingScene = true
            statusBar = StatusBarWindow(windowScene: scene)
            attachActive()
            scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: UIWindowScene, _) in
                guard let self else { return }
                self.attachActive()
                self.onSystemScheme(self.systemScheme)
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attachActive()
        }

        func update(active: TabSlot, scheme: ColorScheme?, appScheme: ColorScheme?, slots: [TabSlot], settles: CGFloat?) {
            self.active = active
            self.scheme = scheme
            self.appScheme = appScheme
            self.slots = slots
            self.settles = settles
            for slot in hosts.keys where !slots.contains(slot) && slot != active {
                remove(slot)
            }
            attachActive()
        }

        /// Shows the active tab, making it first if it's new. Visited tabs stay attached and hidden
        /// rather than removed from the view tree, so returning to an open reader is a layer flip
        /// with zero UIKit/TextKit/Liquid Glass teardown or re-attachment.
        private func attachActive() {
            guard let active, isViewLoaded, !view.bounds.isEmpty else { return }
            let resolved = scheme ?? appScheme ?? systemScheme
            let host = hosts[active] ?? host(for: active, scheme: resolved)
            // Before the guard, so a new paper on the tab already showing moves the status bar too.
            host.scheme = resolved
            statusBar?.style = resolved == .dark ? .lightContent : .darkContent
            guard current !== host else { return }
            if let previous = current {
                previous.view.isHidden = true
                previous.view.isUserInteractionEnabled = false
                previous.view.accessibilityElementsHidden = true
            }
            if host.view.superview !== view {
                host.view.frame = view.bounds
                view.addSubview(host.view)
            } else if host.view.frame != view.bounds {
                host.view.frame = view.bounds
            }
            host.view.isHidden = false
            host.view.isUserInteractionEnabled = true
            host.view.accessibilityElementsHidden = false
            view.bringSubviewToFront(host.view)
            settle(host.view.layer, from: shown, to: active)
            current = host
            shown = active
        }

        /// Brings an opened page in from the side of the tab before it. The tab left is already
        /// hidden, so two pages never show through each other.
        private func settle(_ layer: CALayer, from: TabSlot?, to: TabSlot) {
            layer.removeAnimation(forKey: "side")
            layer.removeAnimation(forKey: "fade")
            guard let settles, let from, let start = slots.firstIndex(of: from), let end = slots.firstIndex(of: to) else { return }
            let right = (end > start) == (view.effectiveUserInterfaceLayoutDirection == .leftToRight)
            layer.settle("transform.translation.x", by: right ? settles : -settles, InklingMotion.placeSpring, key: "side")
            layer.settle("opacity", by: InklingMotion.arriving - 1, InklingMotion.touchSpring, key: "fade")
        }

        /// The system's Light or Dark, which the screen keeps whatever the window is overridden to.
        private var systemScheme: ColorScheme {
            let screen = view.window?.windowScene?.screen.traitCollection ?? traitCollection
            return screen.userInterfaceStyle == .dark ? .dark : .light
        }

        /// Pins `scheme` before the host joins the deck, so a tab never resolves its traits in the
        /// window's scheme first.
        private func host(for slot: TabSlot, scheme: ColorScheme) -> SlotHost {
            let host = make(slot)
            host.scheme = scheme
            host.view.backgroundColor = .clear
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addChild(host)
            view.addSubview(host.view)
            host.didMove(toParent: self)
            hosts[slot] = host
            return host
        }

        private func remove(_ slot: TabSlot) {
            guard let host = hosts.removeValue(forKey: slot) else { return }
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            if current === host { current = nil }
        }
    }
}

/// Carries only the status bar's style, from the active tab's paper. The window's root belongs to
/// SwiftUI and never asks the deck, and a new scheme on the window would re-trait every mounted tab,
/// the bars and the dock, so a window above it that takes no touches and shows nothing sets it.
private final class StatusBarWindow: UIWindow {
    private let controller = Controller()

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        windowLevel = .normal + 1
        backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        rootViewController = controller
        isHidden = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var style: UIStatusBarStyle {
        get { controller.style }
        set { controller.style = newValue }
    }

    private final class Controller: UIViewController {
        var style: UIStatusBarStyle = .default {
            didSet { if style != oldValue { setNeedsStatusBarAppearanceUpdate() } }
        }

        override var preferredStatusBarStyle: UIStatusBarStyle { style }

        override func loadView() {
            view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }
    }
}
#endif
