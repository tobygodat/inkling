/// Main destinations and the Profile shown from their headers or Mac Settings.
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
        case .profile: "person.crop.circle"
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
        case .profile: "person.crop.circle.fill"
        }
    }
}

/// Profile destinations that can also open as top-level tabs.
enum PinnedShortcut: String, CaseIterable, Identifiable, Hashable {
    case highlights, archive, activity, appearance, provider, account, sources

    var id: Self { self }

    var title: String {
        switch self {
        case .highlights: "Highlights"
        case .archive: "Archive"
        case .activity: "Reading activity"
        case .appearance: "Appearance"
        case .provider: "AI Provider"
        case .account: "Account & Feeds"
        case .sources: "Sources"
        }
    }

    var symbol: String {
        switch self {
        case .highlights: "bookmark"
        case .archive: "archivebox"
        case .activity: "chart.bar"
        case .appearance: "textformat.size"
        case .provider: "sparkles"
        case .account: "person.text.rectangle"
        case .sources: "square.stack.3d.up"
        }
    }

    var activeSymbol: String {
        switch self {
        case .highlights: "bookmark.fill"
        case .archive: "archivebox.fill"
        case .activity: "chart.bar.fill"
        case .appearance: "textformat.size"
        case .provider: "sparkles"
        case .account: "person.text.rectangle.fill"
        case .sources: "square.stack.3d.up.fill"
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

    /// Short names fit even when all shortcut slots are occupied. VoiceOver,
    /// the large content viewer and drag previews use the full destination title.
    var caption: String {
        switch self {
        case .shortcut(.highlights): "Marks"
        case .shortcut(.activity): "Activity"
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
    case all
    #if os(iOS)
    case inProgress
    #endif
    case saved, newsletters, feeds

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        #if os(iOS)
        case .inProgress: "In progress"
        #endif
        case .saved: "Saved"
        case .newsletters: "Newsletters"
        case .feeds: "Feeds"
        }
    }
}
