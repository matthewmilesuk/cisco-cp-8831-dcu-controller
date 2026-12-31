"""
The website in a real browser, against the pretend board. Needs Playwright and Chrome, and is left out without them:

    make -f tests/Makefile && python3 -m unittest discover -s tests -p test_website.py

SOFTKEY_CHROME says where Chrome is, if it isn't in the usual place.
"""
import json
import os
import re
import shutil
import tempfile
import time
import unittest
from pathlib import Path

import test_host
from common import PASSWORD, plugin, read_digits
from test_host import Running

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    sync_playwright = None
CHROME = os.environ.get('SOFTKEY_CHROME') or shutil.which('google-chrome') or shutil.which('chromium')
LONG = 'Averyveryverylongnamewithnospacesinitatall and then some more words so that it goes on for longer than anyone would want'

# How far apart the words on a page are from what is behind them. Only for plain colours, so not the dial pad or see-through parts.
FAINT = '''() => {
    const numbers = colour => (colour.match(/[\\d.]+/g) ?? []).map(Number), light = ([r, g, b]) => [r, g, b].map(v => (v /= 255) <= .03928 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4).reduce((sum, v, i) => sum + v * [.2126, .7152, .0722][i], 0)
    const out = []
    for (const one of document.querySelectorAll('#app *')) {
        if (![...one.childNodes].some(node => node.nodeType === 3 && node.data.trim()) || !one.getClientRects().length || one.closest('.sk-pad, .sk-heard, .is-off, :disabled, .sk-dock, .sk-skip, option')) continue
        let behind = one, ground
        while (behind && !(ground = numbers(getComputedStyle(behind).backgroundColor))[2] && ground[3] === 0) behind = behind.parentElement
        if (!behind || (ground[3] ?? 1) < 1) continue
        const [a, b] = [light(numbers(getComputedStyle(one).color)), light(ground)].sort((x, y) => y - x), ratio = (a + .05) / (b + .05)
        if (ratio < 4.5) out.push(`${ratio.toFixed(2)} ${one.className} ${one.textContent.slice(0, 40)}`)
    }
    return out
}'''


