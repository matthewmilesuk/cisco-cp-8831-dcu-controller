'use strict'

// Making parts of the page. Text is always put in as text, so nothing from a plugin or a network name can become anything else.

function h(tag, given = {}, ...inside) {
    const one = document.createElement(tag)
    for (const [name, value] of Object.entries(given)) {
        if (name.startsWith('on')) one.addEventListener(name.slice(2), value)
        else if (name in one && name !== 'list') one[name] = value
        else if (value !== undefined && value !== null && value !== false) one.setAttribute(name, value)
    }
    one.append(...inside.flat(Infinity).filter(part => part !== null && part !== undefined && part !== false))
    return one
}

const DRAWINGS = {
    pages: 'M4 9h16v11H4zM6 6h12M8 3h8', plugins: 'M9 4a2 2 0 0 1 4 0v2h5v5h-2a2 2 0 0 0 0 4h2v5h-5v-2a2 2 0 0 0-4 0v2H4v-5h2a2 2 0 0 0 0-4H4V6h5z',
    settings: 'M4 7h9M17 7h3M4 17h3M11 17h9M15 4.8a2.2 2.2 0 1 0 .01 0M9 14.8a2.2 2.2 0 1 0 .01 0', clock: 'M12 3a9 9 0 1 0 .01 0M12 7v5l3.5 2',
    house: 'M4 11l8-7 8 7M6 9.5V20h12V9.5M10 20v-6h4v6', server: 'M4 4h16v6H4zM4 14h16v6H4zM8 7h.01M8 17h.01', music: 'M9 18V5l10-2v13M9 18a2.5 2.5 0 1 1-.01-1M19 16a2.5 2.5 0 1 1-.01-1',
    star: 'M12 3.5l2.6 5.4 5.9.8-4.3 4.1 1 5.9-5.2-2.8-5.2 2.8 1-5.9L3.500 9.700l5.900-.8z', cloud: 'M7 18a4 4 0 0 1 0-8 5 5 0 0 1 9.600-1.300A4.500 4.500 0 0 1 17 18z', bell: 'M6 16V11a6 6 0 0 1 12 0v5l1.500 2h-15zM10 21h4',
    go: 'M9 5l7 7-7 7', back: 'M15 5l-7 7 7 7', plus: 'M12 5v14M5 12h14', up: 'M6 15l6-6 6 6', down: 'M6 9l6 6 6-6', dot: 'M12 9.500a2.500 2.500 0 1 0 .01 0',
    mute: 'M9 5a3 3 0 0 1 6 0v6M9 9v3a3 3 0 0 0 4.500 2.600M6 11a6 6 0 0 0 9.500 4.900M18 11a6 6 0 0 1-.5 2.400M12 17v4M4 3l16 18', call: 'M6 3h3l2 5-2.500 1.500a12 12 0 0 0 6 6L16 13l5 2v3a3 3 0 0 1-3 3A15 15 0 0 1 3 6a3 3 0 0 1 3-3z',
    info: 'M12 3a9 9 0 1 0 .01 0M12 11v5M12 8h.01', wifi: 'M3 9.500a13 13 0 0 1 18 0M6.500 13a8 8 0 0 1 11 0M10 16.500a3 3 0 0 1 4 0M12 19.500h.01', lock: 'M6 11h12v9H6zM8.500 11V8a3.500 3.500 0 0 1 7 0v3', cable: 'M8 3h8v7H8zM12 10v4a3 3 0 0 0 3 3h0a3 3 0 0 1 3 3v1M10.500 6h3'
}

function icon(name, label) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), path = document.createElementNS(svg.namespaceURI, 'path')
    svg.setAttribute('viewBox', '0 0 24 24')
    if (label) { svg.setAttribute('role', 'img'); svg.setAttribute('aria-label', label) } else svg.setAttribute('aria-hidden', 'true')
    path.setAttribute('d', DRAWINGS[name] ?? DRAWINGS.plugins)
    svg.append(path)
    return svg
}

// Plugins name one of Apple's symbols. These are the nearest of ours.
const symbol = name => icon([['clock', 'clock'], ['timer', 'clock'], ['house', 'house'], ['server', 'server'], ['music', 'music'], ['star', 'star'], ['cloud', 'cloud'], ['bell', 'bell'], ['wifi', 'wifi'], ['lock', 'lock']]
    .find(([start]) => name.startsWith(start))?.[1] ?? 'plugins')

let toasting
function toast(text, wrong) {
    document.querySelector('.toast')?.remove()
    clearTimeout(toasting)
    document.body.append(h('div', { className: wrong ? 'toast wrong' : 'toast', role: wrong ? 'alert' : 'status' }, text))
    toasting = setTimeout(() => document.querySelector('.toast')?.remove(), wrong ? 6000 : 2200)
}

// Asking the board

class Problem extends Error { constructor(text, status) { super(text); this.status = status } }

async function ask(path, body, more = {}) {
    let reply
    try {
        reply = await fetch(path, body === undefined ? { cache: 'no-store' } : {
            method: 'POST', body: body instanceof Blob ? body : JSON.stringify(body),
            headers: { 'X-Softkey': '1', 'Content-Type': body instanceof Blob ? 'application/zip' : 'application/json' }, ...more
        })
    } catch { throw new Problem('Softkey isn’t answering. Check that it’s on and you’re on the same network.', 0) }
    if (reply.headers.get('Content-Type') === 'application/octet-stream' && reply.ok) return reply
    const answer = await reply.json().catch(() => ({}))
    if (reply.status === 401 && state?.in) { state.in = false; start() }
    if (!reply.ok) throw new Problem(answer.problem ?? 'That didn’t work.', reply.status)
    return answer
}

