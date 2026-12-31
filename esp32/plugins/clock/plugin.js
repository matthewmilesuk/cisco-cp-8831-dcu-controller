// Clock, timer, stopwatch and world clock. The same as plugins/basics/clock, in JavaScript.

let hours = "24"
const now = () => Math.floor(Date.now() / 1000)
const two = n => String(n).padStart(2, "0")

// 3725 becomes 1:02:05
const span = s => s >= 3600 ? `${Math.floor(s / 3600)}:${two(Math.floor(s / 60) % 60)}:${two(s % 60)}` : `${Math.floor(s / 60)}:${two(s % 60)}`

function clock(t, seconds) {
    const end = seconds ? `:${two(t.second)}` : ""
    return hours === "12" ? `${(t.hour + 11) % 12 + 1}:${two(t.minute)}${end} ${t.hour < 12 ? "AM" : "PM"}` : `${two(t.hour)}:${two(t.minute)}${end}`
}

// Timer

let digits = ""         // what has been typed, like a microwave: 130 is 1:30
let left = 0            // seconds left while it is paused
let ends = null         // when it finishes, if it is running
let bell = null
let rang = null         // when it finished

const typed = () => { const all = digits.padStart(6, "0"); return all.slice(0, 2) * 3600 + all.slice(2, 4) * 60 + +all.slice(4) }

function clear() {
    if (bell) cancel(bell)
    if (rang) alert("")
    digits = ""
    left = 0
    ends = bell = rang = null
}

function ring() {
    // Setting the clock can move the end, so look again
    const rest = ends - now()
    if (rest > 0) { bell = after(rest, ring); return }
    ends = bell = null
    const t = time()
    rang = t ? clock(t) : "last"
    alert("Time’s up", { sound: true })
    timer()
}

function timer() {
    if (rang) show("timer", { title: "Timer", big: "Time’s up", lines: rang === "last" ? [] : [`Finished at ${rang}`], keys: ["Clear"] })
    else if (ends) show("timer", { title: "Timer", detail: "Running", big: span(Math.max(ends - now(), 0)), keys: ["Pause", "Clear"] })
    else if (left) show("timer", { title: "Timer", detail: "Paused", big: span(left), keys: ["Carry on", "Clear"] })
    else show("timer", { title: "Timer", detail: "Type a time", big: span(typed()), keys: ["Start", "Clear"] })
}

function timerKey(key) {
    if (rang || key === "soft3") clear()
    else if (key === "soft2" && ends) {
        left = Math.max(ends - now(), 1)
        cancel(bell)
        ends = bell = null
    } else if (key === "soft2") {
        left ||= typed()
        if (!left) return
        ends = now() + left
        bell = after(left, ring)
        left = 0
        digits = ""
    } else if (/^\d$/.test(key) && !ends && !left && digits.length < 6) digits += key
}

// Stopwatch

let started = null, total = 0       // total is what was counted before `started`

function stopwatch() {
    const count = total + (started ? now() - started : 0)
    show("stopwatch", { title: "Stopwatch", big: span(count), keys: started ? ["Stop", "Clear"] : count ? ["Carry on", "Clear"] : ["Start"] })
}

function stopwatchKey(key) {
    if (key === "soft2" && started) { total += now() - started; started = null }
    else if (key === "soft2") started = now()
    else if (key === "soft3") { started = null; total = 0 }
}

// The rest

function world() {
    const lines = settings.cities.split("\n").filter(line => line.trim()).slice(0, 4).map(line => {
        const [name, zone = ""] = line.split("=").map(part => part.trim())
        const t = zone && time(zone)
        return `${t ? `${clock(t)}  ${t.weekday.slice(0, 3)}` : time() ? "unknown time zone" : "waiting for the time"}   ${name}`
    })
    show("world", { title: "World Clock", lines })
}

function face() {
    const t = time()
    if (!t) return show("clock", { title: "Clock", lines: ["Waiting for the time from the internet"] })
    const month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][t.month - 1]
    show("clock", { title: "Clock", detail: `${t.weekday.slice(0, 3)} ${t.day} ${month}`, big: clock(t, true) })
}

const pages = { clock: face, timer, stopwatch, world }
on("refresh", (page, options) => { hours = options.hours; pages[page]() })
on("key", (key, page) => {
    if (page === "timer") timerKey(key)
    if (page === "stopwatch") stopwatchKey(key)
    pages[page]?.()
})
