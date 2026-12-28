#if canImport(AppKit)
import AppKit
// This companion trace really calls NSTextInputClient and NSUndoManager.
// Each marked run must leave the previous checkpoint in place until commit.
struct Step: Codable {
    let op: Int
    let fragment: String
    let expected: String
}
if let target = ProcessInfo.processInfo.environment["INKLING_WRITER_TRACE"] {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 710, height: 700),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let view = NSTextView(usingTextLayoutManager: true)
    window.contentView = view
    view.allowsUndo = true
    view.isRichText = true
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    let undo = view.undoManager!
    let model = WritingModel(id: "draft", text: "", shelf: Shelf())
    model.readEditorText = { view.string }
    model.readEditorSelection = { view.selectedRange() }
    try Data().write(to: swift)
    var steps: [Step] = []
    // What Undo and Redo should bring back, kept apart from the editor.
    var past: [String] = [], future: [String] = []
    // Undo takes back a whole event, and an event ends when the run loop comes round. Without this
    // every step is one edit, and the words expected here would be wrong.
    func endEvent() {
        for _ in 0..<500 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.001))
            if undo.groupingLevel == 0 { return }
        }
        preconditionFailure("the event never ended")
    }
    for _ in 0..<128 {
        let choices = [0, 0, 0, 1, 1, 2, 3] + (past.isEmpty ? [] : [4, 4, 4]) + (future.isEmpty ? [] : [5, 5])
        let op = choices[pick(choices.count)]
        let fragment = op == 1 ? "漢" : ["e\u{301}", "🌊", "river", "\n", "**ink**", " “yes”", "👩🏽‍💻"][pick(7)]
        let before = view.string
        let end = NSRange(location: before.utf16.count, length: 0)
        view.setSelectedRange(end)
        if op == 4 || op == 5 {
            let words = op == 4 ? past.removeLast() : future.removeLast()
            if op == 4 { future.append(before); undo.undo() } else { past.append(before); undo.redo() }
            precondition(view.string == words)
            model.markEdited()
        } else if op == 2 || op == 3 {
            let byte = UInt64(model.text.utf8.count)
            if op == 2 {
                model.applyExternalEdits([TextEdit(start: byte, end: byte, text: fragment)])
                view.string = model.text
                undo.removeAllActions()
                past = []
                future = []
            } else { model.applyExternalEdits([]) }
        } else {
            view.breakUndoCoalescing()
            if op == 1 {
                view.setMarkedText("かん", selectedRange: NSRange(location: 2, length: 0), replacementRange: end)
                endEvent()
                precondition(view.hasMarkedText())
            }
            view.insertText(fragment, replacementRange: op == 1 ? view.markedRange() : end)
            precondition(view.string == before + fragment)
            past.append(before)
            future = []
            model.markEdited()
        }
        endEvent()
        precondition(undo.canUndo == !past.isEmpty && undo.canRedo == !future.isEmpty)
        model.saveNow()
        let disk = try String(contentsOf: swift, encoding: .utf8)
        precondition(disk == view.string)
        steps.append(Step(op: op, fragment: fragment, expected: disk))
    }
    precondition(Set(steps.map(\.op)).count == 6)
    for op in [4, 5] { precondition(zip(steps, steps.dropFirst()).contains { $0.op == op && $1.op == op }) }
    try JSONEncoder().encode(steps).write(to: URL(fileURLWithPath: target))
    print("Swift native TextKit events", steps.count)
    struct Prefix: Encodable { let input: String, selected: String, draft: String, passage: String }
    let contexts = ["漢字", "日本語", "🌊", "e\u{301}", "👩🏽‍💻", "🇯🇵", "🌱あ雪"].map { symbol in
        let text = String(repeating: symbol, count: 8100) + " end"
        return Prefix(input: text, selected: String(text.prefix(4000)), draft: String(text.prefix(8000)),
                      passage: (text as NSString).substring(with: NSRange(location: 0, length: 1200)))
    }
    try JSONEncoder().encode(contexts).write(to: URL(fileURLWithPath: target + ".contexts"))
}
#endif
