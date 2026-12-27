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
        figure > [role=group] button[aria-pressed], figure > [role=group] button[class*=play] {visibility:hidden!important}
        figure > [role=group] [data-scroll-viewport] {overflow:visible!important}
        .cover-shimmer canvas {display:none!important}
        html {scroll-behavior:auto!important}
        img[data-ink-plot] {width:100%;height:auto}`
    document.head.append(label)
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
    const all = [...document.querySelectorAll("p, h2, h3, canvas, .drawer_container, .plotly-graph-div, .tsne-group, img[data-ink-plot], figure > div[role=group][aria-label]")]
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
        if (figure && !node.hasAttribute("data-ink-plot") && figure.querySelector("img[src]:not([data-ink-plot])")) continue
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
    globalThis.plateAt = i => {
        const box = boxes[i]
        if (!box) return "end"
        const {node,before,after,caption} = box
        if (node.matches("img") && !node.naturalWidth) return ""
        node.scrollIntoView({block:"center", inline:"center", behavior:"instant"})
        const r = node.getBoundingClientRect()
        const x = Math.max(0,r.left)
        const y = Math.max(0,r.top)
        return JSON.stringify({before,after,caption,x,y,w:Math.min(innerWidth,r.right)-x,h:Math.min(innerHeight,r.bottom)-y,viewport:innerWidth})
    }
    return String(boxes.length)
})()
