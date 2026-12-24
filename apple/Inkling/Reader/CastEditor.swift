import InklingCore
import SwiftUI

struct CastEditor: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var type
    let voice: Narration
    @State private var names: [String]?
    @State private var filter = ""

    var body: some View {
        if let book = voice.book {
            let id = book.bookID
            let cast = voice.voices.preferences.casts[id] ?? BookCast()
            Toggle("Use a cast for this book", isOn: Binding(get: { cast.enabled }, set: { enabled in
                voice.voices.audition.stop()
                voice.voices.edit {
                    if enabled, let names { $0.casts[id, default: BookCast()].enable(speakers: names) }
                    else { $0.casts[id, default: BookCast()].enabled = false }
                }
            }))
            .settingsRow()
            .disabled(!cast.enabled && names == nil)
            .accessibilityIdentifier("use-cast")
            .task(id: id) {
                guard names == nil else { return }
                let found = await NarrationBook.speakers(in: book.rendered.text.string)
                guard !Task.isCancelled else { return }
                names = found
            }
            Text("The narrator reads the prose, dialogue tags and any lines without a clear speaker.")
                .voiceFootnote(palette)
            if names == nil {
                ProgressView("Finding speakers…").controlSize(.small)
            } else if cast.enabled {
                Divider().overlay(Color(palette.hairline))
                if let names {
                    if names.isEmpty {
                        Text("No named speakers found. The narrator will read every line.")
                            .font(.serif(.reading, mac: 16))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        if names.count > 8 { VoiceField("Find a character", text: $filter, id: "find-character") }
                        LazyVStack(spacing: Space.near) {
                            ForEach(names.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }, id: \.self) { name in
                                character(name, in: cast, book: id)
                            }
                        }
                    }
                }
            }
        }
    }

    private func character(_ name: String, in cast: BookCast, book: String) -> some View {
        let key = name.lowercased()
        let selected = cast.voice(for: name, narrator: voice.voice)
        let take = NarrationTake("I was hoping you would come.", voice: selected,
                                 design: selected == voice.voice ? voice.voices.narrator.design : VoiceDesign())
        let choice = Binding<BookCast.Part?>(get: { cast.parts[key] }, set: { part in
            voice.voices.audition.stop()
            voice.voices.edit { $0.casts[book, default: BookCast()].parts[key] = part }
        })
        return HStack(spacing: Space.near) {
            AuditionButton(voice: voice, take: take, id: key, label: "Hear \(name) as \(selected.title)", compact: true)
            type.pair(spacing: Space.near) {
                Text(name).font(.serif(.reading, mac: 17))
                Spacer(minLength: 0)
                Menu {
                    Picker("Voice for \(name)", selection: choice) {
                        Text("Automatic").tag(BookCast.Part?.none)
                        Text("Narrator").tag(BookCast.Part?.some(.narrator))
                        ForEach(NarrationVoice.allCases.filter { $0 != .system }) { value in
                            Text(value.title).tag(BookCast.Part?.some(.voice(value)))
                        }
                    }
                } label: {
                    HStack(spacing: Space.near) {
                        Text(cast.parts[key] == nil ? "Auto · \(selected.title)" : cast.parts[key] == .narrator ? "Narrator" : selected.title)
                        #if os(iOS)
                        Image(systemName: "chevron.up.chevron.down").font(.inter(.small))
                        #endif
                    }
                    .frame(minHeight: Space.rowHeight.mac(24))
                }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Voice for \(name)")
                .accessibilityValue(selected.title)
                .accessibilityIdentifier("cast-\(key)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
