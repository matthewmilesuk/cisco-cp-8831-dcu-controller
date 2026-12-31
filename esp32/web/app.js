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
    home: 'M4 11l8-7 8 7v9h-5v-6H9v6H4z', keys: 'M4 4h4v4H4zM10 4h4v4h-4zM16 4h4v4h-4zM4 10h4v4H4zM10 10h4v4h-4zM16 10h4v4h-4zM10 16h4v4h-4z', plugins: 'M9 4h6v4h5v5h-2.5a2 2 0 1 0 0 3H20v4H4v-4h1.500a2 2 0 1 0 0-3H4V8h5z',
    activity: 'M3 12h4l3-7 4 14 3-7h4', settings: 'M4 7h9M17 7h3M15 5v4M4 17h3M11 17h9M9 15v4', pad: 'M6 3h12v18H6zM8.500 6h7v4h-7zM9 14h.01M12 14h.01M15 14h.01M9 17.500h.01M12 17.500h.01M15 17.500h.01',
    clock: 'M12 21a9 9 0 1 0-.01 0M12 7v5l3 2', house: 'M4 11l8-7 8 7v9h-5v-6H9v6H4z', server: 'M4 5h16v5H4zM4 14h16v5H4zM7.500 7.500h.01M7.500 16.500h.01', music: 'M9 18V6l10-2v12M9 18a2.500 2.500 0 1 1-5 0 2.500 2.500 0 0 1 5 0M19 16a2.500 2.500 0 1 1-5 0 2.500 2.500 0 0 1 5 0',
    star: 'M12 3.500l2.600 5.400 5.900.8-4.300 4.100 1 5.900-5.200-2.800-5.200 2.800 1-5.900L3.500 9.700l5.900-.8z', cloud: 'M7 18a4 4 0 0 1 0-8 5 5 0 0 1 9.600-1.300A4.500 4.500 0 0 1 17 18z', bell: 'M6 16V11a6 6 0 0 1 12 0v5l1.500 2h-15zM10 21h4', calendar: 'M4 6h16v14H4zM4 10h16M8 3v5M16 3v5',
    back: 'M15 5l-7 7 7 7', plus: 'M12 5v14M5 12h14', close: 'M6 6l12 12M18 6L6 18', up: 'M6 15l6-6 6 6', down: 'M6 9l6 6 6-6', dot: 'M12 9.500a2.500 2.500 0 1 0 .01 0', pin: 'M9 4h6l-1 6 3 3H7l3-3zM12 13v7', filter: 'M4 6h16M7 12h10M10 18h4',
    mute: 'M9 5a3 3 0 0 1 6 0v6M9 9v3a3 3 0 0 0 4.500 2.600M6 11a6 6 0 0 0 9.500 4.900M18 11a6 6 0 0 1-.5 2.400M12 17v4M4 3l16 18', call: 'M6 3h3l2 5-2.500 1.500a12 12 0 0 0 6 6L16 13l5 2v3a3 3 0 0 1-3 3A15 15 0 0 1 3 6a3 3 0 0 1 3-3z',
    info: 'M12 3a9 9 0 1 0 .01 0M12 11v5M12 8h.01', warn: 'M12 4l9 16H3zM12 10v5M12 17.500h.01', wifi: 'M4 10a12 12 0 0 1 16 0M7 13.500a7.500 7.500 0 0 1 10 0M10 17a3 3 0 0 1 4 0', lock: 'M6 11h12v9H6zM8.500 11V8a3.500 3.500 0 0 1 7 0v3',
    update: 'M12 4v11M7 10l5 5 5-5M5 20h14', link: 'M10 14a4 4 0 0 0 6 0l3-3a4 4 0 0 0-6-6l-1 1M14 10a4 4 0 0 0-6 0l-3 3a4 4 0 0 0 6 6l1-1', globe: 'M12 3a9 9 0 1 0 .01 0M3 12h18M12 3c5 5 5 13 0 18M12 3c-5 5-5 13 0 18', list: 'M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01'
}

const svg = (tag, given = {}, ...inside) => {
    const one = document.createElementNS('http://www.w3.org/2000/svg', tag)
    for (const [name, value] of Object.entries(given)) one.setAttribute(name, value)
    one.append(...inside)
    return one
}
const icon = (name, label) => svg('svg', { viewBox: '0 0 24 24', class: 'ic', ...(label ? { role: 'img', 'aria-label': label } : { 'aria-hidden': 'true' }) }, svg('path', { d: DRAWINGS[name] ?? DRAWINGS.plugins }))

// Plugins name one of Apple's symbols. These are the nearest of ours.
const symbol = name => ['clock', 'timer', 'house', 'server', 'music', 'star', 'cloud', 'bell', 'calendar', 'wifi', 'lock'].find(start => name.startsWith(start))?.replace('timer', 'clock') ?? 'plugins'

const phone = matchMedia('(max-width: 860px)')
const dot = (state, more = '') => h('i', { className: `bm-dot ${state ? `is-${state}` : ''} ${more}` })
const app = document.getElementById('app')

let toasting
function toast(text, wrong) {
    document.querySelector('.sk-toast')?.remove()
    clearTimeout(toasting)
    const box = h('div', { className: 'sk-toast', role: wrong ? 'alert' : 'status' }, dot(wrong ? 'bad' : 'good'), h('span', {}, text))
    ;(document.querySelector('dialog[open]') ?? document.body).append(box)
    toasting = setTimeout(() => box.remove(), wrong ? 7000 : 4000)
}

// Times, said the way people say them

const several = (n, unit) => `${n} ${unit}${n === 1 ? '' : 's'}`
const lasting = s => s < 60 ? 'under a minute' : s < 3600 ? several(Math.floor(s / 60), 'minute') : s < 172800 ? several(Math.floor(s / 3600), 'hour') : s < 1209600 ? several(Math.floor(s / 86400), 'day') : several(Math.floor(s / 604800), 'week')
const since = s => s < 60 ? 'just now' : `${lasting(s)} ago`

function format(options, ago) {
    const when = new Date(Date.now() - ago * 1000)
    try { return new Intl.DateTimeFormat('en-GB', { ...options, timeZone: all.settings.zone }).format(when) } catch { return new Intl.DateTimeFormat('en-GB', options).format(when) }
}
const clockTime = (ago, seconds) => format({ hour: all.settings.hours === '12' ? 'numeric' : '2-digit', minute: '2-digit', ...(seconds && { second: '2-digit' }), hour12: all.settings.hours === '12' }, ago)
const exactly = ago => `${format({ day: 'numeric', month: 'short', year: 'numeric' }, ago)}, ${clockTime(ago)}`
const ago = seconds => h('time', { title: exactly(seconds), className: 'bm-quiet' }, since(seconds))

// Asking the board

class Problem extends Error { constructor(text, status) { super(text); this.status = status } }

