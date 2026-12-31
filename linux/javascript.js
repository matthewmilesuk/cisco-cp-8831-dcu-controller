// Runs a JavaScript plugin, so the same one works here, on a Mac and on an ESP32.
//
//     node [options in plugins.py] javascript.js PLUGIN_FOLDER
//
// To Softkey this looks like any other plugin: it swaps lines of JSON, as in
// plugins/README.md. The script itself gets a bare engine with only the globals below.
// Every time any of it runs, that is through enter(), which is how it is held to 2 seconds.
//
// Node's own notes say its vm module is not proof against hostile code. This keeps honest
// plugins to what they said they would use. The service's own limits are the real wall.
'use strict'
const { spawn } = require('node:child_process')
const fs = require('node:fs')
const net = require('node:net')
const path = require('node:path')
const readline = require('node:readline')
const vm = require('node:vm')

const MEMORY = 1024 * 1024, RUN = 2000, SCRIPT = 64 * 1024, REPLY = 256 * 1024, AT_ONCE = 4
const STORE_VALUE = 4000, STORE_KEYS = 32, REDIRECTS = 5

const send = message => fs.writeSync(1, JSON.stringify(message) + '\n')
const say = text => send({ type: 'log', text })
function end(why) {
    if (why) try { say(why) } catch {}
    process.exit(why ? 1 : 0)
}

// Inside the script's engine. `host` takes and gives only text, so nothing of Node's leaks in.
function inside() {
    const host = globalThis.host
    delete globalThis.host
    // Not in the engine on the ESP32, or a way round the limits
    for (const name of ['Atomics', 'FinalizationRegistry', 'Intl', 'SharedArrayBuffer', 'WeakRef', 'WebAssembly', 'console']) delete globalThis[name]
    // ES2023, for Debian 12's older Node
    const add = (name, value) => { if (!Array.prototype[name]) Object.defineProperty(Array.prototype, name, { value, writable: true, configurable: true }) }
    add('toReversed', function () { return [...this].reverse() })
    add('toSorted', function (by) { return [...this].sort(by) })
    add('toSpliced', function (...all) { const copy = [...this]; copy.splice(...all); return copy })
    add('with', function (at, value) { const copy = [...this]; copy[at < 0 ? at + copy.length : at] = value; return copy })

    const { parse, stringify } = JSON
    const handlers = {}, timers = new Map(), waiting = new Map()
    let last = 0
    const ask = (what, ...values) => {
        const answer = parse(host(stringify([what, ...values])))
        if (answer.error) throw new Error(answer.error)
        return answer.value
    }
    const failed = e => ask('log', String(e?.stack ?? e))
    const run = (fn, ...values) => { if (fn) try { Promise.resolve(fn(...values)).catch(failed) } catch (e) { failed(e) } }
    const later = (...values) => new Promise((yes, no) => { waiting.set(++last, { yes, no }); ask(...values, last) })
    const timer = (seconds, fn, again) => { timers.set(++last, { fn, again }); ask('timer', Number(seconds) || 0, again, last); return last }

    const globals = {
        show: (page, content) => ask('show', String(page), content ?? {}),
        alert: (text, options) => ask('alert', String(text ?? ''), options?.sound === true),
        home: () => ask('home'),
        log: text => ask('log', String(text)),
        on: (name, fn) => { handlers[name] = fn },
        http: async (url, options = {}) => {
            const { method, headers, body, timeout } = options
            const reply = await later('http', String(url), { method, headers, body: body == null ? undefined : String(body), timeout })
            return { ...reply, json: () => parse(reply.text) }
        },
        connect: async (name, port, seconds) => later('connect', String(name), Number(port), Number(seconds) || 5),
        ping: async (name, seconds) => later('ping', String(name), Number(seconds) || 5),
        every: (seconds, fn) => timer(seconds, fn, true),
        after: (seconds, fn) => timer(seconds, fn, false),
        cancel: id => { if (timers.delete(id)) ask('cancel', id) },
        time: zone => ask('time', zone == null ? undefined : String(zone)),
        store: Object.freeze({ get: key => ask('get', String(key)), set: (key, value) => ask('set', String(key), String(value)) })
    }
    for (const name in globals) Object.defineProperty(globalThis, name, { value: globals[name], writable: true, configurable: true })

    const events = {
        settings: values => { globalThis.settings = Object.freeze(values) },
        refresh: (page, hours) => run(handlers.refresh, page, { hours }),
        key: (key, page, confirmed) => run(handlers.key, key, page, { confirmed }),
        stop: () => run(handlers.stop),
        timer: id => {
            const { fn, again } = timers.get(id) ?? {}
            if (!again) timers.delete(id)
            run(fn)
        },
        reply: (id, value, error) => {
            const { yes, no } = waiting.get(id)
            waiting.delete(id)
            if (error) no(new Error(error)); else yes(value)
        }
    }
    Object.defineProperty(globalThis, '__softkey', { value: text => { const [name, ...values] = parse(text); events[name](...values) } })
}