/// Do something, then say how it went
async function act(work, said = 'Saved') {
    try {
        const answer = await work()
        await load()
        if (said) toast(said)
        return answer ?? true
    } catch (e) { toast(e.message, true); return null }
}

let state, all, view = 'pages', chosen = null
const load = async () => { all = await ask('/api/all') }
const app = document.getElementById('app')

async function start() {
    clearTimeout(watching)
    try { state = await ask('/api/state') } catch (e) {
        app.replaceChildren(h('p', { className: 'wait' }, e.message))
        return setTimeout(start, 3000)
    }
    document.title = state.name
    if (state.overHotspot) return wifiGate()
    if (state.needsPassword) return firstTime()
    if (!state.in) return logIn()
    await load()
    draw()
}

// Coming in

const logo = () => { const image = h('img', { className: 'logo', alt: '' }); image.src = document.querySelector('link[rel=icon]').href; return image }
const field = (label, input, hint) => h('div', { className: 'stack' }, h('label', { htmlFor: input.id ||= `f${++fields}` }, label), input, hint && h('small', {}, hint))
let fields = 0

function gate(title, text, ...inside) { app.replaceChildren(h('div', { className: 'gate' }, logo(), h('div', {}, h('h1', {}, title), h('p', { className: 'quiet' }, text)), ...inside)) }

const plainly = () => h('p', { className: 'tell' }, icon('info'), h('span', {}, 'This page is plain http, so someone else on your network could watch what you type. Use a password you don’t use anywhere else, and never open this page to the internet.'))

function firstTime() {
    const show = h('button', { className: 'button main', onclick: async () => {
        show.disabled = true
        try { await ask('/api/setup/code', {}); form.hidden = false; show.hidden = true; code.focus() } catch (e) { toast(e.message, true); show.disabled = false }
    } }, 'Show the code')
    const code = h('input', { className: 'code', inputMode: 'numeric', autocomplete: 'one-time-code', maxLength: 7, required: true })
    const password = h('input', { type: 'password', autocomplete: 'new-password', minLength: 8, maxLength: 200, required: true })
    const form = h('form', { hidden: true, onsubmit: async event => {
        event.preventDefault()
        go.disabled = true
        try {
            await ask('/api/setup', { code: code.value.replace(/\D/g, ''), password: password.value, zone: Intl.DateTimeFormat().resolvedOptions().timeZone })
            start()
        } catch (e) {
            toast(e.message, true)
            go.disabled = false
            if (e.status === 410 || e.status === 429) { form.hidden = true; show.hidden = show.disabled = false }
        }
    } }, h('div', { className: 'group' }, field('Code on the dial pad’s screen', code), field('A new password', password, 'At least 8 letters or numbers')))
    const go = h('button', { className: 'button main' }, 'Set password')
    form.append(go)
    gate('Welcome to Softkey', 'First, set a password for this website. A code on the dial pad’s screen shows that it’s you who has it.', state.pad ? null : h('p', { className: 'tell' }, icon('cable'), h('span', {}, 'The dial pad isn’t plugged in, so there’s nowhere to show the code yet.')), show, form, plainly())
}

function logIn() {
    const password = h('input', { type: 'password', autocomplete: 'current-password', required: true })
    const go = h('button', { className: 'button main' }, 'Log in')
    const form = h('form', { onsubmit: async event => {
        event.preventDefault()
        go.disabled = true
        try { await ask('/api/login', { password: password.value }); start() } catch (e) { toast(e.message, true); go.disabled = false; password.select() }
    } }, h('div', { className: 'group' }, field('Password', password)), go)
    gate(state.name, 'Log in to change what it shows.', form, h('small', {}, 'Forgotten it? On the dial pad, press More, then About, then Password.'))
    password.focus()
}

// Wi-Fi

const lock = shown => { const one = icon('lock', shown && 'Needs a password'); one.classList.add('go'); one.style.visibility = shown ? '' : 'hidden'; return one }
const strength = n => ['Weak', 'Fair', 'Good', 'Strong'][n]