@unittest.skipUnless(sync_playwright and CHROME, 'needs Playwright and Chrome')
class BrowserTest(Running):
    options = ()

    @classmethod
    def setUpClass(cls):
        cls.play = sync_playwright().start()
        cls.chrome = cls.play.chromium.launch(executable_path=CHROME)

    @classmethod
    def tearDownClass(cls):
        cls.chrome.close()
        cls.play.stop()

    def page(self, width=1440, height=900, scheme='light', **more):
        context = self.chrome.new_context(viewport={'width': width, 'height': height}, color_scheme=scheme, locale='en-GB', **more)
        self.addCleanup(context.close)
        page = context.new_page()
        page.set_default_timeout(8000)
        self.wrong = []
        self.base = f'http://127.0.0.1:{test_host.port}/'
        page.on('pageerror', lambda error: self.wrong.append(str(error)))
        page.on('console', lambda said: said.type in ('error', 'warning') and 'Failed to load resource' not in said.text and self.wrong.append(said.text))
        page.on('request', lambda asked: not asked.url.startswith((self.base, 'data:', 'blob:')) and self.wrong.append(f'asked {asked.url}'))
        page.goto(self.base)
        return page

    def signed_in(self, **more):
        page = self.page(**more)
        page.fill('input[type=password]', PASSWORD)
        page.keyboard.press('Enter')
        page.wait_for_selector('.sk-pad')
        return page

    def fits(self, page, what):
        self.assertEqual(page.evaluate('''document.documentElement.scrollWidth <= innerWidth ? [] : [`${document.documentElement.scrollWidth} wide`, ...document.querySelectorAll('#app *')].slice(0, 1).concat([...document.querySelectorAll('#app *')].filter(one => one.getBoundingClientRect().right > innerWidth + 1).map(one => `${one.tagName} ${one.className} ${one.textContent.slice(0, 30)}`))'''), [], what)

    def test_first_visit(self):
        page = self.page(390, 844)
        page.click('text=Show the code')
        page.wait_for_selector('.sk-digits')
        page.fill('.sk-digits', '12345')
        page.keyboard.press('Enter')
        page.wait_for_selector('text=5 of the 6 digits')
        code = read_digits(self.pad()[0], spaced=True)
        page.fill('.sk-digits', f'{code[:3]} {code[3:]}')
        page.fill('input[autocomplete=new-password]', PASSWORD)
        page.click('text=Set password')
        page.wait_for_selector('.sk-pad')
        self.assertEqual(self.wrong, [])

    def test_keyboard_only(self):
        self.set_up()
        page = self.signed_in()
        focus = lambda: page.evaluate('document.activeElement.dataset.f ?? document.activeElement.textContent')
        def tab_to(name, most=80):
            for _ in range(most):
                if focus() == name:
                    return
                page.keyboard.press('Tab')
            self.fail(f'{name} was never reached')
        # The dial pad's own keys, from the computer's
        page.evaluate('document.activeElement.blur()')
        page.keyboard.press('ArrowUp')
        self.site.press('soft2')
        page.keyboard.press('5')
        self.site.until_says({'title': 'Timer', 'detail': 'Type a time', 'big': '0:05', 'lines': []}, ['Back', 'Start', 'Clear'])
        # Straight past the menu
        page.keyboard.press('Tab')
        self.assertEqual(focus(), 'Skip to content')
        page.keyboard.press('Enter')
        self.assertEqual(page.evaluate('document.activeElement.id'), 'main')
        tab_to('nav-keys', 200)
        page.keyboard.press('Enter')
        tab_to('5')
        page.keyboard.press('Enter')
        page.wait_for_selector('.sk-panel h2:has-text("More, then 5")')
        tab_to('opens-')
        page.keyboard.press('ArrowDown')
        page.keyboard.press('ArrowDown')
        page.wait_for_selector('text=It moves here from Soft key 2')
        self.assertEqual(self.site.get('/api/all')[1]['keys']['5'], '')     # nothing yet
        tab_to('Save changes')
        page.keyboard.press('Enter')
        self.site.until(lambda: self.site.get('/api/all')[1]['keys']['5'] == 'clock/timer', 'saved')
        self.assertEqual(self.site.get('/api/all')[1]['keys']['soft2'], '')
        page.keyboard.press('Escape')
        page.wait_for_selector('.sk-panel', state='detached')
        self.assertEqual(focus(), '5')                                      # back where it was
        self.assertEqual(self.wrong, [])

    def test_leaving_without_saving(self):
        self.set_up()
        page = self.signed_in()
        page.goto(self.base + '#settings/general')
        page.fill('#set-name', 'Kitchen')
        page.click('text=Network')
        page.click('text=Keep editing')
        self.assertEqual(page.input_value('#set-name'), 'Kitchen')
        # Going somewhere else while it asks doesn't lose anything either, and is where it then goes
        page.evaluate("location.hash = '#keys'")
        page.wait_for_selector('dialog')
        page.evaluate("location.hash = '#activity'")
        page.wait_for_timeout(200)
        self.assertEqual(page.input_value('#set-name'), 'Kitchen')
        page.click('text=Leave it')
        page.wait_for_selector('h1:has-text("Activity")')
        page.goto(self.base + '#settings/general')
        self.assertEqual(page.input_value('#set-name'), 'Softkey')
        page.fill('#set-name', 'Kitchen')
        page.click('text=Save changes')
        self.site.until(lambda: self.site.get('/api/state')[1]['name'] == 'Kitchen', 'the name')
        page.wait_for_selector('.sk-place:has-text("Kitchen")')
        self.assertFalse(page.is_visible('.sk-savebar'))
        page.fill('#set-name', 'Hall')
        page.click('text=Undo')
        self.assertEqual(page.input_value('#set-name'), 'Kitchen')
        self.assertEqual(self.wrong, [])

    def test_plugins(self):
        self.set_up()
        page = self.signed_in()
        data = plugin('show("main", { big: "Hello", lines: [settings.colour] })', version='1.1', hosts=['api.example.com'], settings=[{'key': 'colour', 'label': 'Colour', 'kind': 'text'}, {'key': 'token', 'label': 'Token', 'kind': 'secret'}, {'key': 'loud', 'label': 'Loud', 'kind': 'toggle'}])
        page.goto(self.base + '#plugins/+')
        page.set_input_files('input[accept*=zip]', {'name': 'sample.zip', 'mimeType': 'application/zip', 'buffer': data})
        page.wait_for_selector('text=It can only reach: api.example.com')
        page.click('text=Add this plugin')
        page.check('.sk-panel .bm-toggle')
        self.site.until(lambda: self.site.plugin('test')['running'], 'running')
        page.click('[data-f=tab-settings]')
        page.fill('#set-test-colour', 'Red')
        page.fill('#set-test-token', 'very-secret')
        page.check('.sk-panel [type=checkbox]')
        page.select_option('#set-key-main', 'soft3')
        page.click('text=Save changes')
        self.site.until(lambda: [one.get('value', one.get('isSet')) for one in self.site.plugin('test')['settings']] == ['Red', True, 'true'], 'the settings')
        self.assertEqual(self.site.plugin('test')['pages'][0]['slot'], 'soft3')
        self.site.until(lambda: page.evaluate('document.querySelector("#set-test-token").placeholder').startswith('Saved'), 'the page')
        self.assertNotIn('very-secret', page.content())
        self.assertEqual(page.input_value('#set-test-token'), '')
        page.click('text=Clear token')
        page.click('text=Clear it')
        self.site.until(lambda: not self.site.plugin('test')['settings'][1]['isSet'], 'cleared')
        page.click('[data-f=tab-overview]')
        page.click('text=Remove this plugin')
        page.click('text=Remove it')
        self.site.until(lambda: self.site.plugin('test') is None, 'removed')
        self.assertEqual(self.wrong, [])

    def test_graph(self):
        self.tell('warm 51.8')
        self.tell('yesterday')
        self.set_up()
        page = self.signed_in()
        page.wait_for_selector('.sk-plot .line')
        self.assertEqual(page.get_attribute('.sk-plot .line', 'd').count('M'), 2)       # one gap, so two lines
        page.focus('.sk-plot')
        page.keyboard.press('ArrowLeft')
        self.assertRegex(page.get_attribute('.sk-plot', 'aria-valuetext'), r'^\d\d:\d\d, Chip \d\d\.\d°C, Wi-Fi good$')
        self.assertTrue(page.is_visible('.sk-at .bm-tip'))
        page.click('.bm-range >> text=1h')
        self.site.until(lambda: page.get_attribute('.sk-plot', 'aria-valuemax') == '239', 'the last hour')
        self.assertEqual(self.wrong, [])

    def test_when_it_stops_answering(self):
        self.set_up()
        page = self.signed_in()
        self.end()
        page.wait_for_selector('text=The dial pad may still be working')
        self.assertIn('Not answering', page.inner_text('.sk-bar'))
        self.begin()                        # everyone has to sign in again
        page.wait_for_selector('text=Sign in to Softkey', timeout=20000)
        self.assertEqual(self.wrong, [])

    def test_every_screen(self):
        """Nothing runs off the side, and every word can be read: light and dark, wide and narrow, with very long names"""
        self.tell('warm 51.8')
        self.set_up()
        self.site.fine('/api/settings', {'name': LONG[:30]})
        self.site.add(plugin(f'show("main", {{ big: "x" }}); alert("{LONG}"); throw new Error("{LONG}")', name=LONG[:40], summary=LONG, author=LONG, version='1.0.0-something-long', pages=[{'id': 'main', 'name': LONG[:40]}], uses=[LONG],
                             hosts=['a-very-long-host-name-that-goes-on.and-on.example.com'], settings=[{'key': 'a', 'label': LONG, 'kind': 'text', 'hint': LONG}, {'key': 'b', 'label': 'Which', 'kind': 'choice', 'options': [LONG, 'Other']}]))
        self.site.fine('/api/apikey/make', {'name': LONG[:40]})
        self.site.until(lambda: self.site.plugin('test')['problem'], 'stopped')
        screens = ['home', 'keys', 'keys/soft1', 'plugins', 'plugins/test', 'plugins/test/settings', 'plugins/test/messages', 'plugins/clock', 'plugins/+', 'activity', 'settings',
                   *(f'settings/{name}' for name in ('general', 'time', 'network', 'pad', 'updates', 'systems', 'website', 'about'))]
        pictures = os.environ.get('SOFTKEY_PICTURES')
        for width in (1440, 900, 390, 320):
            for scheme in ('light', 'dark'):
                page = self.signed_in(width=width, scheme=scheme, reduced_motion='reduce')
                for screen in screens:
                    page.goto(f'{self.base}#{screen}')
                    page.wait_for_timeout(250)
                    self.fits(page, (screen, width))
                    self.assertEqual(page.evaluate(FAINT), [], (screen, width, scheme))
                    self.assertEqual(page.evaluate('''[...document.querySelectorAll('button, a, input, select, textarea, [tabindex="0"]')].filter(one => one.getClientRects().length && !(one.getAttribute('aria-label') || one.textContent.trim() || one.labels?.length)).map(one => one.outerHTML)'''), [], screen)
                    if pictures:
                        page.screenshot(path=f'{pictures}/long-{screen.replace("/", "-").replace("+", "add")}-{width}-{scheme}.png', full_page=width < 800)
                self.assertEqual(self.wrong, [], (width, scheme))


@unittest.skipUnless(sync_playwright and CHROME, 'needs Playwright and Chrome')
class HotspotTest(BrowserTest):
    """The page a phone gets from the board's own hotspot, where there is no internet"""
    options = ('--offline',)

    def test_choosing_wifi(self):
        for scheme in ('light', 'dark'):
            page = self.page(390, 844, scheme)
            page.wait_for_selector('text=Home')
            self.fits(page, 'networks')
            self.assertEqual(page.evaluate(FAINT), [])
        page.click('button:has-text("Home")')
        page.fill('input[type=password]', 'wrong horse')
        page.keyboard.press('Enter')
        page.wait_for_selector("text=That password didn't work")
        page.click('button:has-text("Home")')
        page.fill('input[type=password]', 'correct horse')
        page.click('button:text-is("Join")')
        page.wait_for_selector('text=Softkey is on your Wi-Fi')
        self.assertEqual(page.get_attribute('.sk-big a', 'href'), 'http://192.0.2.77/')
        self.assertEqual(self.wrong, [])


for name in [name for name in vars(BrowserTest) if name.startswith('test_')]:
    setattr(HotspotTest, name, None)        # those are for the other kind

if __name__ == '__main__':
    unittest.main()
