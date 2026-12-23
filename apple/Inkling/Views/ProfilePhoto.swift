#if os(iOS)
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// One device-local thumbnail shared by all mounted tabs. The original photo
/// and its metadata never go into the library or sync.
@Observable
final class ProfilePhoto {
    private let file: URL
    private(set) var image: UIImage?
    private(set) var loading = false

    init(folder: URL) {
        file = folder.appending(path: "profile-photo.jpg")
        image = UIImage(contentsOfFile: file.path)
    }

    func choose(_ item: PhotosPickerItem) async throws {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
        let thumbnail = try await Shelf.offMain { try Self.thumbnail(data) }
        try Task.checkCancellation()
        guard let picture = UIImage(data: thumbnail) else { throw CocoaError(.fileReadCorruptFile) }
        try thumbnail.write(to: file, options: .atomic)
        image = picture
    }

    func remove() throws {
        try FileManager.default.removeItem(at: file)
        image = nil
    }

    nonisolated private static func thumbnail(_ data: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        let edge = min(preview.width, preview.height)
        let square = CGRect(x: (preview.width - edge) / 2, y: (preview.height - edge) / 2, width: edge, height: edge)
        let result = NSMutableData()
        guard let crop = preview.cropping(to: square),
              let jpeg = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(jpeg, crop, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(jpeg) else { throw CocoaError(.fileWriteUnknown) }
        return result as Data
    }
}

private struct Portrait: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    var side: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(Color(palette.navigation).opacity(Opacity.wash))
            if let image = shelf.profilePhoto.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill")
                    .font(.inter(.body))
                    .foregroundStyle(Color(palette.navigation))
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct ProfileButton: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette

    private static let portrait: CGFloat = 36
    /// From its trailing edge to where the rows' titles start. The portrait begins where their pictures do.
    static let gap = ItemRow.picture + Space.row - (44 + portrait) / 2

    var body: some View {
        let stopped = shelf.account.syncStopped
        Button(action: navigator.openProfile) {
            Portrait(side: Self.portrait)
                .overlay(alignment: .topTrailing) {
                    if stopped {
                        Circle().fill(Color(palette.ink))
                            .frame(width: 8, height: 8)
                            .background { Circle().inset(by: -2).fill(Color(palette.ground)) }
                            .offset(x: 2, y: -2)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle())
        .accessibilityLabel("Profile")
        .accessibilityValue(stopped ? "Sync stopped" : "")
        .accessibilityIdentifier("open-profile")
        .contextMenu { ProfileActions() }
    }
}

struct ProfilePhotoEditor: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @State private var editing = false
    @State private var choosing = false
    @State private var selection: PhotosPickerItem?
    @State private var removing = false

    var body: some View {
        let photo = shelf.profilePhoto
        Button {
            if photo.image == nil { choosing = true }
            else { editing = true }
        } label: {
            Portrait()
                .overlay(alignment: .bottomTrailing) {
                    if photo.loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "camera.fill").resizable().scaledToFit()
                            .foregroundStyle(Color(palette.ground))
                            .frame(width: 10, height: 10)
                            .frame(width: 16, height: 16)
                            .background(Color(palette.navigation), in: .circle)
                            .background { Circle().inset(by: -1.5).fill(Color(palette.ground)) }
                            .offset(x: 5, y: 4)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle())
        .disabled(photo.loading)
        .accessibilityLabel("Edit profile photo")
        .accessibilityIdentifier("profile-photo")
        .confirmationDialog("Profile photo", isPresented: $editing) {
            Button("Choose Photo") { choosing = true }
            Button("Remove Photo") { removing = true }
            Button("Cancel", role: .cancel) {}
        }
        .photosPicker(isPresented: $choosing, selection: $selection, matching: .images)
        .task(id: selection) {
            guard let selection else { return }
            defer { self.selection = nil }
            do { try await photo.choose(selection) }
            catch {
                if !Task.isCancelled { shelf.failure = "Couldn’t use this photo. Try another image." }
            }
        }
        .alert("Remove profile photo?", isPresented: $removing) {
            Button("Remove") {
                do { try photo.remove() }
                catch { shelf.failure = "Couldn’t remove the profile photo. Try again." }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your original photo stays in Photos.")
        }
    }
}
#endif