/// A list of networks that keeps itself up to date. `joined` is called once it is on one.
function wifiList(joined) {
    const box = h('div', { className: 'group' }), told = h('p', { className: 'note' })
    let open = null, last = '', waiting = false, stopped = false
    const join = async (name, password) => {
        try { await ask('/api/wifi/join', { name, password }); waiting = true; open = null; last = ''; look() } catch (e) { toast(e.message, true) }
    }
    const asking = place => {
        const password = h('input', { type: 'password', autocomplete: 'off', maxLength: 63 }), name = h('input', { maxLength: 32, autocapitalize: 'off', value: place.name })
        const form = h('form', { className: 'stack', onsubmit: event => { event.preventDefault(); join(place.other ? name.value : place.name, password.value) } },
            place.other && [h('label', {}, 'Network name', name)], (place.locked || place.other) && [h('label', {}, place.other ? 'Password, if it has one' : 'Password', password)],
            h('div', { className: 'buttons' }, h('button', { className: 'button main' }, 'Join'), h('button', { className: 'button', type: 'button', onclick: () => { open = null; last = ''; look() } }, 'Cancel')))
        setTimeout(() => (place.other ? name : password).focus())
        return form
    }
    const draw = now => {
        const key = JSON.stringify([now.places, now.trying, now.wifi, now.kind, open])
        if (key === last) return
        last = key
        if (now.trying) return box.replaceChildren(h('p', { className: 'row' }, 'Joining…'))
        const places = [...now.places, { name: 'Another network…', other: true }]
        box.replaceChildren(...places.flatMap(place => {
            const mine = place.name === now.wifi && now.kind === 'wifi', id = place.other ? '' : place.name
            const row = h('button', { className: 'row', type: 'button', onclick: () => { open = open === id ? null : id; last = ''; draw(now) } },
                icon(place.other ? 'plus' : 'wifi'), h('span', { className: 'grow' }, place.name, mine && h('small', { className: 'good' }, 'Connected')),
                !place.other && h('span', { className: 'tag' }, strength(place.strength)), !place.other && lock(place.locked))
            return open === id ? [row, asking(place.other ? { ...place, name: '' } : place)] : [row]
        }))
        if (!now.places.length) box.prepend(h('p', { className: 'row quiet' }, now.scanning ? 'Looking for networks…' : 'No networks found'))
    }
    const look = async () => {
        clearTimeout(box.timer)
        if (stopped || (box.shown && !box.isConnected)) return
        box.shown = box.isConnected
        try {
            const now = await ask('/api/wifi')
            draw(now)
            told.textContent = now.problem
            told.className = now.problem ? 'note bad' : 'note'
            if (waiting && !now.trying) { waiting = false; if (!now.problem) { stopped = true; return joined(now) } }
        } catch (e) { if (waiting) { told.textContent = 'Lost touch with Softkey. If the dial pad now shows an address, it worked: join your usual Wi-Fi and open that.' } }
        box.timer = setTimeout(look, 1500)
    }
    ask('/api/wifi/look', {}).catch(() => {}).finally(look)
    return [box, told]
}

function wifiGate() {
    gate('Set up Wi-Fi', 'Choose the network that Softkey should use.', h('section', {}, h('div', {}, ...wifiList(now => gate('It’s on your Wi-Fi', `Softkey has joined ${now.wifi}. This hotspot is about to close.`,
        h('section', {}, h('p', {}, 'Join your usual Wi-Fi again, then open:'), h('p', { className: 'address' }, h('a', { href: `http://${now.address}/` }, now.address)), h('p', { className: 'quiet' }, 'The dial pad shows this address too.')))))))
}

// The frame round everything

const VIEWS = { pages: ['Pages', pagesView], plugins: ['Plugins', pluginsView], settings: ['Settings', settingsView] }

function open(name, plugin = null) { view = name; chosen = plugin; history.replaceState(null, '', `#${name}${plugin ? `/${plugin}` : ''}`); draw(); scrollTo(0, 0) }

let watching
function draw() {
    clearTimeout(watching)
    const nav = h('nav', { 'aria-label': 'Main' }, h('div', { className: 'brand' }, all.name, h('small', {}, `Softkey ${all.version}`)),
        Object.entries(VIEWS).map(([name, [label]]) => h('button', { 'aria-current': name === view ? 'page' : null, onclick: () => open(name) }, icon(name), label)))
    const main = h('main', { className: view === 'pages' ? 'wide' : '' }, VIEWS[view][1]())
    app.replaceChildren(nav, main)
}

/// Rows and fields
const row = (label, control, hint) => { if (control.nodeType && 'id' in control) control.id ||= `f${++fields}`; return h('div', { className: 'row' }, h('label', { className: 'grow', htmlFor: control.id }, label, hint && h('small', {}, hint)), control) }
const fact = (label, ...value) => h('div', { className: 'row' }, h('span', { className: 'grow' }, label), h('span', { className: 'value' }, ...value))
const group = (...rows) => h('div', { className: 'group' }, ...rows)
const toggle = (checked, onchange, label) => h('input', { type: 'checkbox', role: 'switch', className: 'switch', checked, 'aria-label': label, onchange: event => onchange(event.target.checked, event.target) })
const choose = (options, value, onchange, label) => h('select', { 'aria-label': label, onchange: event => onchange(event.target.value) }, options.map(([id, text]) => h('option', { value: id, selected: id === value }, text)))

function sheet(title, ...inside) {
    const box = h('dialog', { onclose: () => box.remove() }, h('h3', {}, title), ...inside)
    document.body.append(box)
    box.showModal()
    return box
}

/// Ask before something that can't be undone
const sure = (title, text, label) => new Promise(done => {
    const box = sheet(title, h('p', {}, text), h('div', { className: 'buttons' }, h('button', { className: 'button', onclick: () => box.close() }, 'Cancel'),
        h('button', { className: 'button danger', onclick: () => { done(true); box.close() } }, label)))
    box.addEventListener('close', () => done(false))
})

// Pages

const LIT = [[92, 168, 255], [8, 22, 74]], DARK = [[142, 158, 120], [52, 64, 46]]

function paint(canvas, bytes, lit = true) {
    const pen = canvas.getContext('2d'), image = pen.createImageData(396, 162), colours = lit ? LIT : DARK
    for (let y = 0, at = 0; y < 162; y++) for (let x = 0; x < 396; x++, at += 4) {
        const [r, g, b] = colours[bytes[y * 50 + (x >> 3)] >> (7 - (x & 7)) & 1]
        image.data[at] = r; image.data[at + 1] = g; image.data[at + 2] = b; image.data[at + 3] = 255
    }
    pen.putImageData(image, 0, 0)
}

