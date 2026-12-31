// A remote control for Home Assistant. It only asks for anything while its page is on
// screen or a key is pressed. See README.md for making a token.

const address = (/^https?:\/\//i.test(settings.address.trim()) ? "" : "http://") + settings.address.trim().replace(/\/+$/, "")
const token = settings.token.trim(), player = settings.player.trim()
const items = settings.items.split("\n").filter(line => line.trim()).slice(0, 9).map(line => {
    const at = line.indexOf("=")
    const id = line.slice(at + 1).trim()
    return { id, name: line.slice(0, Math.max(at, 0)).trim() || id, kind: id.split(".")[0] }
})

const TOGGLES = ["light", "switch", "fan", "input_boolean"]
const BUTTONS = ["scene", "script"]
const ON = /^(on|playing|buffering|open|opening|closing|unlocked|unlocking|home|arm.*|pending|cleaning|mowing)$/
const BAD = ["jammed", "triggered"]
const KEYS = { "*": "star", "#": "hash" }

let trouble = null      // [what is wrong, more, more] when nothing can be shown
let refused = false     // stop asking after one refusal, as Home Assistant can block an address that keeps failing
let known = false       // the token has worked
let view = null         // the item being looked at, or null for all of them
let note = "", noteEnds // how the last key went
let looking = false

class Said extends Error {}         // it answered, but with an error
class Refused extends Said {}

let free = 4                        // a plugin can ask for four things at once, so the rest wait
const line = []

async function ask(path, body) {
    if (free) free--
    else await new Promise(go => line.push(go))
    try {
        if (refused) throw new Refused()
        const reply = await http(`${address}/api/${path}`, {
            method: body ? "POST" : "GET",
            headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
            body: body && JSON.stringify(body)
        })
        if (reply.status === 401 || reply.status === 403) throw new Refused()
        known = true
        return reply
    } finally {
        if (line.length) line.shift()()
        else free++
    }
}

const act = async (kind, action, id, more) => {
    const reply = await ask(`services/${kind}/${action}`, { entity_id: id, ...more })
    if (reply.status !== 200) throw new Said(`error ${reply.status}`)
    return reply
}

function fail(e) {
    if (e instanceof Refused) {
        refused = true
        trouble = known ? ["Not allowed", "Its user can't do that, or the token", "was deleted in Home Assistant."] : ["Wrong token", "Make a new one in Home Assistant,", "then put it in the settings."]
    } else trouble = [e instanceof Said ? "It has a problem" : "Can't reach it", address, e.message]
}

// States

async function look(item) {
    const reply = await ask(`states/${item.id}`)
    if (reply.status === 404) item.now = { state: "missing", attributes: {} }
    else if (reply.status === 200) item.now = reply.json()
    else throw new Said(`It answered with error ${reply.status}`)
}

async function lookAll() {
    if (looking || refused) return
    looking = true
    try {
        const list = view ? [view] : [...items]
        await look(list.shift())        // one alone first, so a wrong token is only refused once
        await Promise.all([1, 2].map(async () => { while (list.length) await look(list.shift()) }))
        trouble = null
    } catch (e) { fail(e) }
    looking = false
}

const isOut = item => !item.now || ["missing", "unavailable"].includes(item.now.state)

const words = text => { const said = String(text).replaceAll("_", " "); return said.charAt(0).toUpperCase() + said.slice(1) }

function value({ kind, now: { state, attributes } }, places = 2) {
    if (state === "missing") return "Not found"
    const unit = attributes.unit_of_measurement
    if (kind === "climate" && attributes.current_temperature != null) return `${attributes.current_temperature}°`
    if (state === "" || isNaN(state)) return words(state)
    return `${Number(Number(state).toFixed(places))}${unit ? (unit[0] === "°" || unit === "%" ? "" : " ") + unit : ""}`
}

function tile(item) {
    const { state, attributes: has } = item.now ?? {}
    if (state === "missing" || BAD.includes(state)) return { text: item.name, state: "bad" }
    if (state === "unavailable") return { text: `? ${item.name}` }
    // A reading goes first and is kept short, as a long name is what gets cut
    const text = state && ["sensor", "climate"].includes(item.kind) ? `${value(item, 1).replace(/°[CF]$/, "°")} ${item.name}` : item.name
    const on = item.kind === "climate" ? (has?.hvac_action ? /ing$/.test(has.hvac_action) : state && state !== "off") : item.kind !== "sensor" && ON.test(state)
    return { text, state: on ? "on" : "plain" }
}

function ago(when) {
    const minutes = Math.floor((Date.now() - Date.parse(when)) / 60000)
    if (!time() || !(minutes >= 0)) return ""       // no clock yet
    const [n, unit] = minutes < 60 ? [minutes, "minute"] : minutes < 2880 ? [Math.floor(minutes / 60), "hour"] : [Math.floor(minutes / 1440), "day"]
    return n ? `Changed ${n} ${unit}${n === 1 ? "" : "s"} ago` : "Changed just now"
}

function details(item) {
    if (item.now.state === "missing") return ["Home Assistant has nothing called", item.id]
    const { state, attributes: has } = item.now
    const lines = []
    if (item.kind === "climate") {
        const target = has.temperature ?? (has.target_temp_low != null ? `${has.target_temp_low} to ${has.target_temp_high}` : null)
        if (target != null) lines.push(`Set to ${target}°`)
        lines.push(has.hvac_action ? `${words(state)}, ${words(has.hvac_action).toLowerCase()}` : words(state))
    }
    return [...lines, ago(item.now.last_changed)].filter(Boolean)
}

// The page

function draw() {
    const page = { title: "House", detail: note }
    if (!settings.address.trim() || !token) Object.assign(page, { big: "Not set up yet", lines: ["It needs an address and a token,", "in its settings"] })
    else if (!items.length) Object.assign(page, { big: "Nothing yet", lines: ["Add things to show in its settings"] })
    else if (trouble) Object.assign(page, { big: trouble[0], lines: trouble.slice(1), keys: ["Try again"] })
    else if (view) Object.assign(page, { title: view.name, big: view.now ? value(view) : "Looking", lines: view.now ? details(view) : [], keys: ["All"] })
    else page.tiles = items.map(tile)
    show("house", page)
}

async function update() {
    if (address && token && items.length) await lookAll()
    draw()
}

async function press(item) {
    if (!item.now) return
    const has = item.now.attributes.supported_features ?? 0
    let kind = item.kind, action
    if (TOGGLES.includes(kind)) action = "toggle"
    else if (BUTTONS.includes(kind)) action = "turn_on"
    // Pause what is playing. Otherwise turn it on or off, if it can be (128 and 256).
    else if (kind === "media_player") action = ["playing", "paused"].includes(item.now.state) || !(has & 384) ? "media_play_pause" : "toggle"
    if (!action || isOut(item)) {
        view = item
        return
    }
    if (noteEnds) cancel(noteEnds)
    note = `${item.name}…`
    draw()
    try {
        const changed = (await act(kind, action, item.id)).json()
        item.now = (Array.isArray(changed) && changed.find(one => one.entity_id === item.id)) || item.now
        note = BUTTONS.includes(kind) ? `${item.name}: done` : ""
        after(1, update)        // some things take a moment to say how they are
    } catch (e) {
        if (e instanceof Refused) fail(e)
        else note = `${item.name}: ${e.message}`
    }
    noteEnds = after(4, () => { note = "" })
}

on("refresh", update)

on("key", async (key, page) => {
    if (["volumeUp", "volumeDown", "mute"].includes(key) && (page === null || player)) return sound(key)
    if (refused && key !== "soft2") return
    if (key === "soft2") {
        if (trouble) refused = false
        view = trouble = null
        if (items.length) await update()
    } else if (items[key - 1] && !view && !trouble) await press(items[key - 1])
    draw()
    if (!trouble) await tell(key)
})

// Tell automations. Home Assistant only takes events from an administrator, so usually a script passes them on.

let hasScript = null, quiet = settings.keys === "No"

async function tell(key) {
    if (quiet || !known) return
    const named = { key: KEYS[key] ?? (/^\d$/.test(key) ? `number${key}` : key) }
    try {
        if (settings.keys.startsWith("Directly")) {
            await ask("events/softkey_key", named)
        } else {
            hasScript ??= (await ask("states/script.softkey_key")).status === 200
            if (hasScript) await act("script", "turn_on", "script.softkey_key", { variables: named })
        }
    } catch (e) {
        quiet = e instanceof Refused
        log(quiet ? "Home Assistant would not take a key. Sending them directly needs an administrator's token. Not trying again until restarted." : `Could not tell Home Assistant about a key: ${e.message}`)
    }
}

// The volume keys. They work from any page, so the level is an alert, which goes again by itself.

const speaker = { id: player, level: 0, muted: false, at: null }     // at is when we last knew
let turns = [], turning = false, clear

function flash(text) {
    alert(text)
    if (clear) cancel(clear)
    clear = after(2, () => alert(""))
}

async function sound(key) {
    if (!player || !token || !settings.address.trim() || refused) return
    if (turns.length < 20) turns.push(key)
    if (turning) return         // the one that is running will take it
    turning = true
    try {
        while (turns.length) await turn(turns.splice(0))
    } catch (e) {
        turns = []
        if (e instanceof Refused) fail(e)
        flash(e instanceof Said ? "Home Assistant said no" : "Can't reach Home Assistant")
    }
    turning = false
}

// Several quick presses become one change
async function turn(keys) {
    if (speaker.at === null || Math.abs(Date.now() - speaker.at) > 5000) {
        await look(speaker)
        const { state, attributes: has } = speaker.now
        if (state === "missing") return flash(`No ${player}`)
        if (has.volume_level == null) return flash(`Speaker is ${words(state).toLowerCase()}`)
        speaker.level = Math.round(has.volume_level * 100)
        speaker.muted = has.is_volume_muted === true
    }
    const { level, muted } = speaker
    for (const key of keys) {
        if (key === "mute") speaker.muted = !speaker.muted
        else speaker.level = Math.min(Math.max(speaker.level + (key === "volumeUp" ? 5 : -5), 0), 100)
    }
    flash(speaker.muted ? "Muted" : `Volume ${speaker.level}%`)
    speaker.at = null            // if a change fails, look again next time
    if (speaker.level !== level) await act("media_player", "volume_set", player, { volume_level: speaker.level / 100 })
    if (speaker.muted !== muted) await act("media_player", "volume_mute", player, { is_volume_muted: speaker.muted })
    speaker.at = Date.now()
}
