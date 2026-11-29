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
        #if os(iOS)
        .overlay {
            if DevFeedback.shows { DevFeedbackOverlay() }
        }
        #endif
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
        }
        .onChange(of: phase) {
            if phase == .active {
                shelf.account.syncNow()
            } else {
                shelf.flushPlaces()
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
/// Every visited tab, core section or pinned shortcut, kept alive under a custom native Liquid Glass
/// floating dock (`PhoneTabDock`). Keeping each tab's stack mounted means switching away from an
/// open book or article and back takes zero frames and never re-mounts or flitters the reader.
struct PhoneRoot: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var windowScheme
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        @Bindable var asker = shelf.asker
        ZStack(alignment: .bottom) {
            PhoneTabDeck(
                shelf: shelf,
                navigator: navigator,
                active: navigator.activeTabSlot,
                scheme: navigator.readerScheme,
                appScheme: Appearance.forced ?? appearance.scheme,
                slots: navigator.tabSlots
            )
            .ignoresSafeArea()

            PhoneTabDock()
                .environment(\.colorScheme, navigator.readerScheme ?? windowScheme)
                .zIndex(10)
        }
        // The window keeps the app's scheme, so the bars over a reader take its paper's here.
        .overlay { PhoneAskDock().environment(\.colorScheme, navigator.readerScheme ?? windowScheme) }
        .background { AskPlaceSync() }
        .sheet(isPresented: $asker.adding) { addSheet }
        .sheet(isPresented: $asker.choosingProvider) { providerSheet }
    }

    private var addSheet: some View {
        AskAddSheet()
            .presentationDetents([.height(shelf.asker.suggestions.isEmpty ? 186 : (shelf.asker.selected != nil ? 316 : 264))])
            .presentationBackground(Color(palette.ground))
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
            .onChange(of: navigator.inboxPath) { sync() }
            .onChange(of: navigator.libraryPath) { sync() }
            .onChange(of: navigator.writingPath) { sync() }
            .onChange(of: navigator.profilePath) { sync() }
            .onChange(of: navigator.shortcutPaths) { sync() }
    }

    private func sync() {
        switch navigator.activeTabSlot {
        case .section(.inbox) where navigator.inboxPath.isEmpty:
            shelf.asker.place = .screen(.inbox)
        case .section(.library) where navigator.libraryPath.isEmpty:
            shelf.asker.place = .screen(.library)
        case .section(.writing) where navigator.writingPath.isEmpty:
            shelf.asker.place = .screen(.writing)
        case .section(.profile) where !readingOnProfile:
            shelf.asker.place = .screen(.profile)
        case .shortcut(let shortcut) where navigator.path(for: shortcut).isEmpty:
            shelf.asker.place = .screen(.profile)
        default:
            break
        }
    }

    /// Whether the reader Ask points at is still pushed on Profile, so Archive, Highlights and
    /// the hub's root take the place back once it pops.
    private var readingOnProfile: Bool {
        guard case .reading(let model) = shelf.asker.place else { return false }
        return navigator.isReading(model.item.id, in: .section(.profile))
    }
}

/// One tab's whole stack. It reads the shelf and the navigator itself, so its hosting controller's
/// root view is set once and never rewritten, and only the tab whose state changed redraws.
private struct TabSlotView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.colorScheme) private var scheme
    let slot: TabSlot

    var body: some View {
        let palette = shelf.chromePalette(scheme)
        stack
            .environment(\.palette, palette)
            .tint(Color(palette.ink))
    }

    @ViewBuilder private var stack: some View {
        @Bindable var navigator = navigator
        switch slot {
        case .section(.inbox):
            NavigationStack(path: $navigator.inboxPath) { reading(.inbox) }
        case .section(.library):
            NavigationStack(path: $navigator.libraryPath) { reading(.library) }
        case .section(.writing):
            NavigationStack(path: $navigator.writingPath) {
                SectionView(section: .writing)
                    .navigationDestination(for: DocumentRoute.self) { route in
                        WritingView(documentId: route.id)
                    }
            }
        case .section(.profile):
            NavigationStack(path: $navigator.profilePath) {
                reading(.profile)
                    .navigationDestination(for: HubRoute.self) { HubDestination(route: $0) }
            }
        case .shortcut(let shortcut):
            NavigationStack(path: Binding(get: { navigator.path(for: shortcut) }, set: { navigator.setPath($0, for: shortcut) })) {
                HubDestination(route: shortcut)
                    .navigationDestination(for: String.self) { id in
                        PhoneReader(id: id, slot: slot)
                    }
            }
        }
    }

    private func reading(_ section: Section) -> some View {
        SectionView(section: section)
            .navigationDestination(for: String.self) { id in
                PhoneReader(id: id, slot: slot)
            }
    }
}

/// A Profile destination, pushed from the hub or at the root of its pinned shortcut's tab.
private struct HubDestination: View {
    @Environment(\.palette) private var palette
    let route: HubRoute

