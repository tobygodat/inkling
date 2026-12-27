(() => {
    const clean = s => (s || "").replace(/\s+/g, " ").trim()
    // A live chart keeps its controls. A still leaves out the ones that no longer work.
    const live = globalThis.inkLive
    const label = document.createElement("style")
    label.textContent = live ? "html {scroll-behavior:auto!important}" : `
        input, button, select, video, .play_pause_button, .slider_container,
        [role=slider], .modebar, [aria-modal=true] {visibility:hidden!important}
        .tsne-group .material-icons {display:none!important}
        .tsne-group .image {width:100%;padding-top:100%;margin-right:0}
        .tsne-group .caption {width:100%}
        figure > [role=group] button {visibility:visible!important}
        [data-ink-labels] button {visibility:visible!important}
        figure > [role=group] button[aria-pressed], figure > [role=group] button[class*=play] {visibility:hidden!important}
        figure > [role=group] [data-scroll-viewport] {overflow:visible!important}
        .cover-shimmer canvas {display:none!important}
        html {scroll-behavior:auto!important}
        img[data-ink-plot] {width:100%;height:auto}`
    document.head.append(label)
    const diagrams = new Set()
    if (globalThis.inkDiagrams) {
        const {inline, linked, images} = globalThis.inkDiagrams
        const roots = [...document.querySelectorAll("svg")].filter(s => !s.parentElement.closest("svg,template,noscript"))
        for (const i of inline) if (roots[i]) diagrams.add(roots[i])
        for (const img of document.images) {
            const i = linked.indexOf(img.src.replace(/^plate:/, "https:"))
            if (i < 0 || !images[i]) continue
            img.closest("picture")?.querySelectorAll("source").forEach(source => source.remove())
            img.removeAttribute("srcset")
            img.loading = "eager"
            img.src = "data:image/svg+xml;base64," + images[i]
            diagrams.add(img)
        }
        for (const node of diagrams) {
            node.style.maxWidth = "100%"
            node.style.height = "auto"
        }
    }
    for (const frame of document.querySelectorAll("iframe[src],[data-grapher-src]")) {
        try {
            const url = new URL(frame.getAttribute("src") || frame.dataset.grapherSrc)
            if (url.protocol !== "https:" || frame.querySelector("img[src]")) continue
            if (url.hostname === "ourworldindata.org" && url.pathname.startsWith("/grapher/")) {
                url.pathname += ".png"
                url.searchParams.set("imWidth", "1700")
            } else if (url.hostname === "datawrapper.dwcdn.net") {
                url.pathname = url.pathname.replace(/\/?$/, "/full.png")
            } else continue
            if (live) { frame.dataset.inkPlot = ""; continue }
            const img = new Image()
            img.dataset.inkPlot = ""
            img.src = "plate:" + url.href.slice(6)
            frame.replaceWith(img)
        } catch {}
    }
    const drawn = new Set()
    const seen = n => { const r = n.getBoundingClientRect(); return r.width >= 120 && r.height >= 60 && getComputedStyle(n).visibility !== "hidden" }
    // An SVG that shows its overflow often keeps axis labels and legends outside its own box.
    const extent = n => {
        const r = n.getBoundingClientRect(), box = {left:r.left, top:r.top, right:r.right, bottom:r.bottom}
        if (drawn.has(n) && n.matches("svg") && getComputedStyle(n).overflow === "visible") for (const text of n.querySelectorAll("text")) {
            const t = text.getBoundingClientRect()
            if (!t.width || !t.height) continue
            box.left = Math.min(box.left, t.left)
            box.top = Math.min(box.top, t.top)
            box.right = Math.max(box.right, t.right)
            box.bottom = Math.max(box.bottom, t.bottom)
        }
        return box
    }
    if (globalThis.inkPlots) {
        for (const plot of document.querySelectorAll(".js-plotly-plot")) {
            const inner = plot.querySelector(".svg-container")
            if (!inner || !seen(inner)) continue
            const p = plot.getBoundingClientRect(), r = inner.getBoundingClientRect()
            if (r.width > p.width + 1) plot.style.cssText += `;width:${r.width}px;max-width:none`
            if (r.height > p.height + 1) plot.style.height = r.height + "px"
            drawn.add(plot)
        }
        for (const svg of document.querySelectorAll("svg:not([data-ink-own])")) {
            if (diagrams.has(svg) || svg.parentElement.closest("svg, .js-plotly-plot, nav, header, footer, button, a, mjx-container, .MathJax, .MathJax_SVG, .MathJax_Display")) continue
            if (svg.querySelectorAll("path,rect,circle,line,polyline,polygon,ellipse,image,text,use").length >= 3 && seen(svg)) drawn.add(svg)
        }
        for (const node of drawn) {
            const r = extent(node)
            const zoom = Math.min(1, (innerWidth - 16) / (r.right - r.left), (innerHeight - 64) / (r.bottom - r.top))
            if (zoom < 1) node.style.zoom = zoom
            const {left, right} = extent(node)
            const shift = left < 0 ? -left : Math.min(0, innerWidth - right)
            if (shift) node.style.cssText += `;position:relative;left:${shift / zoom}px`
        }
    }
    const all = [...document.querySelectorAll("p, h2, h3, canvas, .drawer_container, .plotly-graph-div, .js-plotly-plot, .tsne-group, img, svg, iframe[data-ink-plot], figure > div[role=group][aria-label]")].filter(n => !n.matches("img,svg") || diagrams.has(n) || drawn.has(n) || n.matches("img[data-ink-plot]"))
    const boxes = []
    const side = svg => {
        const [w, h] = ["width", "height"].map(k => +(svg.getAttribute(k) || "").replace(/px$/, "") || 0)
        const box = svg.viewBox.baseVal
        if (w && h) return Math.max(w, h)
        if (!box?.width || !box.height) return 96
        return w ? Math.max(w, w * box.height / box.width) : h ? Math.max(h, h * box.width / box.height) : Math.max(box.width, box.height)
    }
    for (let [position, node] of all.entries()) {
        if (boxes.length === 128) break
        if (node.matches("p,h2,h3") || node.closest("[hidden], [aria-hidden=true], .cover-shimmer")) continue
        if (node.parentElement.closest(".drawer_container,.plotly-graph-div,.js-plotly-plot,.tsne-group,.demo-data,figure > div[role=group][aria-label]")) continue
        if (node.matches("canvas") && !node.offsetWidth && node.parentElement.querySelector("svg")) node = node.parentElement
        if (node.matches(".tsne-group")) {
            if (!node.querySelector("img") || [...node.querySelectorAll("img")].some(img => !img.naturalWidth)) continue
            node.style.cssText += ";display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px;height:auto"
            for (const cell of node.children) cell.style.cssText += ";display:block;width:100%;height:auto;position:relative"
        }
        if (boxes.some(b => b.node.contains(node) || node.contains(b.node))) continue
        const figure = node.closest("figure")
        if (figure && !diagrams.has(node) && !node.hasAttribute("data-ink-plot") && figure.querySelector("img[src]:not([data-ink-plot])")) continue
        const text = direction => {
            for (let i = position + direction; all[i]; i += direction) {
                if (!all[i].matches("p,h2,h3") || all[i].closest(".tsne-group,.drawer_container,.plotly-graph-div") || node.contains(all[i])) continue
                const t = clean(all[i].textContent)
                if (t.length >= 18) return t.slice(0, 120)
            }
            return ""
        }
        let caption = clean(figure?.querySelector("figcaption")?.textContent || node.getAttribute("aria-label")).slice(0, 240)
        if (node.matches("figure > div[role=group]")) {
            const width = Math.max(node.clientWidth, ...[...node.querySelectorAll("[data-scroll-viewport]")].map(n => n.scrollWidth))
            node.style.width = width + "px"
            node.style.maxWidth = "none"
            node.style.zoom = Math.min(1, (innerWidth - 48) / width, (innerHeight - 64) / node.scrollHeight)
            caption = "Saved still · Tap to zoom"
        }
        // The page's own drawings that the article has too, and so shows by itself. Counted as the importer does.
        const own = [...node.querySelectorAll("svg[data-ink-own]")].filter(s => !s.parentElement.closest("svg") && (s.getAttribute("role") === "img" || side(s) >= 96))
        boxes.push({node, before:text(-1), after:text(1), caption, own:own.some(s => diagrams.has(s)) ? 0 : own.length})
    }
    let chosen = -1
    globalThis.plateAgain = () => {
        const n = boxes[chosen]?.node
        if (!n?.isConnected) return ""
        const r = n.getBoundingClientRect()
        if (r.top < 0 || r.bottom > innerHeight || r.left < 0 || r.right > innerWidth) n.scrollIntoView({block:"center", inline:"center", behavior:"instant"})
        const at = plateAt(chosen)
        return at && JSON.stringify({...JSON.parse(at), whole:reach(n)})
    }
    // A chart with the sliders and buttons that belong to it, which often sit just outside its own box.
    const reach = node => {
        const r = node.getBoundingClientRect(), box = {left:r.left, top:r.top, right:r.right, bottom:r.bottom}
        const prose = [...document.querySelectorAll("p,h1,h2,h3,li")].filter(n => !node.contains(n) && clean(n.textContent).length >= 40).map(n => n.getBoundingClientRect())
        const over = Math.max(r.top - 90, ...prose.filter(p => p.height && p.bottom <= r.top + 4).map(p => p.bottom))
        const under = Math.min(r.bottom + 140, ...prose.filter(p => p.height && p.top >= r.bottom - 4).map(p => p.top))
        for (const n of document.querySelectorAll("input,select,button,[role=slider],[role=button],.slider_container")) {
            const c = n.getBoundingClientRect(), style = getComputedStyle(n)
            if (c.width < 12 || c.height < 6 || style.visibility === "hidden" || style.opacity === "0") continue
            if (c.top < over || c.bottom > under || c.right < r.left || c.left > r.right || c.left < 0 || c.right > innerWidth) continue
            box.left = Math.min(box.left, c.left)
            box.top = Math.min(box.top, c.top - 6)
            box.right = Math.max(box.right, c.right)
            box.bottom = Math.max(box.bottom, c.bottom + 6)
        }
        return {x:box.left, y:box.top, w:box.right - box.left, h:box.bottom - box.top}
    }
    // The still's own place in the page, or the nearest chart beside the same paragraphs.
    globalThis.plateFind = (index, before, after) => {
        const same = i => (before && boxes[i].before === before) + (after && boxes[i].after === after)
        const near = boxes.map((b, i) => i).filter(same)
        chosen = near.sort((a, b) => same(b) - same(a) || Math.abs(a - index) - Math.abs(b - index))[0] ?? -1
        return chosen < 0 ? "" : plateAgain()
    }
    let display
    globalThis.plateAt = i => {
        display?.remove()
        const box = boxes[i]
        if (!box) return "end"
        const {node,before,after,caption,own} = box
        if (node.matches("img") && !node.naturalWidth) return ""
        if (!live) node.scrollIntoView({block:"center", inline:"center", behavior:"instant"})
        let r = extent(node)
        if (diagrams.has(node)) {
            const aspect = node.matches("img") ? node.naturalWidth / node.naturalHeight : node.viewBox.baseVal.width / node.viewBox.baseVal.height
            if (Number.isFinite(aspect) && aspect > 0) {
                const w = Math.min(innerWidth, (innerHeight - 10) * aspect)
                const parent = node.parentElement
                const labels = node.matches("svg") && parent.matches("div") && parent.querySelector("button") && parent.textContent.length < 400
                display = (labels ? parent : node).cloneNode(true)
                if (labels) display.dataset.inkLabels = ""
                const top = Math.max(0, (innerHeight - w / aspect) / 2)
                display.style.cssText = `display:block!important;position:fixed!important;inset:${top}px auto auto 0!important;margin:0!important;width:${w}px!important;height:${w/aspect}px!important;max-width:none!important;z-index:2147483647!important;background:white!important;filter:none!important;animation:none!important;transition:none!important;opacity:1!important`
                document.body.append(display)
                r = display.getBoundingClientRect()
            }
        }
        const x = Math.max(0,r.left)
        const y = Math.max(0,r.top)
        return JSON.stringify({before,after,caption,own,x,y,w:Math.min(innerWidth,r.right)-x,h:Math.min(innerHeight,r.bottom)-y,viewport:innerWidth})
    }
    globalThis.plateHide = i => {
        if (boxes[i]) boxes[i].node.style.cssText += ";visibility:hidden!important"
        return plateAt(i)
    }
    return String(boxes.length)
})()
