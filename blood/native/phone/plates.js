(() => {
    const clean = s => (s || "").replace(/\s+/g, " ").trim()
    const label = document.createElement("style")
    label.textContent = `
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
            const img = new Image()
            img.dataset.inkPlot = ""
            img.src = "plate:" + url.href.slice(6)
            frame.replaceWith(img)
        } catch {}
    }
    const all = [...document.querySelectorAll("p, h2, h3, canvas, .drawer_container, .plotly-graph-div, .tsne-group, img, svg, figure > div[role=group][aria-label]")].filter(n => !n.matches("img,svg") || diagrams.has(n) || n.matches("img[data-ink-plot]"))
    const boxes = []
    for (let [position, node] of all.entries()) {
        if (boxes.length === 128) break
        if (node.matches("p,h2,h3") || node.closest("[hidden], [aria-hidden=true], .cover-shimmer")) continue
        if (node.parentElement.closest(".drawer_container,.plotly-graph-div,.tsne-group,.demo-data,figure > div[role=group][aria-label]")) continue
        if (node.matches("canvas") && !node.offsetWidth && node.parentElement.querySelector("svg")) node = node.parentElement
        if (node.matches(".tsne-group")) {
            if (!node.querySelector("img") || [...node.querySelectorAll("img")].some(img => !img.naturalWidth)) continue
            node.style.cssText += ";display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px;height:auto"
            for (const cell of node.children) cell.style.cssText += ";display:block;width:100%;height:auto;position:relative"
        }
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
        boxes.push({node, before:text(-1), after:text(1), caption})
    }
    let display
    globalThis.plateAt = i => {
        display?.remove()
        const box = boxes[i]
        if (!box) return "end"
        const {node,before,after,caption} = box
        if (node.matches("img") && !node.naturalWidth) return ""
        node.scrollIntoView({block:"center", inline:"center", behavior:"instant"})
        let r = node.getBoundingClientRect()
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
        return JSON.stringify({before,after,caption,x,y,w:Math.min(innerWidth,r.right)-x,h:Math.min(innerHeight,r.bottom)-y,viewport:innerWidth})
    }
    return String(boxes.length)
})()
