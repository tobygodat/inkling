import SwiftUI

@main
struct InklingApp: App {
    @State private var shelf = Shelf.launch()
    @State private var navigator = Navigator()
    @AppStorage("appearance") private var appearance = Appearance.system

    init() {
        Fonts.register()
        #if os(iOS)
        FrameProbe.startIfAsked()
        // One appearance for every bar state, so the reader's `toolbarColorScheme` materializing its
        // own on a push or pop can't put SF Pro back over the serif titles, large or collapsed.
        if let title = UIFont(name: Fonts.serifSemibold, size: 34),
           let inline = UIFont(name: Fonts.serifSemibold, size: 17) {
            let scaled = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: title)
            let inlineScaled = UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)
            let bar = UINavigationBarAppearance()
            bar.configureWithTransparentBackground()
            bar.largeTitleTextAttributes = [.font: scaled]
            bar.titleTextAttributes = [.font: inlineScaled]
            let proxy = UINavigationBar.appearance()
            proxy.largeTitleTextAttributes = [.font: scaled]
            proxy.titleTextAttributes = [.font: inlineScaled]
            proxy.standardAppearance = bar
            proxy.scrollEdgeAppearance = bar
            proxy.compactAppearance = bar
            proxy.compactScrollEdgeAppearance = bar
        }
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            AppRoot(shelf: shelf, navigator: navigator)
        }
        .defaultSize(width: 1280, height: 800)
        .commands { InklingCommands(shelf: shelf, navigator: navigator) }

        Settings {
            SettingsView()
                .environment(shelf)
                .environment(navigator)
                .appColorScheme()
                .preferredColorScheme(Appearance.forced ?? appearance.scheme)
        }
        #else
        WindowGroup {
            AppRoot(shelf: shelf, navigator: navigator)
        }
        #endif
    }
}

/// The window's root, in the app's own scheme only. A reader's paper never reaches the window: a
/// new scheme there re-resolves every mounted tab and sheet. Each tab's host in `PhoneTabDeck`
/// pins its paper's style and the status bar's instead.
private struct AppRoot: View {
    let shelf: Shelf
    let navigator: Navigator
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        RootView()
            .environment(shelf)
            .environment(navigator)
            .preferredColorScheme(navigator.readerScheme ?? Appearance.forced ?? appearance.scheme)
    }
}
