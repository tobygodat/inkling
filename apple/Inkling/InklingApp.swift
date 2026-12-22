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
        if let title = UIFont(name: Fonts.serifSemibold, size: TypeSize.page.rawValue),
           let inline = UIFont(name: Fonts.serifSemibold, size: TypeSize.reading.rawValue) {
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

/// The window uses the app scheme unless the user links Home to the reading paper.
/// Individual pages can still override their own tab without changing the window.
private struct AppRoot: View {
    let shelf: Shelf
    let navigator: Navigator
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        RootView()
            .environment(shelf)
            .environment(navigator)
            #if os(iOS)
            .preferredColorScheme(shelf.homeScheme ?? Appearance.forced ?? appearance.scheme)
            #else
            .preferredColorScheme(Appearance.forced ?? appearance.scheme)
            #endif
    }
}