const folder = path.resolve(process.argv[2] ?? '.')
const manifest = JSON.parse(fs.readFileSync(path.join(folder, 'plugin.json'), 'utf8'))
const file = path.join(folder, path.basename(manifest.script))
const script = fs.readFileSync(file, 'utf8')
if (Buffer.byteLength(script) > SCRIPT) end(`${manifest.script} is over 64 KB`)
// It would reach Node's own modules. Nothing can hide the word, as making code from text is off too.
if (/\bimport\b/.test(script)) end(`${manifest.script} uses the word import, which is not allowed. A plugin is one file.`)

const globals = Object.create(null)
const engine = vm.createContext(globals, { codeGeneration: { strings: false, wasm: false }, microtaskMode: 'afterEvaluate' })
globals.host = text => {
    try {
        const [what, ...values] = JSON.parse(text)
        return JSON.stringify({ value: actions[what](...values) })
    } catch (e) {
        return JSON.stringify({ error: e.message })
    }
}
vm.runInContext(`(${inside})()`, engine)

// Asks for the script's own engine, not all of Node. It takes a few milliseconds, so only when there is more than there was.
const used = () => { const { heapUsed, external } = process.memoryUsage(); return heapUsed + external }
let measuring = false, last = 0
async function weigh() {
    if (measuring || used() < last + MEMORY / 4) return
    measuring = true
    const { other } = await vm.measureMemory({ mode: 'detailed', execution: 'eager' })
    if (other.some(one => one.jsMemoryEstimate > MEMORY)) end('Stopped: it used more than 1 MB of memory')
    last = used()
    measuring = false
}

function enter(code, filename) {
    try {
        vm.runInContext(code, engine, { timeout: RUN, filename })
    } catch (e) {
        end(e?.code === 'ERR_SCRIPT_EXECUTION_TIMEOUT' ? 'Stopped: it ran for 2 seconds without a break' : `Stopped: ${e?.stack ?? e}`)
    }
    weigh()
}
const tell = (...event) => enter(`__softkey(${JSON.stringify(JSON.stringify(event))})`)

// Where it may go