const KEYS = [['volumeUp', '+', 'Volume up'], ['1', '1'], ['2', '2', '', 'ABC'], ['3', '3', '', 'DEF'], ['up', icon('up'), 'Up'],
    ['volumeDown', '−', 'Volume down'], ['4', '4', '', 'GHI'], ['5', '5', '', 'JKL'], ['6', '6', '', 'MNO'], ['ok', icon('dot'), 'Centre key, goes home'],
    null, ['7', '7', '', 'PQRS'], ['8', '8', '', 'TUV'], ['9', '9', '', 'WXYZ'], ['down', icon('down'), 'Down'],
    ['mute', icon('mute'), 'Mute'], ['*', '*', 'Star'], ['0', '0'], ['#', '#', 'Hash'], ['call', icon('call'), 'Call']]

let press = () => {}

function dialPad() {
    const canvas = h('canvas', { className: 'screen', width: 396, height: 162, role: 'img', 'aria-label': 'The dial pad’s screen' })
    let frame = 0, timer, looking = false
    const look = async () => {
        clearTimeout(timer)
        if (looking) return
        looking = true
        try {
            if (!document.hidden) {
                const reply = await ask(`/api/screen?since=${frame}`)
                if (reply.status === 200) {
                    const lit = reply.headers.get('X-Lit') === '1'
                    frame = Number(reply.headers.get('X-Frame'))
                    paint(canvas, new Uint8Array(await reply.arrayBuffer()), lit)
                    canvas.classList.toggle('dark', !lit)
                }
            }
        } catch {}
        looking = false
        if (canvas.isConnected && view === 'pages') timer = setTimeout(look, 300)
    }
    press = async key => { try { await ask('/api/key', { key }); setTimeout(look, 40) } catch (e) { toast(e.message, true) } }
    const button = ([key, face, label, letters]) => h('button', { className: 'key', 'aria-label': label || undefined, 'data-key': key, onclick: () => press(key) }, typeof face === 'string' ? face : face.cloneNode(true), letters && h('span', { 'aria-hidden': 'true' }, letters))
    setTimeout(look)
    return h('div', { className: 'pad' }, h('div', { className: 'glass' }, canvas, h('div', { className: 'soft' }, [1, 2, 3, 4].map(n => button([`soft${n}`, '', `Soft key ${n}`])))),
        h('div', { className: 'keys' }, KEYS.map(key => key ? button(key) : h('span'))))
}