    var body: some View {
        switch route {
        case .highlights:
            HighlightsView()
        case .archive:
            ArchiveView()
        case .appearance:
            ScrollView {
                AppearancePanel(target: .reading, includeListDensity: true)
            }
            .contentMargins(.bottom, PhoneTabDock.reservedHeight + 12, for: .scrollContent)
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
    @Environment(Shelf.self) private var shelf
    @Environment(\.appColorScheme) private var appColorScheme
    @Environment(\.displayScale) private var displayScale
    let id: String
    let slot: TabSlot

    var body: some View {
        if let item = shelf.item(id) {
            ReaderView(item: item, shelf: shelf, scheme: appColorScheme, scale: displayScale, slot: slot)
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

/// Holds visited tab `UIHostingController`s alive in memory while attaching only the active tab's
/// view to the window — just like `UITabBarController`. Each tab is made lazily on first visit, at
/// the deck's full bounds, so its `NavigationStack` and search bar never start collapsed. An update
/// only says which tab shows and in which scheme; it never rewrites a tab's root view.
private struct PhoneTabDeck: UIViewControllerRepresentable {
    let shelf: Shelf
    let navigator: Navigator
    let active: TabSlot
    let scheme: ColorScheme?
    /// The app's own Light or Dark, or nil to follow the system.
    let appScheme: ColorScheme?
    let slots: [TabSlot]

    func makeUIViewController(context: Context) -> DeckController {
        let deck = DeckController { [shelf, navigator] slot in
            SlotHost(rootView: SlotRoot(slot: slot, shelf: shelf, navigator: navigator))
        } onSystemScheme: { [navigator] scheme in
            if navigator.systemScheme != scheme { navigator.systemScheme = scheme }
        }
        deck.update(active: active, scheme: scheme, appScheme: appScheme, keeping: Set(slots))
        return deck
    }

    func updateUIViewController(_ deck: DeckController, context: Context) {
        deck.update(active: active, scheme: scheme, appScheme: appScheme, keeping: Set(slots))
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

        /// Whether the tab's first showing has been put at its top, its large title open.
        private(set) var settledLargeTitle = false
        private var settleAttempts = 0
        /// The most layout passes a search drawer and its large title are waited for.
        private static let maxSettleAttempts = 20

        private var expectsSearchBar: Bool {
            switch rootView.slot {
            case .section(.inbox), .section(.library), .shortcut(.archive): true
            default: false
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            guard !settledLargeTitle, view.window != nil, !view.isHidden else { return }
            settleAttempts += 1
            if settleLargeTitleIfReady() || settleAttempts >= Self.maxSettleAttempts {
                settledLargeTitle = true
            } else {
                // The drawer's inset can settle in a layout of the bar alone, which never lays
                // this view out again, so ask for one more pass, a bounded number of times.
                DispatchQueue.main.async { [weak self] in self?.view.setNeedsLayout() }
            }
        }

        /// A stack whose search drawer was laid out before the deck reached the window can open
        /// scrolled under its bar, its large title collapsed. Tabs that own a search drawer wait
        /// until UIKit attaches `searchController` and expands the large title (>= 140 pt); tabs
        /// without a search drawer settle immediately with zero retry loop.
        private func settleLargeTitleIfReady() -> Bool {
            guard expectsSearchBar else { return true }
            guard let navigation = Self.firstNavigationController(in: self),
                  let root = navigation.viewControllers.first else { return false }
            guard navigation.navigationBar.prefersLargeTitles,
                  root.navigationItem.largeTitleDisplayMode != .never else { return true }
            guard root.navigationItem.searchController != nil,
                  let scroll = Self.firstScrollView(in: root.view) else { return false }
            if scroll.isTracking || scroll.isDecelerating { return true }
            let chrome = scroll.adjustedContentInset.top - view.safeAreaInsets.top
            guard chrome > 80 else { return false }
            let x = scroll.contentOffset.x
            if navigation.navigationBar.bounds.height < 140 {
                scroll.setContentOffset(CGPoint(x: x, y: -scroll.adjustedContentInset.top - 100), animated: false)
                navigation.navigationBar.sizeToFit()
                navigation.view.layoutIfNeeded()
                scroll.setContentOffset(CGPoint(x: x, y: -scroll.adjustedContentInset.top), animated: false)
                return navigation.navigationBar.bounds.height >= 140
            }
            let top = -scroll.adjustedContentInset.top
            if abs(scroll.contentOffset.y - top) > 0.5 {
                scroll.setContentOffset(CGPoint(x: x, y: top), animated: false)
            }
            navigation.navigationBar.sizeToFit()
            return true
        }

        private static func firstNavigationController(in controller: UIViewController) -> UINavigationController? {
            if let navigation = controller as? UINavigationController { return navigation }
            for child in controller.children {
                if let found = firstNavigationController(in: child) { return found }
            }
            return nil
        }

        private static func firstScrollView(in view: UIView) -> UIScrollView? {
            var queue = [view]
            while !queue.isEmpty {
                let next = queue.removeFirst()
                if let scroll = next as? UIScrollView { return scroll }
                queue.append(contentsOf: next.subviews)
            }
            return nil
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
        private var statusBar: StatusBarWindow?

        init(make: @escaping (TabSlot) -> SlotHost, onSystemScheme: @escaping (ColorScheme) -> Void) {
            self.make = make
            self.onSystemScheme = onSystemScheme
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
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

        func update(active: TabSlot, scheme: ColorScheme?, appScheme: ColorScheme?, keeping slots: Set<TabSlot>) {
            self.active = active
            self.scheme = scheme
            self.appScheme = appScheme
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
            current = host
            if !host.settledLargeTitle { host.view.setNeedsLayout() }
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
