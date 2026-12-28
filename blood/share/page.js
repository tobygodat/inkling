// Safari runs this in the page he is looking at, and gives inkling what it returns. It changes nothing there.
var ExtensionPreprocessingJS = {
    run: function (request) {
        var page = { url: document.URL, title: document.title || "", words: "", html: "" };
        try {
            page.words = String(window.getSelection() || "");
            var copy = document.documentElement.cloneNode(true);
            var shown = document.images, copied = copy.getElementsByTagName("img");
            // A picture that came late has its address only in the page as it is now.
            if (shown.length === copied.length) {
                for (var i = 0; i < shown.length; i++) {
                    if (/^https?:/.test(shown[i].currentSrc)) { copied[i].setAttribute("src", shown[i].currentSrc); }
                }
            }
            // What he may have been writing stays behind: an editor goes with all that is in it, however the page
            // made it one. When the page itself is an editor there is no copy, and inkling downloads the address.
            var live = document.documentElement.getElementsByTagName("*"), same = copy.getElementsByTagName("*"), typed = [];
            if (/^on$/i.test(document.designMode) || (document.body && document.body.isContentEditable) || live.length !== same.length) { return; }
            for (var n = 0; n < live.length; n++) { if (live[n].isContentEditable) { typed.push(same[n]); } }
            typed.forEach(function (e) { e.remove(); });
            // Nothing that runs, and nothing he typed or that keeps him signed in.
            copy.querySelectorAll("script:not([type='application/ld+json']),template,object,embed,input,textarea,select,[type='password'],meta[name*='csrf' i],meta[name*='token' i],meta[http-equiv]").forEach(function (e) { e.remove(); });
            copy.querySelectorAll("*").forEach(function (e) {
                for (var i = e.attributes.length - 1; i >= 0; i--) {
                    var name = e.attributes[i].name;
                    if (/^on/i.test(name) || name === "srcdoc" || name === "nonce" || /^\s*javascript:/i.test(e.attributes[i].value)) { e.removeAttribute(name); }
                }
            });
            var html = "<!doctype html>" + copy.outerHTML;
            if (html.length <= 8000000) { page.html = html; }
        } catch (_) {
        } finally { request.completionFunction(page); }
    }
};