const FROM_KEYBOARD = { ArrowUp: 'up', ArrowDown: 'down', Enter: 'ok', Escape: 'soft1' }
addEventListener('keydown', event => {
    if (view !== 'pages' || !state?.in || event.ctrlKey || event.metaKey || event.altKey || event.repeat || event.target.closest?.('input, select, textarea, dialog, button')) return
    const key = /^[0-9*#]$/.test(event.key) ? event.key : FROM_KEYBOARD[event.key]
    if (!key) return
    event.preventDefault()
    const button = document.querySelector(`[data-key="${CSS.escape(key)}"]`)
    button?.classList.add('down')
    setTimeout(() => button?.classList.remove('down'), 120)
    press(key)
})

function pagesView() {
    const pages = all.plugins.filter(plugin => plugin.on).flatMap(plugin => plugin.pages.map(page => [`${plugin.id}/${page.id}`, page.name === plugin.name || plugin.pages.length > 1 ? page.name : `${plugin.name}: ${page.name}`]))
    const pick = (slot, label) => row(label, choose([['', 'Nothing'], ...pages], all.keys[slot], page => act(() => ask('/api/keys', { [slot]: page })), `What ${label} opens`))
    return [h('div', { className: 'top' }, h('h1', {}, 'Pages')), h('div', { className: 'pages' },
        h('div', {}, dialPad(), h('p', { className: 'beside quiet' }, all.pad ? 'This is what the dial pad is showing. The keys work.' : h('span', { className: 'warn' }, `${all.padRemark || 'The dial pad isn’t plugged in'}. You can still use it from here.`))),
        h('div', {}, h('h2', {}, 'Under the screen'), group(pick('soft1', 'Soft key 1'), pick('soft2', 'Soft key 2'), pick('soft3', 'Soft key 3'), fact('Soft key 4', 'More')),
            h('h2', {}, 'In More'), group(...'123456789'.split('').map(n => pick(n, `Number ${n}`))),
            h('p', { className: 'note' }, 'Pages come from plugins. Turn on more under Plugins.')))]
}

// Plugins

const running = plugin => plugin.problem ? h('span', { className: 'bad' }, plugin.problem) : plugin.running ? h('span', { className: 'good' }, 'Running') : 'Off'

function pluginsView() {
    const plugin = chosen && all.plugins.find(one => one.id === chosen)
    if (plugin) return pluginView(plugin)
    const list = plugins => group(...plugins.map(one => h('button', { className: 'row', onclick: () => open('plugins', one.id) }, symbol(one.symbol),
        h('span', { className: 'grow' }, one.name, h('small', {}, one.summary)), h('span', { className: 'tag' }, one.problem ? h('span', { className: 'bad' }, 'Stopped') : one.on ? 'On' : 'Off'), mini('go'))))
    const added = all.plugins.filter(one => !one.builtIn)
    return [h('div', { className: 'top' }, h('h1', {}, 'Plugins'), h('button', { className: 'button round', 'aria-label': 'Add a plugin', onclick: addPlugin }, icon('plus'))),
        h('h2', {}, 'Basics'), list(all.plugins.filter(one => one.basic)), h('h2', {}, 'Optional'), list(all.plugins.filter(one => one.builtIn && !one.basic)),
        added.length ? [h('h2', {}, 'Added by you'), list(added)] : null]
}

const mini = name => { const one = icon(name); one.classList.add('go'); return one }

/// What it says about itself, before turning it on or adding it
function says(plugin) {
    const hosts = plugin.reaches ?? plugin.hosts.map(host => host.startsWith('setting:') ? 'whatever you put in its settings' : host)
    const keys = { volumeUp: 'volume up', volumeDown: 'volume down', mute: 'mute' }
    return [h('h2', {}, 'What it says it uses'), group(...(plugin.uses.length ? plugin.uses : ['It doesn’t say']).map(use => h('p', { className: 'row' }, use))),
        h('p', { className: 'note' }, plugin.hosts.length ? `It can only reach: ${hosts.length ? [...new Set(hosts)].join(', ') : 'nothing yet, until its settings are filled in'}. Softkey makes sure of that.` : 'It can’t reach the network at all. Softkey makes sure of that.'),
        plugin.everywhere.length ? h('p', { className: 'note' }, `It wants these keys from any page: ${plugin.everywhere.map(key => keys[key]).join(', ')}.`) : null]
}

function pluginView(plugin) {
    const change = (values, everywhere) => act(async () => { await ask('/api/plugin/settings', { id: plugin.id, values, everywhere }) }).then(done => { if (done) setTimeout(redraw, 600) })
    const redraw = async () => { if (view === 'plugins' && chosen === plugin.id && !document.activeElement?.matches('input:not(.switch), textarea, select')) { await load().catch(() => {}); draw() } }
    const input = setting => {
        const save = event => { if (event.target.value !== (setting.value ?? '')) { change({ [setting.key]: event.target.value }); setting.value = event.target.value } }
        if (setting.kind === 'toggle') return row(setting.label, toggle(setting.value === 'true', on => change({ [setting.key]: String(on) })), setting.hint)
        if (setting.kind === 'choice') return row(setting.label, choose(setting.options.map(one => [one, one]), setting.value, value => change({ [setting.key]: value })), setting.hint)
        if (setting.kind === 'lines') return field(setting.label, h('textarea', { value: setting.value, onchange: save, spellcheck: false, autocapitalize: 'off' }), setting.hint)
        if (setting.kind !== 'secret') return field(setting.label, h('input', { value: setting.value, onchange: save, spellcheck: false, autocapitalize: 'off' }), setting.hint)
        const box = field(setting.label, h('input', { type: 'password', autocomplete: 'off', placeholder: setting.isSet ? 'Saved. Type to replace it' : '', onchange: event => event.target.value && change({ [setting.key]: event.target.value }) }), setting.hint)
        if (setting.isSet) box.append(h('div', { className: 'buttons' }, h('button', { className: 'button danger', onclick: () => change({ [setting.key]: '' }).then(redraw) }, 'Clear it')))
        return box
    }
    const previews = plugin.running ? h('div', { className: 'previews' }, plugin.pages.map(page => {
        const canvas = h('canvas', { width: 396, height: 162, role: 'img', 'aria-label': page.name }), box = h('figure', { hidden: true }, canvas, h('figcaption', {}, page.name))
        // A page that hasn't been open yet is drawn when it's first asked for
        const look = async tries => {
            const reply = await ask(`/api/plugin/picture?id=${plugin.id}&page=${page.id}`).catch(() => null)
            if (reply?.status === 200) { paint(canvas, new Uint8Array(await reply.arrayBuffer())); box.hidden = false } else if (tries) setTimeout(look, 600, tries - 1)
        }
        look(4)
        return box
    })) : null
    const place = plugin.pages.map(page => row(plugin.pages.length > 1 ? page.name : 'Opens with', choose([['', 'Nothing'], ...Object.keys(all.keys).map(slot => [slot, slot.startsWith('soft') ? `Soft key ${slot[4]}` : `More, then ${slot}`])], page.slot,
        slot => act(() => ask('/api/keys', { ...(page.slot && { [page.slot]: '' }), ...(slot && { [slot]: `${plugin.id}/${page.id}` }) })).then(draw))))
    return [h('div', { className: 'top' }, h('button', { className: 'button round', 'aria-label': 'All plugins', onclick: () => open('plugins') }, icon('back')), h('h1', {}, plugin.name),
            toggle(plugin.on, (on, box) => act(() => ask('/api/plugin/switch', { id: plugin.id, on }), on ? 'Turned on' : 'Turned off').then(done => { if (!done) box.checked = !on; else { draw(); setTimeout(redraw, 700) } }), plugin.name)),
        h('p', { className: 'quiet' }, `${plugin.summary}${plugin.version ? `. Version ${plugin.version}` : ''}${plugin.author ? `, by ${plugin.author}` : ''}`),
        h('h2', {}, 'Status'), group(fact('Now', running(plugin)), plugin.source && fact('Came from', plugin.source), plugin.running && fact('Memory', `${Math.round(plugin.memory / 1024)} KB of 1024`), previews),
        plugin.on ? [h('h2', {}, 'Where to open it'), group(...place)] : null,
        plugin.settings.length || plugin.everywhere.length ? [h('h2', {}, 'Settings'), group(...plugin.settings.map(input),
            plugin.everywhere.length ? row('Volume and mute keys from any page', toggle(plugin.everywhereOn, on => change({}, on))) : null)] : null,
        says(plugin),
        plugin.messages.length ? [h('h2', {}, 'Messages'), group(h('div', { className: 'stack' }, h('pre', { className: 'messages' }, plugin.messages.join('\n'))))] : null,
        h('div', { className: 'buttons', style: 'margin-top:20px' }, plugin.on ? h('button', { className: 'button', onclick: () => act(() => ask('/api/plugin/restart', { id: plugin.id }), 'Restarted').then(() => setTimeout(redraw, 700)) }, 'Restart') : null,
            plugin.builtIn ? null : h('button', { className: 'button danger', onclick: async () => {
                if (await sure(`Remove ${plugin.name}?`, 'Its settings, and anything it was keeping, go too.', 'Remove') && await act(() => ask('/api/plugin/remove', { id: plugin.id }), 'Removed')) open('plugins')
            } }, 'Remove'))]
}

function addPlugin() {
    const link = h('input', { type: 'url', placeholder: 'https://', autocapitalize: 'off', spellcheck: false })
    const told = h('p', { className: 'note', role: 'status' })
    const say = (text, wrong) => { told.textContent = text; told.className = wrong ? 'note bad' : 'note' }
    const look = async work => {
        say('Looking…')
        try {
            let found = await work()
            for (let i = 0; i < 60 && (found.looking || !found.token); i++) { await new Promise(done => setTimeout(done, 700)); found = await ask('/api/plugin/found') }
            if (!found.token) throw new Problem('It took too long.')
            box.close()
            review(found)
        } catch (e) { say(e.message, true) }
    }
    const file = h('input', { type: 'file', accept: '.zip,application/zip', onchange: () => { if (file.files[0]) look(() => ask('/api/plugin/look', file.files[0].slice(0, file.files[0].size, 'application/zip'))) } })
    const folder = h('input', { type: 'file', webkitdirectory: true, onchange: () => look(async () => {
        const files = {}
        for (const one of folder.files) {
            if (!/\.js$|(^|\/)plugin\.json$/.test(one.name)) continue
            if (one.size > 262144) throw new Problem(`${one.name} is too big for a plugin.`)
            files[one.webkitRelativePath || one.name] = await new Promise((done, failed) => { const reader = new FileReader(); reader.onload = () => done(reader.result.split(',')[1] ?? ''); reader.onerror = failed; reader.readAsDataURL(one) })
        }
        return ask('/api/plugin/look', { files })
    }) })
    const box = sheet('Add a plugin', group(
        h('button', { className: 'row', onclick: () => file.click() }, h('span', { className: 'grow' }, 'From a .zip file', h('small', {}, 'On this phone or computer')), mini('go')),
        'webkitdirectory' in folder ? h('button', { className: 'row', onclick: () => folder.click() }, h('span', { className: 'grow' }, 'From a folder', h('small', {}, 'The one with plugin.json in it')), mini('go')) : null,
        h('form', { className: 'stack', onsubmit: event => { event.preventDefault(); if (link.value) look(() => ask('/api/plugin/look', { link: link.value })) } }, h('label', {}, 'From a link', link), h('small', {}, 'To a .zip file, or to a plugin’s folder on GitHub'), h('div', {}, h('button', { className: 'button' }, 'Look')))), told, file, folder,
        h('p', { className: 'note' }, 'You’ll see what it is before it’s added. Only JavaScript plugins work here.'), h('div', { className: 'buttons' }, h('button', { className: 'button', onclick: () => box.close() }, 'Cancel')))
}

function review(found) {
    const box = sheet(found.name, h('p', { className: 'quiet' }, `${found.summary || 'No description'}${found.version ? `. Version ${found.version}` : ''}${found.author ? `, says it’s by ${found.author}` : ''}`),
        h('div', { className: 'group', style: 'margin-top:14px' }, fact('Came from', found.source), found.replaces ? fact('Replaces', found.replaces) : null), says(found),
        h('p', { className: 'tell' }, icon('info'), h('span', {}, 'It stays off until you turn it on. Only add plugins you trust.')),
        h('div', { className: 'buttons' }, h('button', { className: 'button', onclick: () => box.close() }, 'Cancel'),
            h('button', { className: 'button main', onclick: async () => { const added = await act(() => ask('/api/plugin/add', { token: found.token }), 'Added'); box.close(); if (added) open('plugins', added.id) } }, 'Add plugin')))
}

// Settings

const size = bytes => bytes > 1e6 ? `${(bytes / 1048576).toFixed(1)} MB` : `${Math.round(bytes / 1024)} KB`
const ago = s => { const [n, unit] = s < 3600 ? [Math.floor(s / 60), 'minute'] : s < 172800 ? [Math.floor(s / 3600), 'hour'] : [Math.floor(s / 86400), 'day']; return `${n} ${unit}${n === 1 ? '' : 's'}` }

function settingsView() {
    const now = all.settings, network = all.network
    const set = (name, value) => act(() => ask('/api/settings', { [name]: value })).then(draw)
    const text = (name, more = {}) => h('input', { value: now[name] ?? all[name], onchange: event => set(name, event.target.value), spellcheck: false, autocapitalize: 'off', ...more })
    const zones = h('datalist', { id: 'zones' })
    const zone = text('zone', { autocomplete: 'off', onfocus: async event => {
        if (!zones.children.length) zones.append(...(await (await fetch('/api/zones')).text()).trim().split('\n').map(value => h('option', { value })))
        event.target.select()
    } })
    zone.setAttribute('list', 'zones')
    const how = { wired: `Wired, ${network.address}`, wifi: `${network.wifi}, ${network.address}`, none: 'Not connected' }[network.kind]

    const wifi = h('div')
    const showWifi = () => wifi.replaceChildren(...wifiList(() => act(async () => {}, 'Joined').then(draw)))

    return [h('div', { className: 'top' }, h('h1', {}, 'Settings')),
        h('h2', {}, 'General'), group(row('Name', text('name', { maxLength: 30 })), row('Clock', choose([['24', '24 hours'], ['12', '12 hours']], now.hours, value => set('hours', value))),
            row('Goes dark after', choose([[5, '5 minutes'], [15, '15 minutes'], [30, '30 minutes'], [60, '1 hour'], [240, '4 hours'], [0, 'Never']].map(([n, label]) => [String(n), label]).concat([5, 15, 30, 60, 240, 0].includes(now.dimAfter) ? [] : [[String(now.dimAfter), `${now.dimAfter} minutes`]]), String(now.dimAfter), value => set('dimAfter', Number(value)))),
            row('Contrast', h('input', { type: 'range', min: 1, max: 30, value: now.contrast, onchange: event => set('contrast', Number(event.target.value)) }))),

        h('h2', {}, 'Time'), group(fact('Now', all.clock || 'Waiting for the time server'), row('Time zone', zone), row('Time server', text('timeServer'))), zones,

        h('h2', {}, 'Network'), group(fact('Connected by', how), network.hasWifi ? fact('Saved Wi-Fi', network.wifi || 'None') : null,
            network.hasWifi ? h('div', { className: 'row buttons' }, h('button', { className: 'button', onclick: showWifi }, network.wifi ? 'Change Wi-Fi' : 'Choose Wi-Fi'),
                network.wifi ? h('button', { className: 'button danger', onclick: async () => {
                    if (await sure(`Forget ${network.wifi}?`, network.kind === 'wifi' ? 'You’ll lose this page. The dial pad will then show how to set up Wi-Fi again.' : 'It won’t be there to fall back on if the cable comes out.', 'Forget')) act(() => ask('/api/wifi/forget', {}), 'Forgotten').then(draw)
                } }, 'Forget it') : null) : null), wifi,
        network.hasWifi && network.kind === 'wifi' ? h('p', { className: 'note' }, 'Changing it takes a moment and may give Softkey a new address. If the new one doesn’t work, it goes back to the one it has.') : null,

        h('h2', {}, 'Other systems'), group(...all.apiKeys.map(key => h('div', { className: 'row' }, h('span', { className: 'grow' }, key.name), h('button', { className: 'button danger', onclick: async () => {
            if (await sure(`Remove the key for ${key.name}?`, 'Whatever uses it will stop working straight away.', 'Remove')) act(() => ask('/api/apikey/remove', { id: key.id }), 'Removed').then(draw)
        } }, 'Remove'))), h('div', { className: 'row' }, h('span', { className: 'grow' }, all.apiKeys.length ? null : 'No API keys'), h('button', { className: 'button', onclick: makeKey }, 'Make an API key'))),
        h('p', { className: 'note' }, 'An API key lets something else press keys, show an alert and read the screen, and nothing more.'),

        h('h2', {}, 'This website'), group(field('Another name for it', text('webName', { placeholder: 'None' }), 'If you’ve given it one on your network, such as dialpad.example.com'),
            h('div', { className: 'row buttons' }, h('button', { className: 'button', onclick: newPassword }, 'Change password'), h('button', { className: 'button', onclick: async () => { await ask('/api/logout', {}).catch(() => {}); start() } }, 'Log out'))),
        plainly(),

        h('h2', {}, 'Dial pad'), group(fact('Now', h('span', { className: all.pad ? 'good' : 'warn' }, all.pad ? 'Connected' : 'Not connected')), all.padRemark ? fact('More', all.padRemark) : null, row('USB ID', text('usb', { className: 'short', maxLength: 9 }), 'Only change this if yours says something else')),

        h('h2', {}, 'Updates'), updates(),

        h('h2', {}, 'About'), group(fact('Softkey', all.version), fact('Board', all.about.board ?? ''), all.about.totalMemory ? fact('Memory free', `${size(all.about.freeMemory)} of ${size(all.about.totalMemory)}`) : null,
            all.about.storage ? fact('Storage used', `${size(all.about.storageUsed)} of ${size(all.about.storage)}`) : null, fact('Running for', ago(all.about.seconds ?? 0)),
            all.about.dns ? fact('DNS server', all.about.dns.join(', ') || h('span', { className: 'warn' }, 'None, so names can’t be looked up')) : null,
            all.about.dns ? fact('Time last set', all.about.timeAgo == null ? h('span', { className: 'warn' }, 'Not yet') : `${ago(all.about.timeAgo)} ago`) : null,
            h('div', { className: 'row' }, h('span', { className: 'grow' }), h('button', { className: 'button', onclick: async () => { if (await sure('Restart Softkey?', 'It takes a few seconds. You’ll need to log in again.', 'Restart')) { await ask('/api/restart', {}).catch(() => {}); restarting() } } }, 'Restart'))),
        h('p', { className: 'note' }, 'Not connected with or approved by Cisco. The screen’s letters are DejaVu Sans, and plugins run in QuickJS-ng.')]
}

function restarting() {
    state.in = false
    app.replaceChildren(h('p', { className: 'wait' }, 'Restarting…'))
    setTimeout(start, 6000)
}

function updates() {
    const bar = h('progress', { max: 1, value: 0, hidden: true }), told = h('p', { className: 'note', role: 'status' }, all.about.updateNews ?? 'The new version is checked first. If it doesn’t start properly, this one comes back by itself.')
    const file = h('input', { type: 'file', accept: '.bin', onchange: async () => {
        const chosen = file.files[0]
        file.value = ''
        if (!chosen || !await sure('Update Softkey?', `This puts ${chosen.name} on the board and restarts it. Keep the power on. Only use a file you trust, as it takes over everything here.`, 'Update')) return
        button.disabled = true
        bar.hidden = false
        told.textContent = 'Sending it…'
        // The older way, as it can say how far it has got
        const send = new XMLHttpRequest()
        send.open('POST', '/api/update')
        send.setRequestHeader('X-Softkey', '1')
        send.upload.onprogress = event => { bar.value = event.loaded / event.total; if (event.loaded === event.total) told.textContent = 'Checking it…' }
        send.onloadend = () => {
            if (send.status === 200) return restarting()
            let problem = 'It stopped half way, so nothing was changed. If this wasn’t Softkey’s firmware, that’s why.'
            try { problem = JSON.parse(send.responseText).problem } catch {}
            told.textContent = problem
            told.className = 'note bad'
            bar.hidden = true
            button.disabled = false
        }
        send.send(chosen)
    } })
    const button = h('button', { className: 'button', onclick: () => file.click() }, 'Choose a file')

    // From GitHub, when asked
    const news = h('div', { className: 'stack', hidden: true, role: 'status' }), check = h('button', { className: 'button', onclick: () => follow('/api/update/check') }, 'Check for updates')
    const follow = async path => {
        check.disabled = true
        try {
            let now = await ask(path, {})
            while (now.step === 'checking' || now.step === 'installing') {
                news.hidden = false
                news.replaceChildren(now.step === 'checking' ? 'Asking GitHub…' : 'Fetching and storing it. Keep the power on.')
                await new Promise(done => setTimeout(done, 1000))
                try { now = await ask('/api/update/state') } catch (e) { if (now.step === 'installing') return restarting(); throw e }
            }
            news.hidden = false
            news.replaceChildren(...now.step === 'latest' ? ['You have the latest version.'] : now.step === 'ready' ? [h('strong', {}, `${now.version} is ready`), now.notes ? h('p', {}, now.notes) : '',
                h('div', {}, h('button', { className: 'button main', onclick: () => follow('/api/update/install') }, 'Install it'))] : [now.problem])
        } catch (e) { toast(e.message, true) }
        check.disabled = false
    }
    return [group(h('div', { className: 'row' }, h('span', { className: 'grow' }, `You have ${all.version}`), check), news,
        row('Check once a day', toggle(all.settings.dailyCheck, on => act(() => ask('/api/settings', { dailyCheck: on }))), 'Only says so. It never installs by itself')),
        group(h('div', { className: 'row' }, h('span', { className: 'grow' }, 'From a file', h('small', {}, 'Called softkey.bin')), button), h('div', { className: 'stack' }, bar, told), file)]
}

function makeKey() {
    const name = h('input', { maxLength: 40, required: true, placeholder: 'Home Assistant' })
    const box = sheet('Make an API key', h('form', { onsubmit: async event => {
        event.preventDefault()
        const made = await act(() => ask('/api/apikey/make', { name: name.value }), '')
        if (!made) return
        box.replaceChildren(h('h3', {}, 'Copy it now'), h('p', {}, 'It isn’t shown again. Send it with each request, like this:'), group(h('div', { className: 'stack' }, h('code', {}, `Authorization: Bearer ${made.key}`))),
            h('p', { className: 'note' }, 'What it can do: POST /api/v1/key, POST /api/v1/alert and GET /api/v1/screen.'),
            h('div', { className: 'buttons' }, h('button', { className: 'button main', onclick: () => { box.close(); draw() } }, 'Done')))
    } }, group(field('What is it for?', name)), h('div', { className: 'buttons' }, h('button', { className: 'button', type: 'button', onclick: () => box.close() }, 'Cancel'), h('button', { className: 'button main' }, 'Make it'))))
}

function newPassword() {
    const old = h('input', { type: 'password', autocomplete: 'current-password', required: true }), fresh = h('input', { type: 'password', autocomplete: 'new-password', minLength: 8, maxLength: 200, required: true })
    const box = sheet('Change password', h('form', { onsubmit: async event => {
        event.preventDefault()
        if (await act(() => ask('/api/password', { old: old.value, new: fresh.value }), 'Changed')) box.close()
    } }, group(field('Present password', old), field('New password', fresh, 'At least 8 letters or numbers. Anyone else is logged out.')), h('div', { className: 'buttons' }, h('button', { className: 'button', type: 'button', onclick: () => box.close() }, 'Cancel'), h('button', { className: 'button main' }, 'Change'))))
}

const [first, second] = location.hash.slice(1).split('/')
if (VIEWS[first]) { view = first; chosen = second ? decodeURIComponent(second) : null }
start()
