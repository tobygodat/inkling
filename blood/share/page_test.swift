// Runs page.js as Safari does, in WebKit, on pages made up here. No window, no network, nothing kept.
//   swift share/page_test.swift            from blood/
import AppKit
import WebKit

/// Each kind of place he may have typed in, and what a reader would miss if it went.
let editors = """
<div contenteditable>TYPED-empty</div>
<div contenteditable="true"><p>TYPED-true <b>TYPED-bold <i>TYPED-deep</i></b></p><span contenteditable="false">TYPED-chip</span></div>
<div contenteditable="PLAINTEXT-ONLY">TYPED-plain</div>
<div contenteditable="false"><p>KEEP-island</p><div contenteditable="true">TYPED-in-island</div></div>
<div style="-webkit-user-modify: read-write">TYPED-style</div>
<div hidden contenteditable="true">TYPED-hidden</div>
<div id="late">TYPED-late</div><script>document.getElementById("late").contentEditable = "true";</script>
<form><input value="TYPED-input"><input type="password" value="TYPED-password"><textarea>TYPED-area</textarea><select><option>TYPED-option</option></select></form>
"""
let article = """
<article><h1>KEEP-title</h1><p id="first" onclick="GONE-click()">KEEP-first <em>KEEP-em</em> <a href="javascript:GONE()">KEEP-link</a></p>
<p contenteditable="false">KEEP-false</p><p contenteditable="nonsense">KEEP-nonsense</p><p>KEEP-last</p></article>
"""
let extras = """
<script type="application/ld+json">{"headline":"KEEP-data"}</script><script>var a = "GONE-script";</script>
<template>GONE-template</template><iframe srcdoc="GONE-srcdoc"></iframe>
"""
func page(_ body: String, _ attributes: String = "") -> String {
    "<!doctype html><html><head><title>Tides</title><meta name=\"csrf-token\" content=\"GONE-token\"></head><body \(attributes)>\(body)</body></html>"
}
func marks(_ prefix: String, _ text: String) -> Set<String> {
    Set(text.matches(of: try! Regex(prefix + "-[a-z-]*[a-z]")).map { String(text[$0.range]) })
}

@MainActor final class Runner: NSObject, WKNavigationDelegate {
    let web: WKWebView
    var loaded: CheckedContinuation<Void, Never>?
    var bad = 0
    override init() {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 800), configuration: settings)
        super.init()
        web.navigationDelegate = self
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?.resume(); loaded = nil }

    /// What page.js hands to inkling, after `before` has run in the page.
    func share(_ html: String, _ before: String = "") async throws -> [String: String] {
        await withCheckedContinuation { loaded = $0; web.loadHTMLString(html, baseURL: nil) }
        let script = try String(contentsOfFile: "share/page.js", encoding: .utf8)
        let was = "document.documentElement.outerHTML"
        let said = try await web.callAsyncJavaScript("""
            \(before);
            const was = \(was);
            \(script)
            const page = await new Promise(done => ExtensionPreprocessingJS.run({ completionFunction: done }));
            page.untouched = String(was === \(was));
            return page;
            """, contentWorld: .page)
        return said as! [String: String]
    }
    func check(_ name: String, _ ok: Bool, _ seen: Any = "") {
        print(ok ? "ok   \(name)" : "FAIL \(name): \(seen)")
        if !ok { bad += 1 }
    }
    func run() async throws {
        let whole = try await share(page(article + editors + extras))
        let html = whole["html"]!
        let expected = marks("KEEP", article + editors + extras)
        check("the article is all there", marks("KEEP", html) == expected, expected.subtracting(marks("KEEP", html)))
        check("nothing he typed is", !html.contains("TYPED"), marks("TYPED", html))
        check("nothing that runs or signs him in is", !html.contains("GONE"), marks("GONE", html))
        check("the page in front of him is unchanged", whole["untouched"] == "true")
        check("without a selection there is no quote", whole["words"] == "" && whole["title"] == "Tides", whole)

        let select = "getSelection().selectAllChildren(document.querySelector('%'))"
        let quote = try await share(page(article + editors), select.replacingOccurrences(of: "%", with: "#first"))
        check("a selected quote is kept", quote["words"]!.contains("KEEP-first KEEP-em"), quote["words"]!)
        let own = try await share(page(article + editors), select.replacingOccurrences(of: "%", with: "[contenteditable=true] p"))
        check("so are his own words when he selects them", own["words"]!.contains("TYPED-true"), own["words"]!)
        check("and only as the quote", !own["html"]!.contains("TYPED"))

        // The whole page is an editor. inkling downloads the address instead.
        let design = try await share(page(article), "document.designMode = 'on'")
        check("a page in design mode is not copied", design["html"] == "", design["html"]!)
        let body = try await share(page(article, "contenteditable"))
        check("nor is one whose body is an editor", body["html"] == "", body["html"]!)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    let runner = Runner()
    do { try await runner.run() } catch { print("FAIL \(error)"); exit(1) }
    exit(runner.bad == 0 ? 0 : 1)
}
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { print("FAIL no answer in 60 s"); exit(1) }
app.run()
