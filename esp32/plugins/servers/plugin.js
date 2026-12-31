// Shows which servers are up. The same as plugins/optional/servers, in JavaScript.
// A web address is asked for a page, host:port is asked to connect, and a bare host is pinged.

const servers = settings.servers.split("\n").filter(line => line.trim()).slice(0, 9).map(line => {
    // The first = splits it, as web addresses can have their own
    const at = line.indexOf("="), address = line.slice(at + 1).trim()
    return { name: line.slice(0, Math.max(at, 0)).trim() || address, address, state: "plain", why: "", since: "" }
})
let view = null         // the one being looked at, or null for all of them
let checked = "", checking = false, said = ""

function clock() {
    const t = time()
    return t ? `${String(t.hour).padStart(2, "0")}:${String(t.minute).padStart(2, "0")}` : ""
}

// Nothing if it answers, or a few words on what is wrong
async function problem(address) {
    try {
        const web = /^(https?):\/\/(\[[^\]]+\]|[^\/:?#]+)(?::(\d+))?/i.exec(address)
        if (web) {
            try {
                const { status } = await http(address, { timeout: 8 })
                return status >= 500 ? `Answers with error ${status}` : ""
            } catch (e) {
                // Home servers often sign their own certificates. If it takes connections, it is up.
                if (web[1].toLowerCase() === "https" && await connect(web[2], Number(web[3] ?? 443), 4)) return ""
                return e.message
            }
        }
        const port = /^([^:]+|\[.+\]):(\d+)$/.exec(address)
        if (port) return await connect(port[1], Number(port[2]), 4) ? "" : `Port ${port[2]} not answering`
        return await ping(address, 4) ? "" : "No answer to ping"
    } catch (e) { return e.message }
}

async function check(server) {
    let why = await problem(server.address)
    // One missed answer is not news. Ask again before saying so.
    if (why) {
        await new Promise(done => after(2, done))
        why = await problem(server.address)
    }
    const state = why ? "bad" : "ok"
    if (state !== server.state) server.since = `${(time()?.weekday ?? "").slice(0, 3)} ${clock()}`.trim()
    server.state = state
    server.why = why
}

async function checkAll() {
    if (checking || !servers.length) return
    checking = true
    const list = [...servers]
    // Three at a time, as a plugin can have four things going at once
    await Promise.all([1, 2, 3].map(async () => { while (list.length) await check(list.shift()) }))
    checked = clock() || "Checked"
    checking = false
    draw()
    const down = servers.filter(server => server.state === "bad")
    const news = down.length > 1 ? `${down.length} servers down` : down.length ? `${down[0].name} is down` : ""
    if (settings.tell === "true" && news !== said) alert(news)
    said = news
}

function draw() {
    if (!servers.length) return show("all", { title: "Servers", big: "None yet", lines: ["Add them on the website, under Plugins"] })
    if (view) {
        const big = { ok: "Up", bad: "Down", plain: "Checking" }[view.state]
        const since = view.since && `since ${view.since}`
        const why = view.state === "ok" ? since && `Up ${since}` : [view.why, since].filter(Boolean).join(", ")
        return show("all", { title: view.name, detail: checked, big, lines: [why, view.address], keys: ["Check", "All"] })
    }
    const down = servers.filter(server => server.state === "bad").length
    const detail = checking && !checked ? "Checking" : down ? `${down} of ${servers.length} down` : "All up"
    show("all", { title: "Servers", detail, tiles: servers.map(({ name, state }) => ({ text: name, state })), keys: ["Check"] })
}

on("refresh", draw)
on("key", key => {
    if (key === "soft2") { checked = ""; checkAll() }
    if (key === "soft3") view = null
    if (servers[key - 1]) view = servers[key - 1]
    draw()
})

checkAll()
every({ "30 seconds": 30, "5 minutes": 300 }[settings.every] ?? 60, checkAll)
