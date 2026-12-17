/// The app's top-level places: the tabs on iPhone, and on the Mac the sidebar, which leaves
/// Profile to Settings.
enum Section: String, CaseIterable, Identifiable, Hashable {
    case inbox, library, writing, profile

    static let sidebar: [Section] = [.inbox, .library, .writing]

    var id: Self { self }

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .library: "Library"
        case .writing: "Writing"
        case .profile: "Profile"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .library: "books.vertical"
        case .writing:
            #if os(iOS)
            "doc.text"
            #else
            "pencil.line"
            #endif
        case .profile:
            #if os(iOS)
            "square.grid.2x2"
            #else
            "person.crop.circle"
            #endif
        }
    }

    var activeSymbol: String {
        switch self {
        case .inbox: "tray.fill"
        case .library: "books.vertical.fill"
        case .writing:
            #if os(iOS)
            "doc.text.fill"
            #else
            "pencil.line"
            #endif
        case .profile:
            #if os(iOS)
            "square.grid.2x2.fill"
            #else
            "person.crop.circle.fill"
            #endif
        }
    }
}

/// Destinations from the More / Profile hub that the reader can pin directly onto the bottom tab bar.
enum PinnedShortcut: String, CaseIterable, Identifiable, Hashable {
    case highlights, archive, appearance, provider, account

    var id: Self { self }

    var title: String {
        switch self {
        case .highlights: "Highlights"
        case .archive: "Archive"
        case .appearance: "Appearance"
        case .provider: "AI Provider"
        case .account: "Account & Feeds"
        }
    }

    var symbol: String {
        switch self {
        case .highlights: "bookmark"
        case .archive: "archivebox"
        case .appearance: "textformat.size"
        case .provider: "sparkles"
        case .account: "person.crop.circle"
        }
    }

    var activeSymbol: String {
        switch self {
        case .highlights: "bookmark.fill"
        case .archive: "archivebox.fill"
        case .appearance: "textformat.size"
        case .provider: "sparkles"
        case .account: "person.crop.circle.fill"
        }
    }
}

/// One slot on the customizable iPhone bottom tab bar: a core section or a user-pinned shortcut.
enum TabSlot: Hashable, Identifiable {
    case section(Section)
    case shortcut(PinnedShortcut)

    var id: String {
        switch self {
        case .section(let section): "section-\(section.rawValue)"
        case .shortcut(let shortcut): "shortcut-\(shortcut.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .section(let section): section.title
        case .shortcut(let shortcut): shortcut.title
        }
    }

    /// Short names fit even when both shortcut slots are occupied. VoiceOver,
    /// the large content viewer and drag previews use the full destination title.
    var caption: String {
        switch self {
        case .shortcut(.highlights): "Marks"
        case .shortcut(.appearance): "Display"
        case .shortcut(.provider): "AI"
        case .shortcut(.account): "Account"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .section(let section): section.symbol
        case .shortcut(let shortcut): shortcut.symbol
        }
    }

    var activeSymbol: String {
        switch self {
        case .section(let section): section.activeSymbol
        case .shortcut(let shortcut): shortcut.activeSymbol
        }
    }
}

/// What the Inbox shows: everything still to read, or one kind of it.
enum InboxFilter: String, CaseIterable, Identifiable, Hashable {
    case all, saved, newsletters, feeds

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .saved: "Saved"
        case .newsletters: "Newsletters"
        case .feeds: "Feeds"
        }
    }
}
