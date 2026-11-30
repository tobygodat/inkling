import SwiftUI

/// The chapters of the open book, the one being read marked, and the steps to the chapters either
/// side of it. It rises from the foot of the iPhone and hangs from its button on the Mac, as
/// Appearance does.
struct ContentsPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var environmentPalette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(Shelf.self) private var shelf: Shelf?
    let model: ReaderModel

    private var palette: Palette {
        #if os(macOS)
        if environmentPalette.isDark != (colorScheme == .dark) {
            return shelf?.chromePalette(colorScheme) ?? (colorScheme == .dark ? .darkFallback : .lightFallback)
        }
        #endif
        return environmentPalette
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Self.stepGap) {
                Text("Contents")
                    .font(.inter(15, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color(palette.ink))
                Spacer()
                step("Previous Chapter", systemImage: "chevron.backward", disabled: model.chapter == 0) { choose(model.chapter - 1) }
                step("Next Chapter", systemImage: "chevron.forward", disabled: model.chapter + 1 >= model.chapters) { choose(model.chapter + 1) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(.leading, 20)
            .padding(.trailing, Self.stepTrailing)
            .padding(.top, Self.headerTop)
            .padding(.bottom, Self.headerBottom)

            ScrollViewReader { list in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.rendered.titles.indices, id: \.self) { index in
                            row(index)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .onAppear { list.scrollTo(model.chapter, anchor: .center) }
            }
        }
        .frame(minWidth: 320, idealWidth: 360)
    }

    /// A step to the chapter either side. On iPhone its target is DESIGN.md's 44 pt, with the
    /// header's insets drawn in by the room it adds, so the chevrons sit where they did.
    private func step(_ title: String, systemImage: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                #endif
        }
        .foregroundStyle(Color(palette.ink).opacity(disabled ? 0.32 : 1))
        .disabled(disabled)
    }

    #if os(iOS)
    private static let stepGap: CGFloat = 0
    private static let stepTrailing: CGFloat = 8
    private static let headerTop: CGFloat = 9
    private static let headerBottom: CGFloat = 0
    #else
    private static let stepGap: CGFloat = 4
    private static let stepTrailing: CGFloat = 20
    private static let headerTop: CGFloat = 20
    private static let headerBottom: CGFloat = 8
    #endif

    private func row(_ index: Int) -> some View {
        let reading = index == model.chapter
        return Button { choose(index) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(model.rendered.titles[index])
                    .font(.inter(15, weight: reading ? .semibold : .regular, relativeTo: .body))
                    .foregroundStyle(Color(reading ? palette.ink : palette.muted))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if reading {
                    Image(systemName: "checkmark")
                        .font(.inter(13, weight: .semibold, relativeTo: .footnote))
                        .foregroundStyle(Color(palette.ink))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle(scale: 0.98, pressedOpacity: 0.85))
        .accessibilityAddTraits(reading ? .isSelected : [])
        .id(index)
    }

    /// Closes the panel and dips to the chapter, as a chapter chosen from Contents always has.
    private func choose(_ index: Int) {
        dismiss()
        model.go(toChapter: index, .fade)
    }
}