async function ask(path, body, more = {}) {
    let reply
    try {
        reply = await fetch(path, { signal: AbortSignal.timeout?.(20000), ...(body === undefined ? { cache: 'no-store' } : {
            method: 'POST', body: body instanceof Blob ? body : JSON.stringify(body),
            headers: { 'X-Softkey': '1', 'Content-Type': body instanceof Blob ? 'application/zip' : 'application/json' }
        }), ...more })
    } catch {
        answering(false)
        throw new Problem('Softkey isn’t answering. Check that it’s on, and that you’re on the same network.', 0)
    }
    answering(true)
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

let state, all, events = null, heard = Date.now(), away = false
const load = async () => { all = await ask('/api/all') }
const loadEvents = async () => { events = await ask('/api/activity') }

/// Shows at once when the board stops answering, and says how old the page is
function answering(yes) {
    if (yes) heard = Date.now()
    if (away === !yes) return
    away = !yes
    showAway()
    if (all) freshen()
}

function showAway() {
    document.body.classList.toggle('is-away', away)
    for (const one of document.querySelectorAll('[data-live]')) one.replaceChildren(...liveWords())
    const box = document.getElementById('away')
    if (!box) return
    box.hidden = !away
    box.replaceChildren(...away ? [icon('warn'), h('span', {}, `Softkey isn’t answering. This page is from ${all ? clockTime((Date.now() - heard) / 1000) : 'a while ago'}. The dial pad may still be working. It tries again by itself.`)] : [])
}

async function start() {
    turn++
    draft = {}
    try { state = await ask('/api/state') } catch (e) {
        if (!document.querySelector('.sk-door.is-away')) {
            door('Softkey isn’t answering', 'Check that it’s on, and that this phone or computer is on the same network. This page tries again by itself.')
            app.firstChild.classList.add('is-away')
        }
        return setTimeout(start, 3000)
    }
    document.title = state.name
    if (state.overHotspot) return wifiDoor()
    if (state.needsPassword) return firstTime()
    if (!state.in) return signIn()
    try { await load(); await loadEvents() } catch { return setTimeout(start, 3000) }
    draw()
}

// Coming in

let fields = 0
const named = input => { input.id ||= `f${++fields}`; return input }
const logo = () => { const image = h('img', { className: 'sk-logo', alt: '' }); image.src = document.querySelector('link[rel=icon]').href; return image }

function door(title, text, ...inside) {
    document.body.className = 'bm'
    app.replaceChildren(h('div', { className: 'sk-door' }, h('div', { className: 'sk-ripple', 'aria-hidden': 'true' }, h('i'), h('i')),
        h('main', { className: 'sk-card' }, logo(), h('div', {}, h('h1', {}, title), text && h('p', { className: 'bm-quiet' }, text)), ...inside)))
}

const note = (kind, ...inside) => h('div', { className: `bm-note ${kind === 'info' ? '' : `is-${kind}`}` }, icon(kind === 'info' ? 'info' : 'warn'), h('span', {}, ...inside))
const plainly = () => note('info', 'Someone else on your network could see what you type here, as this page isn’t encrypted. Use a password that you don’t use anywhere else, and never open this page to the internet.')

/// A password box with a way to see what was typed
function secret(given) {
    const input = named(h('input', { type: 'password', className: 'bm-input', ...given }))
    const show = h('button', { type: 'button', className: 'bm-link', 'aria-pressed': 'false', 'aria-label': 'Show what I typed', onclick: () => {
        const on = input.type === 'password'
        input.type = on ? 'text' : 'password'
        show.textContent = on ? 'Hide' : 'Show'
        show.setAttribute('aria-pressed', String(on))
    } }, 'Show')
    return { input, box: h('span', { className: 'sk-peek' }, input, show) }
}

/// A field with its label, and room in the label's row for what is wrong with it
function field(label, input, { hint, box = input, right } = {}) {
    named(input)
    const wrong = h('span', { className: 'sk-wrong', role: 'alert' }), help = hint && h('span', { className: 'sk-hint', id: `${input.id}-help` }, hint)
    if (hint) input.setAttribute('aria-describedby', help.id)
    const one = h('div', { className: 'bm-field' }, h('label', { htmlFor: input.id }, h('span', {}, label), wrong, right), box, help)
    one.wrong = text => { wrong.textContent = text ?? ''; input.setAttribute('aria-invalid', String(!!text)); if (text) input.focus() }
    input.addEventListener('input', () => { if (wrong.textContent) one.wrong('') })
    return one
}

const main = (label, more = {}) => h('button', { className: 'bm-btn is-main', ...more }, label)
const plain = (label, onclick, kind = '') => h('button', { type: 'button', className: `bm-btn ${kind}`, onclick }, label)
const link = (label, onclick) => h('button', { type: 'button', className: 'bm-link', onclick }, label)

function firstTime() {
    const show = main('Show the code', { type: 'button', onclick: async () => {
        show.disabled = true
        try { await ask('/api/setup/code', {}); form.hidden = false; show.hidden = true; code.focus() } catch (e) { toast(e.message, true); show.disabled = false }
    } })
    const code = h('input', { className: 'bm-input sk-digits', inputMode: 'numeric', autocomplete: 'one-time-code', placeholder: '123 456', maxLength: 9 })
    const digits = field('Six-digit code', code, { hint: 'On the dial pad’s screen, in two groups of three' })
    const password = secret({ autocomplete: 'new-password', maxLength: 200 }), word = field('A new password for this website', password.input, { box: password.box, hint: 'At least 8 letters or numbers' })
    const go = main('Set password')
    const form = h('form', { hidden: true, noValidate: true, onsubmit: async event => {
        event.preventDefault()
        const typed = code.value.replace(/\D/g, '')
        if (typed.length !== 6) return digits.wrong(typed.length ? typed.length < 6 ? `That’s ${typed.length} of the 6 digits` : 'That’s too many digits' : 'Type the six digits')
        if (password.input.value.length < 8) return word.wrong('Use at least 8')
        go.disabled = true
        try {
            await ask('/api/setup', { code: typed, password: password.input.value, zone: Intl.DateTimeFormat().resolvedOptions().timeZone })
            start()
        } catch (e) {
            go.disabled = false
            if (e.status === 403) return digits.wrong('That isn’t the code')
            toast(e.message, true)
            if (e.status === 410 || e.status === 429) { form.hidden = true; show.hidden = show.disabled = false }
        }
    } }, digits, word, go)
    door('Set up Softkey', 'First, a password for this website. The dial pad shows a six-digit code, so that only someone who can see it can do this.',
        state.pad ? null : note('warn', 'The dial pad isn’t plugged in, so there’s nowhere to show the code yet.'), show, form, plainly())
}

function signIn() {
    const password = secret({ autocomplete: 'current-password', maxLength: 200 }), go = main('Sign in'), help = h('p', { className: 'sk-hint', hidden: true, role: 'status' }, 'At the dial pad, press More, then About, then Password. It asks you to type a short code. Then open this page again to choose a new one.')
    const word = field('Password', password.input, { box: password.box, right: h('button', { type: 'button', className: 'bm-link', onclick: () => { help.hidden = !help.hidden } }, 'Forgot it?') })
    const form = h('form', { noValidate: true, onsubmit: async event => {
        event.preventDefault()
        if (!password.input.value) return word.wrong('Type your password')
        go.disabled = true
        try { await ask('/api/login', { password: password.input.value }); start() } catch (e) {
            go.disabled = false
            if (e.status === 403) { word.wrong('That isn’t the password'); password.input.select() } else toast(e.message, true)
        }
    } }, h('input', { type: 'text', autocomplete: 'username', value: 'softkey', hidden: true, readOnly: true }), word, help, go)
    door(`Sign in to ${state.name}`, null, form)
    password.input.focus()
}

// Wi-Fi

const STRENGTH = ['Weak', 'Fair', 'Good', 'Strong']

/// A list of networks that keeps itself up to date. `joined` is called once it is on one.
function wifiList(joined) {
    const box = h('div', { className: 'sk-wifi' }), told = h('p', { className: 'sk-hint', role: 'status', hidden: true })
    let open = null, last = '', waiting = false, stopped = false
    const join = async (name, password) => {
        try { await ask('/api/wifi/join', { name, password }); waiting = true; open = null; last = ''; look() } catch (e) { toast(e.message, true) }
    }
    const asking = place => {
        const password = secret({ autocomplete: 'off', maxLength: 63 }), name = h('input', { className: 'bm-input', maxLength: 32, autocapitalize: 'off', spellcheck: false })
        const form = h('form', { noValidate: true, onsubmit: event => { event.preventDefault(); join(place.other ? name.value : place.name, password.input.value) } },
            place.other && field('Name of the network', name), (place.locked || place.other) && field(place.other ? 'Password, if it has one' : `Password for ${place.name}`, password.input, { box: password.box }),
            h('div', { className: 'sk-row' }, main('Join'), plain('Cancel', () => { open = null; last = ''; look() })))
        setTimeout(() => (place.other ? name : place.locked ? password.input : form.querySelector('.is-main')).focus())
        return form
    }
    const draw = now => {
        const key = JSON.stringify([now.places, now.scanning, now.trying, now.wifi, now.kind, open])
        if (key === last) return
        last = key
        if (now.trying) return box.replaceChildren(h('p', { role: 'status' }, 'Joining. This takes up to half a minute.'))
        const places = [...now.places, { name: 'Another network', other: true }], focused = box.contains(document.activeElement) && document.activeElement.dataset.name
        box.replaceChildren(...places.flatMap(place => {
            const mine = place.name === now.wifi && now.kind === 'wifi', id = place.other ? '' : place.name
            const row = h('button', { type: 'button', 'data-name': id || 'other', 'aria-expanded': String(open === id), 'aria-disabled': place.cannot ? 'true' : null, onclick: () => { if (place.cannot) return; open = open === id ? null : id; last = ''; draw(now) } },
                icon(place.other ? 'plus' : 'wifi'), h('span', {}, place.name, place.other && h('small', { className: 'bm-quiet' }, 'One that hides its name'), mine && h('small', { className: 'sk-good' }, 'Connected'), place.cannot && h('small', {}, place.cannot)),
                !place.other && h('span', { className: 'bm-quiet' }, STRENGTH[place.strength]), !place.other && place.locked && icon('lock', 'Needs a password'))
            return open === id ? [row, asking(place)] : [row]
        }))
        if (!now.places.length) box.prepend(h('p', { className: 'bm-quiet' }, now.scanning ? 'Looking for networks. This takes a few seconds.' : 'No networks found nearby.'))
        if (focused && open === null) box.querySelector(`[data-name="${CSS.escape(focused)}"]`)?.focus()
    }
    const look = async () => {
        clearTimeout(box.timer)
        if (stopped || (box.shown && !box.isConnected)) return
        box.shown = box.isConnected
        try {
            const now = await ask('/api/wifi')
            draw(now)
            told.textContent = now.problem
            told.hidden = !now.problem
            told.className = now.problem ? 'sk-hint sk-bad' : 'sk-hint'
            if (waiting && !now.trying) { waiting = false; if (!now.problem) { stopped = true; return joined(now) } }
        } catch { if (waiting) { told.hidden = false; told.textContent = 'Softkey stopped answering here. If the dial pad now shows an address, it worked. Join your usual Wi-Fi and open that address.' } }
        box.timer = setTimeout(look, 1500)
    }
    ask('/api/wifi/look', {}).catch(() => {}).finally(look)
    return h('div', { className: 'sk-gap' }, told, box)
}

function wifiDoor() {
    door('Choose your Wi-Fi', 'Softkey joins the one you pick. This works without the internet.', wifiList(now => door('Softkey is on your Wi-Fi', `It has joined ${now.wifi}, and this hotspot is about to close.`,
        h('div', {}, h('p', {}, 'Join your usual Wi-Fi again, then open:'), h('p', { className: 'sk-big' }, h('a', { className: 'bm-link', href: `http://${now.address}/` }, now.address))), h('p', { className: 'bm-quiet' }, 'The dial pad shows this address too.'))))
}

// Where you are: #view, #view/thing or #view/thing/tab

const VIEWS = { home: ['Overview', homeView], keys: ['Keys', keysView], plugins: ['Plugins', pluginsView], activity: ['Activity', activityView], settings: ['Settings', settingsView] }
let view = 'home', chosen = null, tab = '', here = '', turn = 0, opened = null
const at = (...parts) => `#${parts.filter(Boolean).map(encodeURIComponent).join('/')}`
const open = (...parts) => { const to = at(...parts); if (to === here) draw(); else location.hash = to }

function route() {
    let parts = []
    try { parts = location.hash.slice(1).split('/').map(decodeURIComponent) } catch {}
    if (parts[0] === 'pages') parts[0] = 'keys'         // what it used to be called
    ;[view, chosen, tab] = VIEWS[parts[0]] ? [parts[0], parts[1] || null, parts[2] ?? ''] : ['home', null, '']
    here = location.hash
}

let leaving = null      // where to go once someone has said that it's fine to lose their changes
addEventListener('hashchange', async () => {
    if (location.hash === here || !state?.in) return
    if (changes()) {
        const asked = leaving !== null
        leaving = location.hash
        history.replaceState(null, '', here || '#home')
        if (asked) return
        const yes = await sure('Leave without saving?', 'What you changed here is lost.', 'Leave it', 'Keep editing'), to = leaving
        leaving = null
        if (!yes) return
        history.replaceState(null, '', to)
    }
    const before = view, had = chosen
    draft = {}
    found = null
    route()
    draw()
    load().then(freshen).catch(() => {})        // what was just drawn may be a few seconds old
    if (view !== before || (phone.matches && chosen !== had)) { scrollTo(0, 0); document.getElementById('main')?.focus({ preventScroll: true }) }
    else if (chosen && chosen !== had) document.querySelector('.sk-panel')?.focus()
    else if (had && !chosen) document.querySelector(`[data-f="${CSS.escape(had)}"]`)?.focus()
})
addEventListener('beforeunload', event => { if (changes()) event.preventDefault() })

// What has been changed and not saved yet. It is kept through a redraw.

let draft = {}, keepDraft = null, saving = false
const changes = () => !saving && Object.keys(draft).length > 0
function edit(name, value, was) {
    if (value === was) delete draft[name]; else draft[name] = value
    const bar = document.querySelector('.sk-savebar')
    if (bar) bar.hidden = !changes()
    document.body.classList.toggle('has-changes', changes())
}
/// The bar that appears once there is something to save. `save` says whether it was.
function saveBar(help, save) {
    keepDraft = async () => { saving = true; const done = await save(); saving = false; if (done) { draft = {}; draw() } }
    return h('div', { className: 'sk-savebar', role: 'group', 'aria-label': 'Changes', hidden: !changes() }, h('span', { className: 'sk-help' }, help),
        plain('Undo', () => { draft = {}; draw() }), main('Save changes', { type: 'button', onclick: event => { const button = event.target; button.disabled = true; keepDraft().finally(() => { button.disabled = false }) } }))
}
document.addEventListener('submit', event => event.preventDefault())

/// Doing something now and then, until the page is something else
function every(seconds, work) {
    const mine = turn
    const go = async () => {
        if (mine !== turn) return
        if (!document.hidden) try { await work() } catch {}
        if (mine === turn) setTimeout(go, seconds * 1000)
    }
    setTimeout(go, seconds * 1000)
}

/// Parts that are drawn again when there is news, without touching the rest or whatever has the focus
let parts = []
const part = render => {
    let node = render()
    parts.push(() => {
        const fresh = render()
        if (fresh.outerHTML === node.outerHTML || node.contains(document.activeElement)) return
        node.replaceWith(fresh)
        node = fresh
    })
    return node
}
const freshen = () => parts.forEach(one => one())

// The frame round everything

const padWords = () => all.pad ? 'Plugged in' : 'Not plugged in'
const liveWords = () => away ? [dot('bad'), 'Not answering'] : [dot('good'), 'Live']
const looks = plugin => plugin.on && (plugin.problem || plugin.alert)       // needs a look

function draw() {
    turn++
    parts = []
    const focused = document.activeElement?.dataset?.f ?? document.activeElement?.id, scroll = scrollY, inner = document.querySelector('.sk-panel')?.scrollTop
    const [title, make] = VIEWS[view], page = make(), small = phone.matches
    document.title = page.title && page.title !== title ? `${page.title} - ${all.name}` : `${title} - ${all.name}`
    document.body.className = `bm is-app ${small && page.grey !== false ? 'is-grey' : ''} ${pinned() && !small ? 'is-pinned' : ''} ${changes() ? 'has-changes' : ''}`
    const warning = h('div', { className: 'bm-note is-bad sk-away', id: 'away', role: 'status', hidden: true })
    const inside = h('main', { className: 'sk-main', id: 'main', tabIndex: -1 }, warning, page.body)
    const skip = h('a', { className: 'bm-btn sk-skip', href: '#main', onclick: event => { event.preventDefault(); inside.focus() } }, 'Skip to content')
    const go = (name, label = VIEWS[name][0]) => h('a', { href: at(name), 'data-f': `nav-${name}`, 'aria-current': name === view ? 'page' : null }, icon(name), h('span', {}, label))
    if (small) {
        const round = (name, label, to) => h(typeof to === 'string' ? 'a' : 'button', { className: 'bm-round', 'aria-label': label, title: label, ...(typeof to === 'string' ? { href: to } : { type: 'button', onclick: to }) }, icon(name))
        app.replaceChildren(skip, h('div', {}, h('header', { className: 'bm-mhead sk-head', style: 'padding-inline:12px' }, page.back ? round('back', 'Back', page.back) : h('i'), h('div', {}, h('h1', {}, page.title ?? title), page.below), page.right ? round(...page.right) : h('i')), inside),
            h('nav', { className: 'bm-dock sk-dock', 'aria-label': 'Main' }, go('home', 'Home'), go('keys'), go('plugins'), go('settings')))
    } else {
        const pin = h('button', { type: 'button', 'data-f': 'pin', 'aria-pressed': String(pinned()), onclick: () => { pinned(!pinned()); draw() } }, icon('pin'), pinned() ? 'Let the menu close' : 'Keep the menu open')
        app.replaceChildren(skip, h('header', { className: 'sk-bar' }, part(() => h('div', { className: 'sk-place', title: all.name }, dot(all.pad ? 'good' : 'warn'), h('span', { className: 'sk-clip' }, all.name))), h('a', { className: 'sk-app', href: at('home') }, icon('pad'), 'Softkey'),
            h('div', { className: 'sk-right' }, part(() => { const n = all.plugins.filter(looks).length; return h('span', {}, !all.pad ? [dot('warn'), 'Dial pad not plugged in'] : n ? h('a', { className: 'bm-link sk-row', href: at('plugins') }, dot('warn'), `${several(n, 'plugin')} ${n === 1 ? 'needs' : 'need'} a look`) : null) }),
                h('span', { 'data-live': '' }), link('Sign out', signOut))),
            h('nav', { className: 'sk-nav', 'aria-label': 'Main' }, go('home'), h('hr'), go('keys'), go('plugins'), go('activity'), h('hr'), go('settings'), pin), inside)
    }
    showAway()
    const again = focused && (document.querySelector(`[data-f="${CSS.escape(focused)}"]`) ?? document.getElementById(focused))
    if (again && again !== document.activeElement) again.focus({ preventScroll: true })
    scrollTo(0, scroll)
    if (inner) document.querySelector('.sk-panel')?.scrollTo(0, inner)
    // Often enough to notice that it has gone, or come back
    every(5, async () => { const now = await ask('/api/state'); if (now.pad !== all.pad) { await load(); freshen() } })
    if (page.ready) page.ready()
}
phone.addEventListener('change', () => { if (all && state?.in) draw() })

function pinned(set) {
    try { if (set !== undefined) localStorage.setItem('softkey-menu', set ? 'open' : ''); return localStorage.getItem('softkey-menu') === 'open' } catch { return false }
}
async function signOut() { await ask('/api/logout', {}).catch(() => {}); start() }

/// Ask before something that can't be undone. The buttons say what they do.
const sure = (title, text, yes, no, solid = 'is-bad is-solid') => new Promise(done => {
    let answer = false
    const go = h('button', { type: 'button', className: `bm-btn ${solid}`, onclick: () => { answer = true; finish() } }, yes), stay = h('button', { type: 'button', className: 'bm-btn', onclick: () => finish() }, no)
    const finish = () => { box.close(); box.remove(); done(answer) }      // at once, as the browser is slow to say that it closed
    const box = h('dialog', { className: 'bm-modal', 'aria-labelledby': 'asked', onclose: () => finish() }, h('h2', { className: 'bm-h', id: 'asked' }, title), h('p', { className: 'sk-long' }, text), h('div', { className: 'bm-actions' }, phone.matches ? [go, stay] : [stay, go]))
    document.body.append(box)
    box.showModal()
    stay.focus()
})

// The parts that differ between a computer and a phone. Each makes whichever is needed.

const heading = (title, right) => h('div', { className: 'bm-cardhead' }, h('h2', { className: 'bm-h' }, title), right)

let pageTitle = ''      // which a phone's page doesn't repeat
/// One subject: a card, or on a phone a rounded group with its name above
function group(title, right, ...inside) {
    if (phone.matches && title === pageTitle) title = ''
    if (!phone.matches) return h('section', { className: 'bm-card' }, title || right ? heading(title, right) : null, ...inside)
    return h('section', { className: 'sk-set' }, title || right ? h('div', { className: 'bm-insethead' }, h('h2', {}, title), right) : null, h('div', { className: 'bm-inset' }, ...inside))
}
const text = (...inside) => h('p', { className: phone.matches ? 'sk-para' : 'sk-text sk-long' }, ...inside)
const hint = (...inside) => h('p', { className: phone.matches ? 'sk-para sk-hint' : 'sk-hint sk-text' }, ...inside)
function facts(rows, flat) {
    rows = rows.filter(Boolean)
    if (!phone.matches) return h('dl', { className: 'bm-kv' }, rows.map(([name, ...value]) => [h('dt', {}, name), h('dd', {}, ...value)]))
    if (flat) return h('dl', {}, rows.map(([name, ...value]) => h('div', {}, h('dt', {}, name), h('dd', {}, ...value))))
    return h('dl', { className: 'sk-rows' }, rows.map(([name, ...value]) => h('div', { className: 'bm-insetrow' }, h('dt', {}, name), h('dd', { className: 'v' }, ...value))))
}
/// Things to do, as buttons or as blue rows, with the red one last
function actions(...list) {
    list = list.filter(Boolean)
    if (!phone.matches) return h('div', { className: 'sk-row' }, list.map(([label, work, bad]) => plain(label, work, bad ? 'is-bad' : '')))
    return list.map(([label, work, bad]) => h('button', { type: 'button', className: `bm-insetrow bm-act ${bad ? 'is-bad' : ''}`, onclick: work }, label))
}
const form = (...inside) => phone.matches ? inside : h('div', { className: 'sk-form' }, ...inside)

/// A field on a settings page. Long ones get a line of their own.
function setting(name, label, input, { hint, tall, box = input } = {}) {
    input.id = `set-${name}`
    if (!phone.matches) return field(label, input, { hint, box })
    const help = hint && h('small', { id: `${input.id}-help` }, hint)
    if (help) input.setAttribute('aria-describedby', help.id)
    return tall ? h('div', { className: 'bm-insetrow is-tall' }, h('label', { htmlFor: input.id }, label), box, help) : h('div', { className: 'bm-insetrow' }, h('label', { htmlFor: input.id }, label, help), box)
}
/// `changed` gets the new value as it is typed or chosen
const typed = (value, changed, more = {}) => h('input', { className: 'bm-input', value: value ?? '', oninput: event => changed(event.target.value), spellcheck: false, autocapitalize: 'off', ...more })
const pick = (options, value, changed) => h('select', { className: 'bm-input', onchange: event => changed(event.target.value) }, options.map(([id, words]) => h('option', { value: id, selected: id === value }, words)))
/// Acts at once
const toggle = (label, on, changed, help) => {
    const box = h('input', { type: 'checkbox', role: 'switch', className: 'bm-toggle', id: `sw-${label.replace(/\W/g, '')}`, checked: on, onchange: event => changed(event.target.checked, event.target) })
    return h('div', { className: phone.matches ? 'bm-insetrow' : 'sk-spread' }, h('label', { htmlFor: box.id }, label, help && h(phone.matches ? 'small' : 'div', { className: 'sk-hint' }, help)), h('span', { className: phone.matches ? 'v bm-check' : 'bm-check', style: 'justify-content:flex-end' }, box))
}
/// Waits for Save
const tick = (label, on, changed, help) => h('div', {}, h('label', { className: 'bm-check' }, h('input', { type: 'checkbox', checked: on, onchange: event => changed(event.target.checked) }), h('span', {}, label)), help && h('p', { className: 'sk-hint' }, help))

/// The panel at the side, or on a phone the whole page
function panel(title, back, ...inside) {
    const fresh = opened !== here.split('/')[1]
    opened = here.split('/')[1]
    return h('aside', { className: `bm-panel sk-panel ${fresh ? 'is-new' : ''}`, 'aria-label': title, tabIndex: -1 }, h('div', { className: 'bm-panelhead' }, h('span'), h('h2', { className: 'bm-title sk-clip' }, title), h('a', { className: 'sk-close', href: back, 'aria-label': 'Close', title: 'Close' }, icon('close'))), ...inside)
}
addEventListener('keydown', event => { if (event.key === 'Escape' && !phone.matches && chosen && ['keys', 'plugins'].includes(view) && !document.querySelector('dialog[open]')) open(view) })
const tabs = (label, list, now) => h('nav', { className: 'bm-seg', 'aria-label': label }, list.map(([name, words, drawing, to]) => h('a', { href: to, 'data-f': `tab-${name}`, 'aria-current': name === now ? 'page' : null }, icon(drawing), words)))
const empty = (title, words, button) => h('div', { className: 'bm-empty sk-empty' }, h('b', {}, title), h('p', {}, words), button)
/// The whole of a row opens it, though its name is the real link
const rowOpens = to => event => { if (!event.target.closest('a, button, input, label') && !String(getSelection())) location.hash = to }

/// Ticks that narrow a list. Within a group they mean "or", and between groups "and".
const narrowed = { keys: {}, plugins: {}, activity: {} }
function filters(items, groups, extra = []) {
    const on = narrowed[view], any = Object.values(on).some(set => set.size)
    const boxes = groups.map(([name, choices]) => h('details', { open: true }, h('summary', {}, name), choices.map(([label, fits]) => {
        const count = items.filter(fits).length, ticked = !!on[name]?.has(label)
        return h('label', { className: `bm-check ${count ? '' : 'is-off'}` }, h('input', { type: 'checkbox', 'data-f': `only-${label}`, checked: ticked, disabled: !count && !ticked, onchange: event => { (on[name] ??= new Set())[event.target.checked ? 'add' : 'delete'](label); draw() } }), `${label} (${count})`)
    })))
    const clear = any ? link('Clear filters', () => { narrowed[view] = {}; draw() }) : null
    const shown = items.filter(item => groups.every(([name, choices]) => !on[name]?.size || choices.some(([label, fits]) => on[name].has(label) && fits(item))))
    const column = [...boxes, clear || extra.length ? h('div', { className: 'links' }, clear, ...extra) : null]
    return { shown, any, column, clear }
}
// Pressing a heading sorts by it, then the other way, then not at all
const sorting = {}
const headings = (names, dots, numbers = []) => h('thead', {}, h('tr', {}, dots && h('th', { className: 'dotc' }, h('span', { className: 'sk-heard' }, 'State')), names.map(name => { const [by, down] = sorting[view] ?? []; return h('th', { scope: 'col', className: numbers.includes(name) ? 'num' : '', 'aria-sort': by === name ? (down ? 'descending' : 'ascending') : null },
    h('button', { type: 'button', 'data-f': `sort-${name}`, onclick: () => { sorting[view] = by !== name ? [name, false] : down ? null : [name, true]; draw() } }, name)) })))
function sorted(list, values) {
    const [by, down] = sorting[view] ?? []
    if (!values[by]) return list
    const compare = (a, b) => typeof a === 'number' ? a - b : String(a || '\uffff').localeCompare(String(b || '\uffff'), 'en-GB', { numeric: true })
    return [...list].sort((a, b) => compare(values[by](a), values[by](b)) * (down ? -1 : 1))
}
let filtersOpen = false
const phoneFilters = narrow => h('details', { className: 'sk-filters', open: filtersOpen || narrow.any, ontoggle: event => { filtersOpen = event.target.open } }, h('summary', { className: 'bm-btn', 'data-f': 'filters' }, icon('filter'), 'Filter'), h('div', { className: 'bm-inset bm-filter', style: 'padding-block:12px' }, ...narrow.column))

// The dial pad

const colour = name => { const [, r, g, b] = /#(..)(..)(..)/.exec(getComputedStyle(document.documentElement).getPropertyValue(name).trim()) ?? []; return [r, g, b].map(part => parseInt(part ?? '0', 16)) }

function paint(canvas, bytes, lit = true) {
    const pen = canvas.getContext('2d'), image = pen.createImageData(396, 162), colours = lit ? [colour('--sk-screen'), colour('--sk-ink')] : [colour('--sk-screen-off'), colour('--sk-ink-off')]
    for (let y = 0, spot = 0; y < 162; y++) for (let x = 0; x < 396; x++, spot += 4) {
        const [r, g, b] = colours[bytes[y * 50 + (x >> 3)] >> (7 - (x & 7)) & 1]
        image.data[spot] = r; image.data[spot + 1] = g; image.data[spot + 2] = b; image.data[spot + 3] = 255
    }
    pen.putImageData(image, 0, 0)
}

// Name, column, row, what is printed on it, and what it is called
const KEYS = [['volumeUp', 0, 0, '+', 'Volume up'], ['volumeDown', 0, 1, '−', 'Volume down'], ['mute', 0, 3, icon('mute'), 'Mute'],
    ...['1', '2', '3', '4', '5', '6', '7', '8', '9', '*', '0', '#'].map((key, i) => [key, 1 + i % 3, Math.floor(i / 3), key, { '*': 'Star', '#': 'Hash' }[key] ?? key, { 2: 'ABC', 3: 'DEF', 4: 'GHI', 5: 'JKL', 6: 'MNO', 7: 'PQRS', 8: 'TUV', 9: 'WXYZ' }[key]]),
    ['up', 4, 0, icon('up'), 'Up'], ['ok', 4, 1, icon('dot'), 'Centre key, goes home'], ['down', 4, 2, icon('down'), 'Down'], ['call', 4, 3, icon('call'), 'Call']]

/// Drawn from measurements, as shares of the whole, so it can be any size. `screen` is what goes on it, and `button` finishes each key.
function dialPad(screen, button, small) {
    const step = phone.matches && !small ? 49 : 44, key = step - 10, W = 380, H = 204 + step * 3 + key + 24
    const place = (one, x, y, w, h, W1 = W, H1 = H) => { one.style.left = `${x / W1 * 100}%`; one.style.top = `${y / H1 * 100}%`; one.style.width = `${w / W1 * 100}%`; one.style.height = `${h / H1 * 100}%`; return one }
    // The part that can be pressed is larger than the part that is seen
    const make = (name, face, label, letters, [x, y, w, h], [ox, oy, ow, oh], soft) => {
        const seen = place(h2('span', {}, typeof face === 'string' ? face : face.cloneNode(true), letters && h2('small', {}, letters)), x - ox, y - oy, w, h, ow, oh)
        const one = place(h2('button', { type: 'button', className: soft ? 'soft' : '', 'aria-label': label, 'data-key': name, 'data-f': `pad-${name}` }, seen), ox, oy, ow, oh)
        button(one, name, seen)
        return one
    }
    const pad = h2('div', { className: `sk-pad ${small ? 'is-small' : ''}` }, h2('div'), place(screen, 26, 20, 328, 134),
        [1, 2, 3, 4].map(n => make(`soft${n}`, '', `Soft key ${n}`, '', [40 + 82 * (n - 1), 164, 54, 13], [26 + 82 * (n - 1), 156, 82, 42], true)),
        KEYS.map(([name, column, row, face, label, letters]) => { const x = [22, 96, 162, 228, 304][column], w = column % 4 ? 58 : 54, y = 204 + step * row; return make(name, face, label, letters, [x, y, w, key], [x - 4, y - 5, w + 8, step]) }))
    pad.style.aspectRatio = `${W} / ${H}`
    pad.firstChild.style.height = `${188 / H * 100}%`
    return pad
}
const h2 = h        // inside dialPad(), h is a height

let press = () => {}

/// What the real one is showing, with keys that work
function livePad() {
    const canvas = h('canvas', { width: 396, height: 162, role: 'img', 'aria-label': 'The dial pad’s screen' }), mine = turn
    let frame = 0, timer, looking = false
    const look = async () => {
        clearTimeout(timer)
        if (looking || mine !== turn) return
        looking = true
        try {
            if (!document.hidden) {
                const reply = await ask(`/api/screen?since=${frame}`)
                if (reply.status === 200) {
                    const lit = reply.headers.get('X-Lit') === '1'
                    frame = Number(reply.headers.get('X-Frame'))
                    paint(canvas, new Uint8Array(await reply.arrayBuffer()), lit)
                }
            }
        } catch {}
        looking = false
        if (mine === turn) timer = setTimeout(look, away ? 2000 : 300)
    }
    press = async key => { try { await ask('/api/key', { key }); setTimeout(look, 40) } catch (e) { toast(e.message, true) } }
    setTimeout(look)
    return dialPad(canvas, (button, name) => { button.onclick = () => press(name) })
}

const FROM_KEYBOARD = { ArrowUp: 'up', ArrowDown: 'down', Enter: 'ok', Escape: 'soft1' }
addEventListener('keydown', event => {
    if (view !== 'home' || !state?.in || event.ctrlKey || event.metaKey || event.altKey || event.repeat || event.target.closest?.('input, select, textarea, dialog, button, a, summary, [role=slider]')) return
    const key = /^[0-9*#]$/.test(event.key) ? event.key : FROM_KEYBOARD[event.key], button = key && document.querySelector(`[data-key="${CSS.escape(key)}"]`)
    if (!button) return
    event.preventDefault()
    button.classList.add('down')
    setTimeout(() => button.classList.remove('down'), 120)
    press(key)
})

// The graph of how warm the chip is, with how the network was below it

const RANGES = [['live', 'Live', 2], ['hour', '1h', 15], ['day', '1D', 60]]
let range = null

/// What to say about the network: whether it was lost, or weak, and when
function linkWords(link, step, into, present) {
    const runs = [], cable = link.includes('c'), what = cable && !/[gw]/.test(link) ? 'cable' : 'Wi-Fi'
    for (let i = 0; i < link.length; i++) if (runs.at(-1)?.is === link[i]) runs.at(-1).n++; else runs.push({ is: link[i], n: 1, from: i })
    const started = run => clockTime((link.length - 1 - run.from) * step + into), length = run => run.n < 2 ? 'briefly' : `for about ${lasting(run.n * step)}`
    const say = (is, state, word) => {
        const those = runs.filter(run => run.is === is), last = those.at(-1)
        if (!last) return null
        return h('span', {}, dot('', state), present === is && last.from + last.n === link.length ? `${word} since ${started(last)}` : those.length > 1 ? `${word} ${those.length} times, last at ${started(last)}` : `${word} ${length(last)} at ${started(last)}`)
    }
    const end = present
    return { runs, what, words: [end === 'g' || end === 'c' ? h('span', {}, dot('', 'is-strip-good'), 'Connected now') : null, say('l', 'is-bad', 'Lost'), say('w', 'is-strip-warn', 'Weak'), link.includes('-') ? h('span', {}, dot(), 'No readings where it’s empty') : null] }
}

const LINKS = { c: 'Cable connected', g: 'Wi-Fi good', w: 'Wi-Fi weak', l: 'No network' }

function graph(data, range) {
    const { degrees, link, step, into, now } = data, n = degrees.length, there = degrees.filter(one => one !== null)
    const age = i => (n - 1 - i) * step + (i === n - 1 ? 0 : into)
    const spots = { live: 6, hour: phone.matches ? 4 : 7, day: phone.matches ? 4 : 7 }[range], times = [...Array(spots).keys()].map(i => i === spots - 1 ? 'Now' : clockTime((n - 1) * step * (1 - i / (spots - 1))))
    const linked = linkWords(link, step, into, now)
    const strip = [h('span', { style: 'white-space:nowrap' }, linked.what === 'cable' ? 'Cable' : 'Wi-Fi'), h('div', { className: 'bm-strip sk-strip', 'aria-hidden': 'true' }, linked.runs.map(run => { const one = h('i', { className: { l: 'n', w: 'p', '-': 'u' }[run.is] ?? '' }); one.style.flex = run.n; return one })), h('span'), h('div', { className: 'sk-states' }, linked.words)]
    if (!there.length) return [text(h('span', { className: 'bm-quiet' }, all.degrees === undefined ? 'This board doesn’t measure its own temperature.' : 'No readings in this time.')), h('div', { className: 'sk-graph' }, ...strip)]

    // A round scale with four to six lines, that never pretends to start from zero
    const least = Math.min(...there), most = Math.max(...there), gap = most - least > 18 ? 10 : 5
    let low = Math.floor((least - 1) / gap) * gap, high = Math.ceil((most + 1) / gap) * gap
    while (high - low < gap * 4) if (high - most < least - low) high += gap; else low -= gap
    const rows = (high - low) / gap
    const x = i => i / (n - 1) * 1000, y = value => (high - value) / (high - low) * 100
    let line = '', area = ''
    for (let i = 0; i < n; i++) {
        if (degrees[i] === null) continue
        let end = i
        while (end + 1 < n && degrees[end + 1] !== null) end++
        const points = []
        for (let j = i; j <= end; j++) points.push(`${x(j).toFixed(1)} ${y(degrees[j]).toFixed(2)}`)
        line += `M${points.join('L')}${i === end ? 'h.1' : ''}`
        area += `M${x(i).toFixed(1)} 100L${points.join('L')}L${x(end).toFixed(1)} 100Z`
        i = end
    }
    const grid = [...Array(rows + 1).keys()].map(i => `M0 ${(i * 100 / rows).toFixed(2)}H1000`).join('') + [...Array(spots).keys()].map(i => `M${(i * 1000 / (spots - 1)).toFixed(1)} 0V100`).join('')
    const mark = h('i'), tip = h('div', { className: 'bm-tip' }), cursor = h('div', { className: 'sk-at', hidden: true }, mark, tip)
    let spot = n - 1
    const words = i => [clockTime(age(i), range === 'live'), degrees[i] === null ? 'No reading' : `Chip ${degrees[i].toFixed(1)}°C`, LINKS[link[i]] ?? 'Network not known']
    const point = i => {
        spot = Math.min(Math.max(i, 0), n - 1)
        cursor.hidden = false
        cursor.style.left = `${x(spot) / 10}%`
        cursor.classList.toggle('is-left', spot > n * .6)
        mark.hidden = degrees[spot] === null
        if (!mark.hidden) mark.style.top = `${y(degrees[spot])}%`
        tip.replaceChildren(...words(spot).map(one => h('span', {}, one)))
        plot.setAttribute('aria-valuenow', spot)
        plot.setAttribute('aria-valuetext', words(spot).join(', '))
        pointing = spot
    }
    const leave = () => { cursor.hidden = true; pointing = null }
    const from = event => { const box = plot.getBoundingClientRect(); point(Math.round((event.clientX - box.left) / box.width * (n - 1))) }
    const plot = h('div', { className: 'sk-plot', tabIndex: 0, role: 'slider', 'data-f': 'plot', 'aria-label': 'Chip temperature. Left and right move through it.', 'aria-valuemin': 0, 'aria-valuemax': n - 1, 'aria-valuenow': spot, 'aria-valuetext': words(spot).join(', '),
        onpointermove: from, onpointerdown: from, onpointerleave: leave, onblur: leave, onkeydown: event => {
            const to = { ArrowLeft: spot - Math.ceil(n / 60), ArrowRight: spot + Math.ceil(n / 60), Home: 0, End: n - 1 }[event.key]
            if (to === undefined) return
            event.preventDefault()
            point(to)
        } }, svg('svg', { viewBox: '0 0 1000 100', preserveAspectRatio: 'none', 'aria-hidden': 'true' }, svg('defs', {}, svg('linearGradient', { id: 'sk-heat', x1: 0, x2: 0, y1: 0, y2: 1 }, svg('stop', { offset: 0 }), svg('stop', { offset: 1 }))),
            svg('path', { class: 'grid', d: grid }), svg('path', { class: 'area', d: area }), svg('path', { class: 'line', d: line })), cursor)
    if (pointing !== null) point(pointing)
    const latest = degrees.at(-1) ?? degrees.at(-2)
    return [h('div', { className: 'sk-graph' }, h('div', { className: 'sk-axis', 'aria-hidden': 'true' }, [...Array(rows + 1).keys()].map(i => h('span', {}, i ? high - i * gap : '°C'))), plot, h('i'), h('div', { className: 'sk-times', 'aria-hidden': 'true' }, times.map((one, i) => { const words = h('span', {}, one); words.style.left = `${i * 100 / (spots - 1)}%`; return words })), ...strip),
        h('p', { className: 'sk-hint' }, `${latest === null ? '' : `Now ${Math.round(latest)}°C. `}Lowest ${Math.round(least)}°C, highest ${Math.round(most)}°C. Read on the board since it started ${since(data.up)}, and lost when it restarts.`)]
}
let pointing = null

/// The graph's own card, which asks for its readings and keeps up
function warmth() {
    const box = h('div', { className: 'sk-gap' }, h('div', { className: 'sk-soft', role: 'status', 'aria-label': 'Fetching the readings' })), mine = turn
    range ??= (all.about.seconds ?? 0) < 3600 ? 'live' : all.about.seconds < 21600 ? 'hour' : 'day'
    let timer
    const look = async () => {
        clearTimeout(timer)
        if (mine !== turn) return
        const now = range
        if (!document.hidden) try {
            const data = await ask(`/api/history?range=${now}`)
            if (mine !== turn || now !== range) return
            const focused = box.contains(document.activeElement)
            box.replaceChildren(...graph(data, now))
            if (focused) { const kept = pointing; box.querySelector('.sk-plot')?.focus({ preventScroll: true }); if (kept !== null) pointing = kept }
        } catch { if (!box.querySelector('.sk-graph')) box.replaceChildren(h('p', { className: 'bm-quiet' }, 'The readings couldn’t be fetched.')) }
        timer = setTimeout(look, RANGES.find(([name]) => name === now)[2] * 1000)
    }
    const choose = h('div', { className: phone.matches ? 'bm-blocks' : 'bm-range', role: 'group', 'aria-label': 'How long' }, RANGES.map(([name, label]) => h('button', { type: 'button', 'data-f': `range-${name}`, 'aria-label': { live: 'Live, the last five minutes', hour: 'The last hour', day: 'The last day' }[name], 'aria-pressed': String(name === range),
        onclick: event => { range = name; pointing = null; for (const one of choose.children) one.setAttribute('aria-pressed', String(one === event.target)); look() } }, label)))
    look()
    return { box, choose }
}

// Overview

const signal = () => all.signal === undefined ? '' : `, ${['weak', 'fair', 'good', 'strong'][all.signal]} signal`
const network = () => { const { kind, wifi } = all.network; return kind === 'wired' ? ['Network', 'Cable'] : kind === 'wifi' ? ['Wi-Fi', wifi + signal()] : ['Network', h('span', { className: 'sk-bad' }, 'Not connected')] }
const share = (used, whole) => whole ? `${Math.max(used ? 1 : 0, Math.round(used / whole * 100))}%` : '-'
const keyName = slot => slot.startsWith('soft') ? `Soft key ${slot[4]}` : `More, then ${slot}`
const pageName = page => { const [id, name] = page.split('/'), plugin = all.plugins.find(one => one.id === id); return plugin?.pages.find(one => one.id === name)?.name ?? page }
const pluginState = plugin => !plugin.on ? ['', 'Off'] : plugin.problem ? ['bad', 'Stopped'] : plugin.alert ? ['warn', plugin.alert] : plugin.running ? ['good', 'Working'] : ['busy', 'Starting']
const board = () => svg('svg', { width: 52, height: 28, viewBox: '0 0 52 28', class: 'sk-board', 'aria-hidden': 'true' }, ...[['a', .5, .5, 51, 27, 3], ['b', 4, 6, 13, 16, 0], ['c', 21, 8, 11, 12, 1], ['d', 36, 5, 12, 7, 1]].map(([name, x, y, width, height, rx]) => svg('rect', { class: name, x, y, width, height, rx })), svg('path', { class: 'e', d: 'M36 17h12M36 21h12' }))

const tiles = () => h('div', { className: 'sk-tiles' }, all.plugins.map(plugin => { const [state, words] = pluginState(plugin); return h('a', { className: `bm-tile ${{ good: 'is-good', bad: 'is-warn', warn: 'is-warn', busy: 'is-on' }[state] ?? ''}`, href: at('plugins', plugin.id) }, h('span', {}, icon(symbol(plugin.symbol))), h('span', {}, plugin.name, h('br'), h('span', { className: 'bm-quiet' }, words))) }))
const times = one => one.times > 1 ? ` (${one.times} times)` : ''
function happened(list) {
    if (!list.length) return empty('Nothing yet', 'Alerts, plugin problems, Wi-Fi changes, updates and restarts are listed here.')
    if (phone.matches) return h('div', {}, list.map(one => h('div', { className: 'bm-story sk-long' }, h('span', {}, one.text, times(one)), h('small', {}, one.from ? `${one.from}, ` : '', ago(one.ago)))))
    return h('div', { className: 'sk-happened' }, list.map(one => h('div', {}, dot(one.state), h('span', { className: 'sk-long' }, one.text, times(one), one.from && h('span', { className: 'bm-quiet' }, `, ${one.from}`)), ago(one.ago))))
}

async function restart() {
    if (!await sure('Restart Softkey?', 'The dial pad and this website stop for a few seconds. Anyone signed in has to sign in again. The graph and the activity list start afresh.', 'Restart it', 'Leave it running')) return
    await ask('/api/restart', {}).catch(() => {})
    restarting()
}
let lookForUpdate = false
const checkForUpdate = () => { lookForUpdate = true; open('settings', 'updates') }

function homeView() {
    const about = all.about, see = to => h('a', { className: 'bm-link', href: at(to) }, 'See all', h('span', { className: 'sk-heard' }, ` ${VIEWS[to][0].toLowerCase()}`))
    const rows = short => [
        !short && ['Dial pad', h('span', { className: all.pad ? '' : 'sk-warn' }, padWords())], ['Address', all.network.address || '-'], network(), ['Up for', lasting(all.about.seconds ?? 0)],
        !short && ['Time set', all.about.timeAgo == null ? h('span', { className: 'sk-warn' }, 'Not yet') : since(all.about.timeAgo)], ['Version', all.version]]
    const metrics = () => h('div', { className: 'sk-pads' }, [['Chip', all.degrees === undefined ? '-' : `${Math.round(all.degrees)}°C`], ['Memory', share(all.about.totalMemory - all.about.freeMemory, all.about.totalMemory)], ['Storage', share(all.about.storageUsed, all.about.storage)]]
        .map(([name, value]) => h('div', {}, h('div', { className: 'bm-label' }, name), value)))
    const heat = warmth()
    every(10, async () => { await load(); await loadEvents(); freshen() })
    const padNote = () => all.pad ? h('i', { hidden: true }) : note('warn', `${all.padRemark && all.padRemark !== 'Unplugged' ? all.padRemark : 'The dial pad isn’t plugged in'}. The keys here still work.`)
    if (phone.matches) {
        const flat = (title, right, ...inside) => h('section', { className: 'sk-flat' }, h('div', {}, h('h2', {}, title), right), ...inside)
        return { title: all.name, grey: false, right: ['activity', 'Activity', at('activity')],
            below: part(() => h('div', { className: 'bm-label' }, away ? liveWords() : [dot(all.pad ? 'good' : 'warn'), all.pad ? 'Plugged in and online' : 'Dial pad not plugged in'])),
            body: [part(padNote), livePad(), flat('This board', link('Check for updates', checkForUpdate), part(() => facts(rows(true), true)), h('p', { style: 'height:8px' }), part(metrics)),
                flat('Chip temperature', part(() => h('span', { style: 'color:var(--bm-text-1)' }, all.degrees === undefined ? '' : `${Math.round(all.degrees)}°C`)), heat.box, heat.choose),
                flat('Plugins', see('plugins'), part(tiles)), flat('Recent activity', see('activity'), part(() => happened(events.events.slice(0, 4))))] }
    }
    const keys = () => {
        const used = SLOTS.map(slot => [slot, all.keys[slot]]).filter(([, page]) => page)
        return !used.length ? empty('No keys set', 'Choose what each one opens.') : h('table', { className: 'bm-table' }, h('thead', {}, h('tr', {}, h('th', { scope: 'col' }, 'Key'), h('th', { scope: 'col' }, 'Opens'))),
            h('tbody', {}, used.map(([slot, page]) => h('tr', {}, h('td', {}, keyName(slot)), h('td', { style: 'color:var(--bm-text-1);white-space:normal;overflow-wrap:anywhere' }, pageName(page))))))
    }
    return { body: h('div', { className: 'sk-overview' }, h('div', { className: 'sk-gap' },
        h('section', { className: 'bm-card' }, h('div', { className: 'sk-facts1' }, board(), h('div', {}, h('h1', { className: 'bm-title sk-long' }, all.name), h('div', { className: 'bm-quiet' }, about.board ?? ''))),
            part(() => facts(rows())), part(metrics), h('button', { type: 'button', className: 'bm-btn is-line is-wide', onclick: checkForUpdate }, 'Check for updates')),
        h('section', { className: 'bm-card' }, heading('Quick actions'), all.network.hasWifi && h('div', {}, h('a', { className: 'bm-link', href: at('settings', 'network') }, all.network.wifi ? 'Change Wi-Fi' : 'Choose Wi-Fi')), h('div', {}, h('a', { className: 'bm-link', href: at('plugins', '+') }, 'Add a plugin')), h('div', {}, link('Restart Softkey', restart)))),
    h('div', { className: 'sk-gap' }, h('div', { className: 'sk-pair' },
        h('section', { className: 'bm-card' }, heading('Showing now', h('span', { className: 'bm-quiet' }, 'Click a key to press it')), part(padNote), livePad()),
        h('section', { className: 'bm-card' }, heading('What the keys open', h('a', { className: 'bm-link', href: at('keys') }, 'Change')), part(keys))),
    h('section', { className: 'bm-card' }, heading('Chip temperature', heat.choose), heat.box),
    h('div', { className: 'sk-pair is-even' }, h('section', { className: 'bm-card' }, heading('Plugins', see('plugins')), part(tiles)), h('section', { className: 'bm-card' }, heading('Recent activity', see('activity')), part(() => happened(events.events.slice(0, 5))))))) }
}

// Keys

// In the order they're found on the dial pad. An object would put the numbers first.
const SLOTS = ['soft1', 'soft2', 'soft3', ...'123456789']
const canChoose = key => SLOTS.includes(key)

/// The drawing, for choosing a key instead of pressing it
function keyChooser(small) {
    const screen = h('div', { className: 'sk-shows', role: 'status' })
    const show = key => {
        const name = canChoose(key) ? keyName(key) : key === 'soft4' ? 'Soft key 4' : null
        screen.replaceChildren(...name ? [h('span', {}, name), h('b', { className: 'sk-clip' }, key === 'soft4' ? 'More' : all.keys[key] ? pageName(all.keys[key]) : 'Nothing')] : [h('b', {}, 'Choose a key'), h('span', {}, 'A dot means it opens something')])
    }
    show(chosen)
    return dialPad(screen, (button, name, seen) => {
        if (!canChoose(name)) { button.disabled = true; return }
        if (all.keys[name]) seen.classList.add('used')
        button.setAttribute('aria-pressed', String(name === chosen))
        button.setAttribute('aria-label', `${keyName(name)}, ${all.keys[name] ? `opens ${pageName(all.keys[name])}` : 'opens nothing'}`)
        button.onclick = () => open('keys', name)
        button.onpointerenter = button.onfocus = () => show(name)
        button.onpointerleave = button.onblur = () => show(chosen)
    }, small)
}

function keyPanel(slot) {
    const saved = all.keys[slot] ?? '', now = draft.page ?? saved, where = page => SLOTS.find(one => one !== slot && all.keys[one] === page)
    const choice = (page, name) => { const other = page && where(page); return h('label', { className: 'bm-check' }, h('input', { type: 'radio', name: 'page', value: page, 'data-f': `opens-${page}`, checked: page === now, onchange: () => { edit('page', page, saved); draw() } }), h('span', {}, name), other ? h('span', { className: 'bm-quiet' }, `on ${keyName(other)}`) : null) }
    const on = all.plugins.filter(plugin => plugin.on && plugin.pages.length), moving = now && now !== saved && where(now)
    const preview = h('div', { className: 'sk-pictures', style: phone.matches ? 'padding-block:12px' : '' })
    if (now) picture(now.split('/')[0], { id: now.split('/')[1], name: pageName(now) }, box => preview.replaceChildren(box))
    return [group('What it opens', null, h('div', { className: 'sk-radio', role: 'radiogroup', 'aria-label': `What ${keyName(slot)} opens` }, choice('', 'Nothing'), on.map(plugin => plugin.pages.map(page => choice(`${plugin.id}/${page.id}`, page.name === plugin.name || plugin.pages.length > 1 ? page.name : `${plugin.name}: ${page.name}`)))),
        hint(moving ? `It moves here from ${keyName(moving)}.` : 'These come from the plugins that are on.')), now ? group('How it looks now', null, preview) : null,
    saveBar(`${keyName(slot)}`, () => act(() => ask('/api/keys', { ...(moving && { [moving]: '' }), [slot]: draft.page })))]
}

function keysView() {
    if (chosen && !canChoose(chosen)) chosen = null
    const slots = SLOTS.map(slot => [slot, all.keys[slot] ?? '']), from = page => page ? all.plugins.find(one => one.id === page.split('/')[0])?.name : ''
    if (phone.matches) {
        if (chosen) return { title: keyName(chosen), back: at('keys'), body: keyPanel(chosen) }
        const rows = list => list.map(([slot, page]) => h('a', { className: `bm-insetrow is-more ${page ? '' : 'is-off'}`, href: at('keys', slot), 'data-f': slot }, h('span', {}, slot.startsWith('soft') ? keyName(slot) : `Number ${slot}`), h('span', { className: 'v' }, page ? pageName(page) : 'Nothing')))
        return { below: h('div', { className: 'bm-label' }, 'What each one opens'), body: [keyChooser(), h('p', { style: 'height:8px' }),
            group('Under the screen', null, rows(slots.slice(0, 3)), h('div', { className: 'bm-insetrow is-off' }, h('span', {}, 'Soft key 4'), h('span', { className: 'v' }, 'More'))), group('After pressing More', null, rows(slots.slice(3)))] }
    }
    const narrow = filters(slots, [['Status', [['Opens something', ([, page]) => page], ['Opens nothing', ([, page]) => !page]]], ['Where', [['Under the screen', ([slot]) => slot.startsWith('soft')], ['After pressing More', ([slot]) => !slot.startsWith('soft')]]]], [h('a', { className: 'bm-link', href: at('plugins') }, 'Turn on more plugins')])
    return { body: h('div', { className: 'sk-list' }, h('div', { className: 'bm-filter' }, h('h1', { className: 'bm-title' }, 'Keys'), keyChooser(true), ...narrow.column),
        h('div', {}, h('p', { className: 'bm-quiet' }, `${narrow.shown.length} of ${slots.length} keys. Soft key 4 always opens More.`), h('div', { className: 'sk-over' }, h('table', { className: 'bm-table' }, headings(['Key', 'Opens', 'From']),
            h('tbody', {}, sorted(narrow.shown, { Key: ([slot]) => SLOTS.indexOf(slot), Opens: ([, page]) => page && pageName(page), From: ([, page]) => from(page) }).map(([slot, page]) => h('tr', { 'aria-selected': slot === chosen ? 'true' : null, className: page ? '' : 'is-off', onclick: rowOpens(at('keys', slot)) }, h('td', {}, h('a', { className: 'sk-name', href: at('keys', slot), 'data-f': slot }, keyName(slot))), h('td', {}, page ? pageName(page) : '-'), h('td', {}, from(page) || '-'))))))),
        chosen ? panel(keyName(chosen), at('keys'), keyPanel(chosen)) : (opened = null)) }
}

// Plugins

let found = null        // a plugin that has been looked at, and not added yet

/// A page as it looks now. One that hasn't been open yet is drawn when it's first asked for.
async function picture(id, page, show, tries = 4) {
    const mine = turn, reply = await ask(`/api/plugin/picture?id=${encodeURIComponent(id)}&page=${encodeURIComponent(page.id)}`).catch(() => null)
    if (mine !== turn) return
    if (reply?.status !== 200) { if (tries) setTimeout(() => { if (mine === turn) picture(id, page, show, tries - 1) }, 600); return }
    const canvas = h('canvas', { width: 396, height: 162, role: 'img', 'aria-label': `How ${page.name} looks now` })
    paint(canvas, new Uint8Array(await reply.arrayBuffer()))
    show(h('figure', {}, canvas, h('figcaption', { className: 'bm-label' }, page.name)))
}

/// What it says about itself, before turning it on or adding it
function says(plugin) {
    const hosts = plugin.reaches ?? plugin.hosts.map(host => host.startsWith('setting:') ? 'whatever you put in its settings' : host), keys = { volumeUp: 'volume up', volumeDown: 'volume down', mute: 'mute' }
    return group('What it can use', null, (plugin.uses.length ? plugin.uses : ['It doesn’t say what it uses']).map(use => text(use)),
        text(plugin.hosts.length ? `It can only reach: ${hosts.length ? [...new Set(hosts)].join(', ') : 'nothing yet, until its settings are filled in'}. Softkey makes sure of that.` : 'It can’t reach the network at all. Softkey makes sure of that.'),
        plugin.everywhere.length ? text(`It wants these keys from any page: ${plugin.everywhere.map(key => keys[key]).join(', ')}.`) : null)
}

const redrawSoon = id => setTimeout(async () => { if (view !== 'plugins' || chosen !== id || changes()) return; await load().catch(() => {}); if (view === 'plugins' && chosen === id && !changes()) draw() }, 700)

function pluginOverview(plugin) {
    const [state, words] = pluginState(plugin), pictures = h('div', { className: 'sk-pictures', style: phone.matches ? 'padding-block:12px' : '' })
    if (plugin.running) for (const page of plugin.pages) picture(plugin.id, page, box => { pictures.append(box); shown.hidden = false })
    const shown = group('Its pages now', null, pictures)
    shown.hidden = true
    const remove = async () => {
        if (await sure(`Remove ${plugin.name}?`, 'Its settings, and anything it was keeping, go too. You’d have to add it again to get it back.', 'Remove it', 'Keep it') && await act(() => ask('/api/plugin/remove', { id: plugin.id }), `${plugin.name} removed`)) open('plugins')
    }
    return [plugin.problem ? note('bad', `${plugin.problem}${/[.?!]$/.test(plugin.problem) ? '' : '.'}${plugin.problem.startsWith('Not started') ? '' : ' Softkey tries it again by itself, and everything else carries on.'}`) : plugin.on && plugin.alert ? note('warn', plugin.alert) : null,
        group('', null, toggle('Use this plugin', plugin.on, (on, box) => act(() => ask('/api/plugin/switch', { id: plugin.id, on }), `${plugin.name} is ${on ? 'on' : 'off'}`).then(done => { if (!done) box.checked = !on; else { draw(); redrawSoon(plugin.id) } }), plugin.summary),
            facts([['State', dot(state), ' ', plugin.problem ? 'Stopped' : words], plugin.on && ['Opens with', plugin.pages.map(page => page.slot && keyName(page.slot)).filter(Boolean).join(', ') || 'Nothing yet'], ['Version', plugin.version || '-'], ['Made by', plugin.author || '-'], ['Came from', plugin.builtIn ? 'Softkey' : plugin.source || '-'], plugin.running && ['Memory', `${Math.round(plugin.memory / 1024)} KB of 1024`]])),
        shown, says(plugin),
        plugin.on || !plugin.builtIn ? group(phone.matches ? '' : 'Actions', null, actions(plugin.on && ['Restart this plugin', () => act(() => ask('/api/plugin/restart', { id: plugin.id }), `${plugin.name} restarted`).then(() => { draw(); redrawSoon(plugin.id) })], !plugin.builtIn && ['Remove this plugin', remove, true])) : null]
}

function pluginSettings(plugin) {
    const value = one => draft[`s:${one.key}`] ?? one.value ?? '', set = one => text => edit(`s:${one.key}`, text, one.kind === 'secret' ? '' : one.value ?? '')
    const input = one => {
        const name = `${plugin.id}-${one.key}`
        if (one.kind === 'toggle') return tick(one.label, value(one) === 'true', on => set(one)(String(on)), one.hint)
        if (one.kind === 'choice') return setting(name, one.label, pick(one.options.map(option => [option, option]), value(one), set(one)), { hint: one.hint })
        if (one.kind === 'lines') return setting(name, one.label, h('textarea', { className: 'bm-input', value: value(one), oninput: event => set(one)(event.target.value), spellcheck: false, autocapitalize: 'off' }), { hint: one.hint, tall: true })
        if (one.kind !== 'secret') return setting(name, one.label, typed(value(one), set(one)), { hint: one.hint, tall: true })
        const password = secret({ autocomplete: 'off', value: draft[`s:${one.key}`] ?? '', placeholder: one.isSet ? 'Saved. Type to replace it' : '', oninput: event => set(one)(event.target.value) }), box = setting(name, one.label, password.input, { hint: one.hint, tall: true, box: password.box })
        if (one.isSet) box.append(h('div', {}, link(`Clear ${one.label.toLowerCase()}`, async () => { if (await sure(`Clear ${one.label.toLowerCase()}?`, `${plugin.name} can’t use it until you type it again.`, 'Clear it', 'Keep it') && await act(() => ask('/api/plugin/settings', { id: plugin.id, values: { [one.key]: '' } }), 'Cleared')) { draw(); redrawSoon(plugin.id) } })))
        return box
    }
    const slots = [['', 'Nothing'], ...SLOTS.map(slot => [slot, `${keyName(slot)}${all.keys[slot] && !all.keys[slot].startsWith(`${plugin.id}/`) ? `, now ${pageName(all.keys[slot])}` : ''}`])]
    const save = () => act(async () => {
        const values = {}, keys = {}
        for (const [name, text] of Object.entries(draft)) if (name.startsWith('s:')) values[name.slice(2)] = text
        // Let go of the old keys before taking new ones, as two pages may be changing places
        const moved = plugin.pages.filter(page => `k:${page.id}` in draft)
        for (const page of moved) if (page.slot) keys[page.slot] = ''
        for (const page of moved) if (draft[`k:${page.id}`]) keys[draft[`k:${page.id}`]] = `${plugin.id}/${page.id}`
        if (moved.length) await ask('/api/keys', keys)
        if (Object.keys(values).length || 'everywhere' in draft) await ask('/api/plugin/settings', { id: plugin.id, values, ...('everywhere' in draft && { everywhere: draft.everywhere }) })
        redrawSoon(plugin.id)
    })
    return [plugin.on ? group('Where to open it', null, form(plugin.pages.map(page => setting(`key-${page.id}`, plugin.pages.length > 1 ? page.name : 'Opens with', pick(slots, draft[`k:${page.id}`] ?? page.slot, slot => edit(`k:${page.id}`, slot, page.slot)))))) : null,
        plugin.settings.length || plugin.everywhere.length ? group('Settings', null, form(plugin.settings.map(input), plugin.everywhere.length ? tick('Volume and mute keys from any page', draft.everywhere ?? plugin.everywhereOn, on => edit('everywhere', on, plugin.everywhereOn)) : null)) : plugin.on ? null : group('', null, empty('Nothing to set', 'Turn it on to choose which key opens it.')),
        saveBar(`${plugin.name} restarts when you save`, save)]
}

const pluginMessages = plugin => [group('What it has said', null, plugin.messages.length ? h('div', { style: phone.matches ? 'padding-block:12px' : '' }, h('pre', { className: 'sk-code sk-log', tabIndex: 0, 'aria-label': 'Messages', style: 'margin:0' }, plugin.messages.join('\n'))) : empty('No messages', 'Problems, and anything the plugin writes down for you, are listed here. The last 20 are kept until Softkey restarts.'))]

function pluginBody(plugin) {
    const now = ['settings', 'messages'].includes(tab) ? tab : 'overview'
    return [tabs(plugin.name, [['overview', 'Overview', 'list', at('plugins', plugin.id)], ['messages', 'Messages', 'activity', at('plugins', plugin.id, 'messages')], ['settings', 'Settings', 'settings', at('plugins', plugin.id, 'settings')]], now),
        ...{ overview: pluginOverview, settings: pluginSettings, messages: pluginMessages }[now](plugin)]
}

/// From a file, a folder or a link. It is only looked at first.
function addPlugin() {
    if (found) return review()
    const link = h('input', { className: 'bm-input', type: 'url', placeholder: 'https://', autocapitalize: 'off', spellcheck: false }), told = h('p', { className: 'sk-hint', role: 'status' }), mine = turn
    const say = (words, wrong) => { told.textContent = words; told.className = wrong ? 'sk-hint sk-bad' : 'sk-hint' }
    const look = async work => {
        say('Looking at it')
        try {
            let answer = await work()
            for (let i = 0; i < 60 && (answer.looking || !answer.token); i++) { await new Promise(done => setTimeout(done, 700)); answer = await ask('/api/plugin/found') }
            if (!answer.token) throw new Problem('It took too long.')
            if (mine !== turn) return
            found = answer
            draw()
            document.querySelector('.sk-panel, #main')?.focus()
        } catch (e) { say(e.message, true) }
    }
    const file = h('input', { type: 'file', hidden: true, accept: '.zip,application/zip', onchange: () => { const one = file.files[0]; if (one) look(() => ask('/api/plugin/look', one.slice(0, one.size, 'application/zip'))); } })
    const folder = h('input', { type: 'file', hidden: true, webkitdirectory: true, onchange: () => look(async () => {
        const files = {}
        for (const one of folder.files) {
            if (!/\.js$|(^|\/)plugin\.json$/.test(one.name)) continue
            if (one.size > 262144) throw new Problem(`${one.name} is too big for a plugin.`)
            files[one.webkitRelativePath || one.name] = await new Promise((done, failed) => { const reader = new FileReader(); reader.onload = () => done(reader.result.split(',')[1] ?? ''); reader.onerror = failed; reader.readAsDataURL(one) })
        }
        return ask('/api/plugin/look', { files })
    }) })
    const from = field('Link', link, { hint: 'To a .zip file, or to a plugin’s folder on GitHub. It has to start with https.' })
    return [group('From a file or folder', null, actions(['Choose a .zip file', () => { file.value = ''; file.click() }], 'webkitdirectory' in folder && ['Choose a folder', () => { folder.value = ''; folder.click() }]), hint('A plugin’s folder has plugin.json in it. Only JavaScript plugins work here.'), file, folder),
        group('From a link', null, h('form', { className: 'sk-form', noValidate: true, style: phone.matches ? 'padding-block:12px' : '', onsubmit: event => { event.preventDefault(); if (!link.value.trim()) return from.wrong('Paste a link'); look(() => ask('/api/plugin/look', { link: link.value })) } }, from, h('div', {}, h('button', { className: 'bm-btn' }, 'Look at it')))),
        h('div', { style: 'padding:4px 8px' }, told, h('p', { className: 'sk-hint' }, 'You see what it is before it’s added.'))]
}

function review() {
    const one = found, other = plain('Choose another', () => { found = null; draw() })
    const add = main('Add this plugin', { type: 'button', onclick: async event => {
        event.target.disabled = true
        const added = await act(() => ask('/api/plugin/add', { token: one.token }), `${one.name} added. It’s off for now.`)
        found = null
        if (added) open('plugins', added.id); else draw()
    } })
    return [group(one.name, null, text(one.summary || 'It has no description.'), facts([['Version', one.version || '-'], ['Says it’s by', one.author || '-'], ['Came from', one.source], one.replaces && ['Replaces', one.replaces]])), says(one),
        note('info', 'It stays off until you turn it on. Only add plugins that you trust.'),
        h('div', { className: 'bm-actions' }, phone.matches ? [add, other] : [other, add])]
}

function pluginsView() {
    const adding = chosen === '+', plugin = chosen && all.plugins.find(one => one.id === chosen), many = all.plugins
    if (!plugin && !adding) chosen = null
    const opens = plugin => plugin.pages.map(page => page.slot && keyName(page.slot)).filter(Boolean)
    if (phone.matches) {
        if (adding) return { title: 'Add a plugin', back: at('plugins'), body: addPlugin() }
        if (plugin) return { title: plugin.name, back: at('plugins'), below: h('div', { className: 'bm-label' }, dot(pluginState(plugin)[0]), h('span', { className: 'sk-clip' }, pluginState(plugin)[1])), body: pluginBody(plugin) }
        const rows = list => list.map(one => { const [state, words] = pluginState(one); return h('a', { className: `bm-insetrow is-thing is-more ${one.on ? '' : 'is-off'}`, href: at('plugins', one.id), 'data-f': one.id }, h('span', { className: 'pic' }, icon(symbol(one.symbol))), h('span', { className: 'name' }, one.name, h('small', {}, one.summary)), h('span', { className: 'v' }, dot(state), words)) })
        const [basic, added] = [many.filter(one => one.builtIn), many.filter(one => !one.builtIn)]
        return { right: ['plus', 'Add a plugin', at('plugins', '+')], body: part(() => h('div', {}, group(`Comes with Softkey, ${basic.length}`, null, rows(basic)), added.length ? group(`Added by you, ${added.length}`, null, rows(added)) : null)), ready: () => every(10, async () => { await load(); freshen() }) }
    }
    const narrow = filters(many, [['Status', [['Working', one => one.on && !looks(one)], ['Needs a look', looks], ['Off', one => !one.on]]], ['Where from', [['Comes with Softkey', one => one.builtIn], ['Added by you', one => !one.builtIn]]]])
    const table = () => h('tbody', {}, sorted(narrow.shown.map(({ id }) => all.plugins.find(one => one.id === id)).filter(Boolean), { Name: one => one.name, State: one => pluginState(one)[1], 'Opens with': one => opens(one).length, Version: one => one.version, 'Added by': one => one.builtIn ? 'Softkey' : 'You', Memory: one => one.memory }).map(one => {
        const [state, words] = pluginState(one)
        return h('tr', { 'aria-selected': one.id === chosen ? 'true' : null, className: one.on ? '' : 'is-off', onclick: rowOpens(at('plugins', one.id)) }, h('td', { className: 'dotc' }, dot(state)), h('td', {}, h('a', { className: 'sk-name sk-clip', style: 'display:inline-block;max-width:220px;vertical-align:bottom', href: at('plugins', one.id), 'data-f': one.id, title: one.name }, one.name)), h('td', {}, h('span', { className: 'sk-clip', style: 'display:inline-block;max-width:240px;vertical-align:bottom', title: words }, words)),
            h('td', {}, opens(one).length > 2 ? h('span', { title: opens(one).join(', ') }, several(opens(one).length, 'key')) : opens(one).join(', ') || '-'), h('td', {}, one.version || '-'), h('td', {}, one.builtIn ? 'Softkey' : 'You'), h('td', { className: 'num' }, one.running ? `${Math.round(one.memory / 1024)} KB` : '-'))
    }))
    every(10, async () => { await load(); freshen() })
    return { body: h('div', { className: 'sk-list' }, h('div', { className: 'bm-filter' }, h('h1', { className: 'bm-title' }, 'Plugins'), h('a', { className: 'bm-btn is-line is-wide', href: at('plugins', '+'), 'data-f': '+' }, icon('plus'), 'Add a plugin'), ...narrow.column),
        h('div', {}, h('p', { className: 'bm-quiet' }, `${narrow.shown.length} of ${several(many.length, 'plugin')}. Eight can be on at once.`), narrow.shown.length ? h('div', { className: 'sk-over' }, h('table', { className: 'bm-table' }, headings(['Name', 'State', 'Opens with', 'Version', 'Added by', 'Memory'], true, ['Memory']), part(table))) : empty('No plugins match', 'Nothing fits all the filters on the left.', plain('Clear filters', () => { narrowed.plugins = {}; draw() }))),
        plugin ? panel(plugin.name, at('plugins'), pluginBody(plugin)) : adding ? panel('Add a plugin', at('plugins'), addPlugin()) : (opened = null)) }
}

// Activity

const KINDS = [['Alerts', 'alert', 'Alert'], ['Plugin problems', 'plugin', 'Plugin'], ['Network', 'network', 'Network'], ['Updates', 'update', 'Update'], ['Restarts', 'start', 'Restart']]

function activityView() {
    every(10, async () => { const before = JSON.stringify(events.events.map(one => [one.text, one.times])); await loadEvents(); if (JSON.stringify(events.events.map(one => [one.text, one.times])) !== before) draw(); else freshen() })
    const list = events.events, narrow = filters(list, [['Kind', KINDS.map(([label, kind]) => [label, one => one.kind === kind])], ['State', [['Failed', one => one.state === 'bad'], ['Needs a look', one => one.state === 'warn'], ['Working', one => one.state === 'good'], ['Just so you know', one => !one.state]]]])
    const kept = `Since Softkey started ${since(events.up)}. The last ${events.most} are kept, until it restarts. Which keys were pressed is never listed.`
    const none = () => empty(narrow.any ? 'Nothing matches' : 'Nothing yet', narrow.any ? 'Nothing fits all the filters.' : 'Alerts, plugin problems, Wi-Fi changes, updates and restarts are listed here.', narrow.any ? plain('Clear filters', () => { narrowed.activity = {}; draw() }) : null)
    const now = () => narrow.shown.map(one => events.events[list.indexOf(one)] ?? one)
    if (phone.matches) return { back: at('home'), below: h('div', { className: 'bm-label' }, `${narrow.shown.length} of ${list.length}`), body: [phoneFilters(narrow), h('div', { className: 'bm-inset' }, narrow.shown.length ? part(() => h('div', {}, now().map(one => h('div', { className: 'bm-story sk-long' }, h('span', {}, dot(one.state), ' ', one.text, times(one)), h('small', {}, `${one.from || KINDS.find(([, kind]) => kind === one.kind)[2]}, `, ago(one.ago)))))) : none()), h('p', { className: 'sk-below' }, kept)] }
    return { body: h('div', { className: 'sk-list' }, h('div', { className: 'bm-filter' }, h('h1', { className: 'bm-title' }, 'Activity'), ...narrow.column), h('div', {}, h('p', { className: 'bm-quiet' }, `${narrow.shown.length} of ${list.length}. ${kept}`),
        narrow.shown.length ? h('div', { className: 'sk-over' }, h('table', { className: 'bm-table' }, headings(['What happened', 'From', 'Kind', 'When'], true),
            part(() => h('tbody', {}, sorted(now(), { 'What happened': one => one.text, From: one => one.from || 'Softkey', Kind: one => one.kind, When: one => one.ago }).map(one => h('tr', {}, h('td', { className: 'dotc' }, dot(one.state), h('span', { className: 'sk-heard' }, { bad: 'Failed', warn: 'Needs a look', good: 'Working' }[one.state] ?? '')), h('td', { style: 'white-space:normal;overflow-wrap:anywhere;color:var(--bm-text-1)' }, one.text, times(one)), h('td', {}, one.from || 'Softkey'), h('td', {}, KINDS.find(([, kind]) => kind === one.kind)[2]), h('td', {}, ago(one.ago)))))))) : none())) }
}

// Settings

const size = bytes => bytes > 1e6 ? `${(bytes / 1048576).toFixed(1)} MB` : `${Math.round(bytes / 1024)} KB`
const SUBJECTS = { general: ['General', 'settings', general], time: ['Time', 'clock', timeSettings], network: ['Network', 'wifi', networkSettings], pad: ['Dial pad', 'pad', padSettings], updates: ['Updates', 'update', updates], systems: ['Other systems', 'link', systems], website: ['This website', 'globe', website], about: ['About', 'info', about] }

/// A setting that waits for Save
const kept = name => ({ value: draft[name] ?? all.settings[name] ?? all[name], set: value => edit(name, value, all.settings[name] ?? all[name]) })
const saveSettings = help => saveBar(help, () => act(() => ask('/api/settings', draft)))

function general() {
    const name = kept('name'), hours = kept('hours'), dark = kept('dimAfter'), usual = [5, 15, 30, 60, 240, 0]
    return [group('General', null, form(setting('name', 'Name', typed(name.value, name.set, { maxLength: 30 }), { hint: 'On the dial pad’s home page, and at the top of this one' }), setting('hours', 'Clock', pick([['24', '24 hours'], ['12', '12 hours']], hours.value, hours.set)),
        setting('dark', 'Screen goes dark after', pick([...usual, ...usual.includes(all.settings.dimAfter) ? [] : [all.settings.dimAfter]].map(n => [String(n), n === 0 ? 'Never' : n < 60 ? several(n, 'minute') : n % 60 ? several(n, 'minute') : several(n / 60, 'hour')]), String(dark.value), value => dark.set(Number(value))), { hint: 'Any key lights it again' }))), saveSettings('Shown on the dial pad straight away')]
}

function timeSettings() {
    const zone = kept('zone'), server = kept('timeServer'), zones = h('datalist', { id: 'zones' }), seconds = all.about.timeAgo
    const box = typed(zone.value, zone.set, { autocomplete: 'off', onfocus: async event => {
        event.target.select()
        if (!zones.children.length) try { zones.append(...(await (await fetch('/api/zones')).text()).trim().split('\n').map(value => h('option', { value }))) } catch {}
    } })
    box.setAttribute('list', 'zones')
    return [group('Time', null, facts([['Now', all.clock || h('span', { className: 'sk-warn' }, 'Waiting for the time server')], ['Last set', seconds == null ? h('span', { className: 'sk-warn' }, 'Not yet') : since(seconds)]]), form(setting('zone', 'Time zone', box, { hint: 'Start typing a city, such as London', tall: true }), setting('timeServer', 'Time server', typed(server.value, server.set), { hint: 'Where it asks for the time, once an hour', tall: true })), zones), saveSettings('Plugins restart if the time zone changes')]
}

function networkSettings() {
    const { kind, wifi, address, hasWifi } = all.network, dns = all.about.dns, list = h('div', { hidden: true, style: phone.matches ? 'padding-block:4px 12px' : '' })
    const choose = () => { list.hidden = false; list.replaceChildren(wifiList(() => act(async () => {}, 'Joined').then(draw))) }
    const forget = async () => {
        if (await sure(`Forget ${wifi}?`, kind === 'wifi' ? 'You lose this page. The dial pad then shows how to set up Wi-Fi again.' : 'It isn’t there to fall back on if the cable comes out.', 'Forget it', 'Keep it')) act(() => ask('/api/wifi/forget', {}), 'Forgotten').then(draw)
    }
    return [group('Network', null, facts([['Connected by', { wired: 'Cable', wifi: `Wi-Fi${signal()}`, none: h('span', { className: 'sk-bad' }, 'Not connected') }[kind]], ['Address', address || '-'], dns && ['Names looked up by', dns.join(', ') || h('span', { className: 'sk-warn' }, 'Nothing, so names can’t be used')]])),
        hasWifi ? group('Wi-Fi', null, facts([['Saved', wifi || 'None']]), actions([wifi ? 'Change Wi-Fi' : 'Choose Wi-Fi', choose], wifi && ['Forget this Wi-Fi', forget, true]), list,
            hint(kind === 'wifi' ? 'Changing it takes a moment, and may give Softkey a new address. If the new one doesn’t work, it goes back to the one it has.' : 'A cable is used first. Wi-Fi takes over if it comes out.')) : null]
}

function padSettings() {
    const usb = kept('usb'), contrast = h('input', { type: 'range', className: 'sk-range', min: 1, max: 30, value: all.settings.contrast, onchange: event => act(() => ask('/api/settings', { contrast: Number(event.target.value) })) })
    return [group('Dial pad', null, facts([['Now', dot(all.pad ? 'good' : 'warn'), ' ', padWords()], all.padRemark && ['It says', all.padRemark]]), form(setting('contrast', 'Contrast', contrast, { hint: 'Changes at once, so watch the dial pad', tall: true }), setting('usb', 'USB ID', typed(usb.value, usb.set, { maxLength: 9 }), { hint: 'Only change this if yours says something else' }))), saveSettings('Looks for the dial pad again')]
}

function systems() {
    return [group('API keys', null, all.apiKeys.length ? all.apiKeys.map(key => h('div', { className: phone.matches ? 'bm-insetrow' : 'sk-spread' }, h('span', { className: 'sk-long' }, key.name), h('span', { className: 'v' }, link('Remove', async () => {
        if (await sure(`Remove the key for ${key.name}?`, 'Whatever uses it stops working at once.', 'Remove it', 'Keep it')) act(() => ask('/api/apikey/remove', { id: key.id }), 'Removed').then(draw)
    })))) : empty('No API keys', 'Make one for something else that should use the dial pad, such as a doorbell.'), actions(['Make an API key', makeKey]), hint('With a key, another system can press keys, show an alert and read the screen. Nothing more.'))]
}

/// A small form over the page
function sheet(title, ...inside) {
    const box = h('dialog', { className: 'bm-modal', 'aria-labelledby': 'sheet', onclose: () => box.remove() }, h('h2', { className: 'bm-h', id: 'sheet' }, title), ...inside)
    document.body.append(box)
    box.showModal()
    return box
}
const ends = (yes, box, no = 'Cancel') => { const go = main(yes), stop = plain(no, () => box().close()); return h('div', { className: 'bm-actions' }, phone.matches ? [go, stop] : [stop, go]) }

function makeKey() {
    const name = h('input', { className: 'bm-input', maxLength: 40, placeholder: 'Doorbell' }), what = field('What is it for?', name)
    const box = sheet('Make an API key', h('form', { noValidate: true, className: 'sk-gap', onsubmit: async event => {
        event.preventDefault()
        if (!name.value.trim()) return what.wrong('Give it a name')
        const made = await act(() => ask('/api/apikey/make', { name: name.value }), '')
        if (!made) return
        draw()
        box.replaceChildren(h('h2', { className: 'bm-h', id: 'sheet' }, 'Copy the key now'), h('p', {}, 'It isn’t shown again. The other system sends it with each request, like this:'), h('code', { className: 'sk-code', tabIndex: 0 }, `Authorization: Bearer ${made.key}`),
            h('p', { className: 'sk-hint' }, 'It works for POST /api/v1/key, POST /api/v1/alert and GET /api/v1/screen.'), h('div', { className: 'bm-actions' }, main('I’ve copied it', { type: 'button', onclick: () => box.close() })))
        box.querySelector('code').focus()
    } }, what, ends('Make the key', () => box)))
}

function newPassword() {
    const old = secret({ autocomplete: 'current-password', maxLength: 200 }), fresh = secret({ autocomplete: 'new-password', maxLength: 200 })
    const was = field('Password now', old.input, { box: old.box }), next = field('New password', fresh.input, { box: fresh.box, hint: 'At least 8 letters or numbers. Everyone else is signed out.' })
    const box = sheet('Change the password', h('form', { noValidate: true, className: 'sk-gap', onsubmit: async event => {
        event.preventDefault()
        if (fresh.input.value.length < 8) return next.wrong('Use at least 8')
        try { await ask('/api/password', { old: old.input.value, new: fresh.input.value }); box.close(); toast('Password changed') } catch (e) { if (e.status === 403) was.wrong('That isn’t the password'); else toast(e.message, true) }
    } }, was, next, ends('Change it', () => box)))
}

function website() {
    const name = kept('webName')
    return [group('Another name', null, form(setting('webName', 'Another name for this website', typed(name.value, name.set, { placeholder: 'dialpad.example.com' }), { hint: 'Only if you’ve given it one on your network. It doesn’t answer to names it hasn’t been told about.', tall: true }))),
        group('Getting in', null, actions(['Change the password', newPassword], ['Sign out', signOut])), plainly(), saveSettings('Works straight away')]
}

function about() {
    const now = all.about
    return [group('About', null, facts([['Softkey', all.version], ['Board', now.board ?? '-'], ['Up for', lasting(now.seconds ?? 0)], now.totalMemory && ['Memory free', `${size(now.freeMemory)} of ${size(now.totalMemory)}`], now.storage && ['Storage used', `${size(now.storageUsed)} of ${size(now.storage)}`], all.degrees !== undefined && ['Chip temperature', `${Math.round(all.degrees)}°C`]]), actions(['Restart Softkey', restart])),
        group('Credits', null, text('Not connected with or approved by Cisco. The dial pad’s letters are DejaVu Sans, and this website’s are ', h('a', { className: 'bm-link', href: '/inter-licence.txt' }, 'Inter'), '. Plugins run in QuickJS-ng.'))]
}

function restarting() {
    turn++
    state.in = false
    draft = {}
    door('Softkey is restarting', 'It takes a few seconds. This page comes back by itself.')
    setTimeout(start, 6000)
}

function updates() {
    const bar = h('i'), meter = h('div', { className: 'bm-meter', role: 'progressbar', 'aria-label': 'Sending', 'aria-valuemin': 0, 'aria-valuemax': 100, hidden: true }, bar), told = h('p', { className: 'sk-hint', role: 'status' }, all.about.updateNews ?? 'The new version is checked first. If it doesn’t start properly, this one comes back by itself.')
    const file = h('input', { type: 'file', hidden: true, accept: '.bin', onchange: async () => {
        const one = file.files[0]
        file.value = ''
        if (!one || !await sure('Update Softkey from this file?', `This puts ${one.name} on the board and restarts it. Keep the power on. Only use a file you trust, as it takes over everything here.`, 'Update it', 'Leave it as it is')) return
        meter.hidden = false
        told.textContent = 'Sending it'
        // The older way, as it can say how far it has got
        const send = new XMLHttpRequest()
        send.open('POST', '/api/update')
        send.setRequestHeader('X-Softkey', '1')
        send.upload.onprogress = event => { const part = Math.round(event.loaded / event.total * 100); bar.style.width = `${part}%`; meter.setAttribute('aria-valuenow', part); if (part === 100) told.textContent = 'Checking it' }
        send.onloadend = () => {
            if (send.status === 200) return restarting()
            let problem = 'It stopped half way, so nothing was changed. That happens if the file wasn’t Softkey’s firmware.'
            try { problem = JSON.parse(send.responseText).problem } catch {}
            told.textContent = problem
            told.className = 'sk-hint sk-bad'
            meter.hidden = true
        }
        send.send(one)
    } })

    // From GitHub, when asked
    const news = h('div', { className: phone.matches ? 'sk-para sk-gap' : 'sk-gap', hidden: true, role: 'status' }), mine = turn
    let busy = false
    const follow = async path => {
        if (busy) return
        busy = true
        news.hidden = false
        try {
            let now = await ask(path, {})
            while (now.step === 'checking' || now.step === 'installing') {
                news.replaceChildren(now.step === 'checking' ? 'Asking GitHub' : 'Fetching and storing it. Keep the power on.')
                await new Promise(done => setTimeout(done, 1000))
                try { now = await ask('/api/update/state') } catch (e) { if (now.step === 'installing') return restarting(); throw e }
            }
            news.replaceChildren(...now.step === 'latest' ? ['You have the latest version.'] : now.step === 'ready' ? [h('b', { className: 'bm-h' }, `Softkey ${now.version} is ready`), now.notes ? h('p', { className: 'sk-long' }, now.notes) : '',
                h('div', {}, main(`Install ${now.version}`, { type: 'button', onclick: () => follow('/api/update/install') }))] : [now.problem])
        } catch (e) { news.replaceChildren(e.message) }
        busy = false
    }
    if (lookForUpdate) { lookForUpdate = false; setTimeout(() => { if (mine === turn) follow('/api/update/check') }) }
    return [group('Updates', null, facts([['You have', all.version]]), actions(['Check for updates', () => follow('/api/update/check')]), news, toggle('Check once a day', all.settings.dailyCheck, (on, box) => act(() => ask('/api/settings', { dailyCheck: on })).then(done => { if (!done) box.checked = !on }), 'It only tells you. It never installs anything by itself.')),
        group('From a file', null, actions(['Choose a file', () => file.click()]), phone.matches ? h('div', { className: 'sk-para' }, meter, told) : [meter, told], file, hint('The file is called softkey.bin.'))]
}

function settingsView() {
    const subject = SUBJECTS[chosen], list = Object.entries(SUBJECTS)
    if (phone.matches) {
        pageTitle = subject?.[0] ?? ''
        if (subject) return { title: subject[0], back: at('settings'), body: subject[2]() }
        const value = { general: all.name, time: all.clock, network: { wired: 'Cable', wifi: all.network.wifi, none: 'Not connected' }[all.network.kind], pad: padWords(), updates: all.version, systems: all.apiKeys.length ? several(all.apiKeys.length, 'key') : '', about: '' }
        return { body: [group('', null, list.map(([id, [name, drawing]]) => h('a', { className: 'bm-insetrow is-more', href: at('settings', id), 'data-f': id }, icon(drawing), h('span', {}, name), h('span', { className: 'v' }, value[id] ?? '')))), group('', null, actions(['Sign out', signOut]))] }
    }
    const [name, , make] = subject ?? SUBJECTS.general
    return { title: name, body: h('div', { className: 'sk-settings' }, h('div', { className: 'sk-gap' }, h('h1', { className: 'bm-title' }, 'Settings'), h('nav', { className: 'sk-subjects', 'aria-label': 'Settings' }, list.map(([id, [label, drawing]]) => h('a', { href: at('settings', id), 'data-f': id, 'aria-current': id === (subject ? chosen : 'general') ? 'page' : null }, icon(drawing), label)))), h('div', { className: 'sk-gap' }, make())) }
}

route()
start()
