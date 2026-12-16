"""Playwright device test: python tests/navigation.py <NAS desktop URL>. No form submissions in PBS."""
import os
import random
import sys
from playwright.sync_api import sync_playwright

with sync_playwright() as playwright:
    browser = playwright.chromium.launch(channel='chrome')
    page = browser.new_page(ignore_https_errors=True, locale='zh-CN', viewport={'width': 1680, 'height': 1050})
    page.set_default_timeout(7000)
    page.goto(sys.argv[1])
    page.locator('input[name=username]').fill(os.environ['PBS_TEST_NAS_USER'])
    page.locator('input[name=password]').fill(os.environ['PBS_TEST_NAS_PASSWORD'])
    page.get_by_text('登录', exact=True).click()
    page.locator('[title="Proxmox Backup Server"]').first.dblclick()
    iframe = page.locator('iframe[src*=proxmox]').first
    frame = iframe.element_handle().content_frame()
    errors = []
    page.on('pageerror', lambda e: errors.append(str(e.stack or e)[:350]) if 'proxmox-pbs/' in str(e.stack) else None)
    page.on('response', lambda r: errors.append((r.status, r.url.split('?')[0]))
            if '/app/appstore-proxmox-pbs/' in r.url and r.status >= 400 else None)
    frame.get_by_role('button', name='使用当前 NAS 账号登录').click()
    nav = frame.locator('.x-treelist-item-text:visible')

    def show_navigation():
        # MainView applies its compact layout on the frame after a resize.
        frame.wait_for_function("""() => {
            const view = window.Ext?.ComponentQuery?.query('mainview')[0];
            return view?.rendered && view.getWidth() === window.innerWidth &&
                view.compactNavigation === (window.innerWidth < 880);
        }""")
        if not nav.first.is_visible():
            toggle = frame.evaluate("Ext.ComponentQuery.query('mainview')[0].down('#navToggle').getId()")
            frame.locator('#' + toggle).click()
        nav.first.wait_for()

    show_navigation()
    frame.get_by_text('default', exact=True).and_(nav).wait_for()
    names = nav.all_inner_texts()
    names.remove('Add Datastore')
    print(names, flush=True)
    active = "Ext.ComponentQuery.query('mainview')[0].down('[region=center]').getLayout().getActiveItem()"

    def visit(name, delay):
        show_navigation()
        frame.get_by_text(name, exact=True).and_(nav).click(timeout=3000)
        page.wait_for_timeout(delay)
        frame.wait_for_function('''name => {
            const view = Ext.ComponentQuery.query('mainview')[0];
            const item = view.down('[region=center]').getLayout().getActiveItem();
            const route = location.hash.slice(1).split(':')[0];
            const expected = view.getController().parseRouterPath(route)[0];
            const selected = view.down('navigationtree').getSelection();
            return selected?.get('text') === name && selected.get('path') === route
                && item && item.isXType(expected) && item.getWidth() > 0 && item.getHeight() > 0
                && !document.elementFromPoint(40, 100)?.closest('.x-mask');
        }''', arg=name, timeout=2500)

    tabs = 0
    for name in names:
        print('Visit', name, flush=True)
        visit(name, 11000 if name == 'Encryption Keys' else 400)
        if name == 'Dashboard':
            frame.wait_for_function("() => document.body.innerText.includes('Uptime:')", timeout=12000)
        if name == 'Configuration':
            frame.wait_for_function(r'''() => /Server time\s+\d{4}-\d\d-\d\d/.test(document.body.innerText)''', timeout=12000)
        ids = frame.evaluate(f'''() => {{const item = {active};
            return item.getTabBar ? item.getTabBar().items.items.filter(t=>t.isVisible() && !t.disabled).map(t=>t.id) : [];
        }}''')
        for tab in ids:
            frame.locator('#' + tab).click(timeout=3000)
            page.wait_for_timeout(350)
            tabs += 1
    show_navigation()
    frame.get_by_text('Add Datastore', exact=True).and_(nav).click()
    frame.locator('.x-window:visible').first.wait_for()
    page.keyboard.press('Escape')
    frame.locator('.x-window:visible').first.wait_for(state='hidden')
    rng = random.Random(160)
    for i in range(60):
        if i % 10 == 0:
            handle = page.locator('.is-resizable:has(iframe[src*=proxmox]) .resizable-handler.rb').first.bounding_box()
            x, y = [handle[k] + handle[size] / 2 for k, size in [('x', 'width'), ('y', 'height')]]
            direction = 1 if i % 20 == 0 else -1
            page.mouse.move(x, y)
            page.mouse.down()
            page.mouse.move(x + direction * 280, y + direction * 150, steps=10)
            page.mouse.up()
        visit(rng.choice(names), 65)
    visit('Dashboard', 1200)
    print('Pages', len(names), 'tabs', tabs, 'random clicks 60', 'errors', len(errors), errors[:6])
    assert not errors