let settings = {}
const plain = host => host.toLowerCase().replace(/^\[|\]$/g, '').replace(/\.$/, '')
function hostIn(text) {
    try { return plain(new URL(/^[a-z]+:\/\//i.test(text) ? text : `http://${net.isIPv6(text) ? `[${text}]` : text}`).hostname) } catch { return '' }
}
function check(host) {
    const allowed = (manifest.hosts ?? []).map(one => hostIn(one.startsWith('setting:') ? settings[one.slice(8)] ?? '' : one))
    if (!host || !allowed.includes(plain(host))) throw new Error(`${host || 'That address'} is not one of this plugin's hosts`)
}

const WORDS = { ENOTFOUND: 'Name not found', EAI_AGAIN: 'Name not found', ECONNREFUSED: 'Refused the connection', EHOSTUNREACH: 'No way to reach it', ENETUNREACH: 'No way to reach it' }
function words(e) {
    if (e.name === 'TimeoutError') return 'No answer in time'
    const code = e.cause?.code ?? ''
    return WORDS[code] ?? (/CERT|SIGNED|ISSUER/.test(code) ? 'Its certificate is not trusted here' : e.cause?.message || e.message)
}

async function http(address, { method = 'GET', headers = {}, body, timeout = 10 }) {
    let url = new URL(address)
    const signal = AbortSignal.timeout(Math.min(Math.max(Number(timeout) || 10, 1), 60) * 1000)
    headers = new Headers(headers)
    for (let hops = 0; ; hops++) {
        if (!/^https?:$/.test(url.protocol)) throw new Error('Only http and https addresses work')
        check(url.hostname)
        const reply = await fetch(url, { method, headers, body, signal, redirect: 'manual' })
        const to = [301, 302, 303, 307, 308].includes(reply.status) && reply.headers.get('location')
        if (to) {
            await reply.body?.cancel()
            if (hops === REDIRECTS) throw new Error('Sent round in circles')
            const next = new URL(to, url)
            // A key is only for the place it was meant for
            if (next.origin !== url.origin) for (const name of ['authorization', 'cookie', 'x-api-key']) headers.delete(name)
            if (reply.status === 303 || (reply.status < 303 && method === 'POST')) {
                method = 'GET'
                body = undefined
                headers.delete('content-type')
            }
            url = next
            continue
        }
        const parts = []
        let size = 0
        for await (const part of reply.body ?? []) {
            if ((size += part.length) > REPLY) end(`Stopped: ${url.host} sent more than 256 KB`)
            parts.push(part)
        }
        return { status: reply.status, headers: Object.fromEntries(reply.headers), text: Buffer.concat(parts).toString() }
    }
}

const connect = (host, port, seconds) => new Promise(done => {
    check(host)
    const socket = net.connect({ host, port })
    const finish = answer => { clearTimeout(limit); socket.destroy(); done(answer) }
    const limit = setTimeout(finish, seconds * 1000, false)
    socket.on('connect', () => finish(true)).on('error', () => finish(false))
})

const ping = (host, seconds) => new Promise(done => {
    check(host)
    spawn('ping', ['-c', '1', '-W', String(Math.ceil(seconds)), '--', host], { stdio: 'ignore' }).on('error', () => done(false)).on('exit', code => done(code === 0))
})

let busy = 0
function start(work, id) {
    if (++busy > AT_ONCE) end(`Stopped: it asked for more than ${AT_ONCE} things at once`)
    work().then(value => { busy--; tell('reply', id, value) }, e => { busy--; tell('reply', id, null, words(e)) })
}

// Small values kept across restarts

const kept = path.join(process.env.STATE_DIRECTORY || process.env.XDG_STATE_HOME || path.join(process.env.HOME || '/', '.local/state/softkey'), `${path.basename(manifest.id)}.json`)
let store = {}
try { store = JSON.parse(fs.readFileSync(kept, 'utf8')) } catch {}
store = Object.assign(Object.create(null), store)

function time(zone) {
    let parts
    try {
        parts = new Intl.DateTimeFormat('en-GB', { timeZone: zone ?? undefined, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', weekday: 'long', hour: 'numeric', minute: 'numeric', second: 'numeric' }).formatToParts()
    } catch { return null }
    const { weekday, ...numbers } = Object.fromEntries(parts.filter(part => part.type !== 'literal').map(part => [part.type, part.value]))
    const { year, month, day, hour, minute, second } = Object.fromEntries(Object.entries(numbers).map(([name, value]) => [name, Number(value)]))
    const date = [year, ...[month, day].map(n => String(n).padStart(2, '0'))].join('-')
    return { hour, minute, second, day, date, month, year, weekday }
}

const clocks = new Map()
const actions = {
    show: (page, content) => send({ type: 'page', page, content }),
    alert: (text, sound) => send({ type: 'alert', text, sound }),
    home: () => send({ type: 'home' }),
    log: say,
    http: (url, options, id) => start(() => http(url, options), id),
    connect: (host, port, seconds, id) => start(() => connect(host, port, seconds), id),
    ping: (host, seconds, id) => start(() => ping(host, seconds), id),
    timer: (seconds, again, id) => {
        const wait = Math.max(seconds, 0.05) * 1000
        clocks.set(id, again ? setInterval(tell, wait, 'timer', id) : setTimeout(() => { clocks.delete(id); tell('timer', id) }, wait))
    },
    cancel: id => { clearTimeout(clocks.get(id)); clocks.delete(id) },
    time,
    get: key => store[key] ?? null,
    set: (key, value) => {
        if (value.length > STORE_VALUE) throw new Error('store is only for small values')
        if (!(key in store) && Object.keys(store).length >= STORE_KEYS) throw new Error('store is full')
        store[key] = value
        fs.mkdirSync(path.dirname(kept), { recursive: true, mode: 0o700 })
        fs.writeFileSync(`${kept}.new`, JSON.stringify(store), { mode: 0o600 })
        fs.renameSync(`${kept}.new`, kept)
    }
}

process.on('unhandledRejection', () => say('Something it was waiting for failed, and it did not say what to do about it'))
process.on('uncaughtException', e => end(e.code === 'EPIPE' ? '' : `Stopped: ${e.stack}`))

readline.createInterface({ input: process.stdin }).on('line', line => {
    const message = JSON.parse(line)
    if (message.type === 'start') {
        settings = message.settings
        tell('settings', settings)
        enter(script, file)
    } else if (message.type === 'refresh') tell('refresh', message.page, message.hours)
    else if (message.type === 'key') tell('key', message.key, message.page ?? null, message.confirmed === true)
    else if (message.type === 'stop') { tell('stop'); end() }
}).on('close', () => end())
