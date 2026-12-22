#if os(iOS)
import InklingCore
import SwiftUI
import UIKit

/// Holds the tab bar and Ask over the pages, and carries them on the keyboard while Ask has it.
/// UIKit moves the whole host inside the keyboard's own animation, or under the finger dragging it
/// away. SwiftUI would start a little later and move each view in the bar by itself.
struct DockHost: UIViewControllerRepresentable {
    @Environment(\.palette) private var palette
    let shelf: Shelf
    let navigator: Navigator

    func makeUIViewController(context: Context) -> DockController {
        DockController(shelf: shelf, navigator: navigator, palette: palette)
    }

    func updateUIViewController(_ dock: DockController, context: Context) { dock.palette = palette }
}

/// The dock's root view as its controller holds it. It follows the shelf and the navigator itself.
private struct DockRoot: View {
    let shelf: Shelf
    let navigator: Navigator
    let palette: Palette
    let footInset: CGFloat

    var body: some View {
        PhoneTabDock(footInset: footInset)
            .environment(shelf)
            .environment(navigator)
            .environment(\.palette, palette)
    }
}

final class DockController: UIViewController {
    private let shelf: Shelf
    private let navigator: Navigator
    private let host: UIHostingController<DockRoot>
    private var onFoot: NSLayoutConstraint?
    private var onKeyboard: NSLayoutConstraint?

    var palette: Palette {
        didSet { if palette != oldValue { refresh() } }
    }

    init(shelf: Shelf, navigator: Navigator, palette: Palette) {
        self.shelf = shelf
        self.navigator = navigator
        self.palette = palette
        host = UIHostingController(rootView: DockRoot(shelf: shelf, navigator: navigator, palette: palette, footInset: 0))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = DockView()
        view.reach = { [weak self] in self?.reach ?? 0 }
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // It rises past the top of the screen on the keyboard, which would cost Ask its room there.
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        onFoot = host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        onKeyboard = host.view.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        onFoot?.isActive = true
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.heightAnchor.constraint(equalTo: view.safeAreaLayoutGuide.heightAnchor),
        ])
    }

    /// Runs inside the keyboard's animation, so taking hold of it here moves with it from the start.
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let raised = shelf.asker.raised
        guard onKeyboard?.isActive != raised else { return }
        (raised ? onFoot : onKeyboard)?.isActive = false
        (raised ? onKeyboard : onFoot)?.isActive = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let keyboard = max(0, view.safeAreaLayoutGuide.layoutFrame.maxY - view.keyboardLayoutGuide.layoutFrame.minY)
        guard shelf.asker.keyboard != keyboard else { return }
        // The conversation gives up its room as the keyboard comes, and at once under a finger.
        let move = UIAccessibility.isReduceMotionEnabled ? InklingMotion.reduced : InklingMotion.place
        withAnimation(UIView.inheritedAnimationDuration > 0 ? move : nil) { shelf.asker.keyboard = keyboard }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        refresh()
    }

    private func refresh() {
        host.rootView = DockRoot(shelf: shelf, navigator: navigator, palette: palette, footInset: view.safeAreaInsets.bottom)
    }

    /// How far up from the foot the bar takes touches. The page has the rest, through the host.
    private var reach: CGFloat {
        if shelf.asker.composing { return .infinity }
        let away = navigator.immersed || navigator.reviewing || navigator.editingText || (navigator.searching && !navigator.reading)
        return away ? 0 : PhoneTabDock.tabClearance + view.safeAreaInsets.bottom
    }
}

private final class DockView: UIView {
    var reach: () -> CGFloat = { 0 }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && point.y >= bounds.maxY - reach()
    }
}
#endif
