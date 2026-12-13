# -*- coding: utf-8 -*-
"""Drives Power BI Desktop in the desktop session of a Windows machine: open, refresh, click, read, save, take pictures.

The report view is a WebView2 page and is driven through its DevTools port (install.ps1 opens it); Windows dialogs are
driven through UI Automation. Needs: pip install playwright pywinauto pillow
"""
import ctypes
import json
import os
import subprocess
import time
from ctypes import wintypes

EXE = r"C:\Program Files\Microsoft Power BI Desktop\bin\PBIDesktop.exe"
HERE = os.path.dirname(os.path.abspath(__file__))
user32 = ctypes.windll.user32
user32.SetProcessDPIAware()


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


# ------------------------------------------------------------ windows, mouse, keyboard
def windows():
    """visible top-level windows of Power BI Desktop: (handle, class, title)"""
    o = subprocess.run(["tasklist", "/FI", "IMAGENAME eq PBIDesktop.exe", "/FO", "CSV", "/NH"], capture_output=True, text=True).stdout
    ours = {int(l.split('","')[1]) for l in o.splitlines() if l.startswith('"')}
    found = []

    def see(h, _):
        pid = wintypes.DWORD()
        user32.GetWindowThreadProcessId(h, ctypes.byref(pid))
        r = wintypes.RECT()
        user32.GetWindowRect(h, ctypes.byref(r))
        if pid.value in ours and user32.IsWindowVisible(h) and r.right - r.left > 60:
            t, c = ctypes.create_unicode_buffer(512), ctypes.create_unicode_buffer(256)
            user32.GetWindowTextW(h, t, 512)
            user32.GetClassNameW(h, c, 256)
            found.append((h, c.value, t.value))
        return True

    user32.EnumWindows(ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)(see), 0)
    return found


def dialogs():
    """every window but the main one"""
    return [w for w in windows() if not w[1].startswith("WindowsForms10.Window.8.")]


def controls(handle, *kinds):
    from pywinauto import Desktop as Uia
    out = []
    for e in Uia(backend="uia").window(handle=handle).descendants():
        i = e.element_info
        if i.control_type in kinds:
            r = i.rectangle
            out.append((i.control_type, i.name or "", (r.left + r.right) / 2, (r.top + r.bottom) / 2))
    return out


def click(x, y):
    user32.SetCursorPos(int(x), int(y))
    time.sleep(0.15)
    for flag in (2, 4):
        user32.mouse_event(flag, 0, 0, 0, 0)
        time.sleep(0.06)


def front(h):
    user32.keybd_event(0x12, 0, 0, 0)      # Windows gives the foreground only after a key press
    user32.keybd_event(0x12, 0, 2, 0)
    user32.SetForegroundWindow(h)
    time.sleep(0.3)


def press(handle, name):
    """presses the button with this name in a dialog"""
    try:
        b = [c for c in controls(handle, "Button") if c[1] == name]
    except Exception:           # the dialog has closed in the meantime
        return False
    if b:
        front(handle)
        click(b[-1][2], b[-1][3])
    return bool(b)


def picture(path):
    """the whole screen, as a reader of the program sees it"""
    from PIL import ImageGrab
    ImageGrab.grab().save(path, optimize=True)


# ------------------------------------------------------------ the program
class Desktop:
    driver = None       # Playwright, started once

    def __init__(self, file, out):
        from playwright.sync_api import sync_playwright
        self.out = out
        os.makedirs(out, exist_ok=True)
        self.close()
        t = time.time()
        subprocess.Popen([EXE, file], creationflags=0x00000008 | 0x00000200)
        Desktop.driver = Desktop.driver or sync_playwright().start()
        self.view = None
        while self.view is None:
            if time.time() - t > 180:
                picture(os.path.join(out, "not-opened.png"))
                raise SystemExit("Power BI Desktop did not show the report view within 3 minutes")
            time.sleep(1)
            try:
                b = Desktop.driver.chromium.connect_over_cdp("http://127.0.0.1:9222")
                self.view = next((p for c in b.contexts for p in c.pages if "reportView" in p.url), None)
                self.browser = b
            except Exception:
                pass
        self.view.locator(".visualContainer:visible").first.wait_for(timeout=120000)
        time.sleep(4)
        self.quiet()
        log("opened", os.path.basename(file), "after", round(time.time() - t), "s")

    @staticmethod
    def close():
        for n in ("PBIDesktop.exe", "msmdsrv.exe", "msedgewebview2.exe", "Microsoft.Mashup.Container*"):
            subprocess.run(["taskkill", "/F", "/IM", n], capture_output=True)
        time.sleep(2)

    def visible(self, locator):
        return [locator.nth(i) for i in range(locator.count()) if locator.nth(i).is_visible()]

    def quiet(self):
        """closes the teaching bubbles of a new installation"""
        for _ in range(6):
            b = self.visible(self.view.locator(".cdk-overlay-container button[aria-label='Close'], .tutorial-popup button, .tutorial-popup [role=button]"))
            if not b:
                return
            try:
                b[-1].click(timeout=2000)
            except Exception:
                b[-1].evaluate("e => e.click()")
            time.sleep(0.6)

    def dialog_texts(self):
        """{window: what it says}; the program's own dialogs are web pages, the others are read through UI Automation"""
        texts = {}
        for h, _, title in dialogs():
            try:
                texts[h] = " / ".join([title] + [c[1] for c in controls(h, "Text")])
            except Exception:           # closed in the meantime
                continue
        return texts

    def refresh(self, limit=150):
        """Refresh, as a reader does it; the first time the program asks how to connect: Anonymous, Connect"""
        for attempt in (1, 2):
            self.quiet()
            now = self.visible(self.view.locator("button:has-text('Refresh now')"))
            if now:
                now[0].click()
            else:
                self.visible(self.view.get_by_role("button", name="Refresh", exact=True))[0].click()
                time.sleep(1.5)
                for item in self.visible(self.view.locator("[role=menuitem]", has_text="Schema and data")):     # the ribbon asks what
                    item.click()
            t, asked = time.time(), []
            time.sleep(3)
            while time.time() - t < limit:
                d = dialogs()
                if not d:
                    time.sleep(3)
                    if not dialogs():
                        log("refreshed in", round(time.time() - t), "s; dialogs:", asked or "none")
                        return asked
                    continue
                for h, text in self.dialog_texts().items():
                    if "Access Web content" in text:
                        picture(os.path.join(self.out, "dialog-connect.png"))
                        asked.append("Access Web content: Anonymous")
                        press(h, "Connect")
                        break
                    if "rror" in text or "Privacy" in text:
                        picture(os.path.join(self.out, "dialog-error.png"))
                        raise SystemExit("refresh failed: " + text[:1500])
                time.sleep(1.5)
            picture(os.path.join(self.out, f"refresh-timeout-{attempt}.png"))
            log("no end of the refresh after", limit, "s; attempt", attempt)
            for h, _, _ in dialogs():
                press(h, "Cancel")
            time.sleep(10)
        raise SystemExit("the refresh did not end")

    def dax(self, queries):
        """{name: DAX query} -> {name: rows}, answered by the engine inside Power BI Desktop"""
        q, a = os.path.join(self.out, "dax-in.json"), os.path.join(self.out, "dax-out.json")
        with open(q, "w", encoding="utf-8") as f:
            json.dump(queries, f)
        subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", os.path.join(HERE, "dax.ps1"), q, a], check=True)
        with open(a, encoding="utf-8") as f:
            r = json.load(f)
        os.remove(q), os.remove(a)
        return r

    def page(self, title):
        """opens a page by its tab"""
        for _ in range(20):
            tab = [t for t in self.visible(self.view.locator("[role=tab].section")) if t.inner_text().split() in (title.split(), title.split() + ["x"])]
            if tab:
                tab[0].click()
                return self.settle()
            self.quiet()
            time.sleep(1)
        picture(os.path.join(self.out, "no-tab.png"))
        raise SystemExit(f"the page tab {title} is not there")

    def offers(self):
        """opens the selector of a drill-through page (its only one) and returns the items it offers"""
        self.settle(1)
        self.visible(self.view.locator(".displayArea .slicer-dropdown-menu"))[0].click()
        time.sleep(2)
        return self.visible(self.view.locator(".slicer-dropdown-popup .slicerItemContainer"))

    def choose(self, not_this):
        """picks another item than the given one in the selector; returns its name, or None when there is no other"""
        for item in self.offers():
            name = item.inner_text().strip()
            if name and name not in (not_this, "Select all"):
                item.click()
                break
        else:
            name = None
        self.view.keyboard.press("Escape")
        self.settle()
        return name

    def settle(self, wait=3.5):
        """waits until no visual is busy"""
        time.sleep(wait)
        for _ in range(60):
            if not self.visible(self.view.locator(".displayArea .circle, .displayArea spinner, .displayArea .loading-spinner")):
                break
            time.sleep(0.5)

    def text(self):
        """what the report page shows"""
        return self.view.evaluate("document.querySelector('.displayArea').innerText")

    def shows(self, *wanted):
        """waits until the page shows these texts; returns the missing ones"""
        for _ in range(20):
            t = " ".join(self.text().split())
            missing = [w for w in wanted if w not in t]
            if not missing:
                return []
            time.sleep(0.5)
        return missing

    def canvas_picture(self, name):
        """the report page only"""
        self.view.mouse.move(4, 600)
        time.sleep(0.8)
        box = self.view.evaluate("(() => { const b = document.querySelector('.displayArea').getBoundingClientRect();"
                                 " return {x: b.x, y: b.y, width: b.width, height: b.height} })()")
        self.view.screenshot(path=os.path.join(self.out, name + ".png"), clip=box)

    def window_picture(self, name):
        picture(os.path.join(self.out, name + ".png"))

    def visual(self, title):
        """the visual whose title starts with this text"""
        v = self.view.locator(".visualContainer").filter(has=self.view.locator(".visualTitle", has_text=title))
        return self.visible(v)[0]

    def bar(self, title, value=None):
        """a bar of the chart with this title: the one whose value is nearest to this number, or the longest"""
        b = [(e.bounding_box()["width"], e) for e in self.visible(self.visual(title).locator("rect.bar"))]
        if value is None:
            return max(b, key=lambda x: x[0])[1]

        def far(e):
            t = (e.get_attribute("aria-label") or "").replace(",", "")
            return abs(float(t.rstrip("%")) / (100 if t.endswith("%") else 1) - value) if t not in ("", "null") else 1e9
        return min((e for _, e in b), key=far)

    def cell(self, title, text):
        """the first cell with this text in the table with this title"""
        return self.visible(self.visual(title).locator("[role=gridcell]", has_text=text))[0]

    def press_button(self, text):
        """follows a button of the report (Ctrl + click while editing)"""
        self.visible(self.view.locator(f"text={text}"))[0].click(modifiers=["Control"])
        self.settle(5)

    def drill(self, mark, page):
        """right click on a mark, Drill through, page"""
        mark.click(button="right")
        time.sleep(1.5)
        self.visible(self.view.locator("[role=menuitem]", has_text="Drill through"))[0].hover()
        time.sleep(1.5)
        self.visible(self.view.locator("[role=menuitem]", has_text=page))[-1].click()
        self.settle(5)

    def set_parameters(self, values):
        """gives Power Query parameters other values in the open model; the loaded data stays"""
        subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", os.path.join(HERE, "parameters.ps1")]
                       + [f"{k}={v}" for k, v in values.items()], check=True)
        time.sleep(3)

    def save_pbix(self, path):
        """File > Save as > Browse this device > Power BI file (*.pbix)"""
        from pywinauto import Application
        if os.path.exists(path):
            os.remove(path)
        self.visible(self.view.locator("[role=tab]", has_text="File"))[0].click()
        time.sleep(2)
        self.visible(self.view.locator("text=Save as"))[0].click()
        time.sleep(2)
        self.visible(self.view.locator("text=Browse this device"))[0].click(no_wait_after=True)
        for _ in range(30):
            time.sleep(1)
            h = [w[0] for w in windows() if w[1] == "#32770"]
            if h:
                break
        box = Application(backend="win32").connect(handle=h[0]).window(handle=h[0])
        for _ in range(20):             # the dialog fills its lists a moment after it has appeared
            kinds = next((c for c in box.descendants() if c.friendly_class_name() == "ComboBox" and any("*.pbix" in t for t in c.item_texts())), None)
            if kinds:
                break
            time.sleep(1)
        kinds.select(next(i for i, t in enumerate(kinds.item_texts()) if "*.pbix" in t))
        time.sleep(1)
        next(c for c in box.descendants() if c.class_name() == "Edit").set_edit_text(path)
        time.sleep(0.5)
        save = next(c for c in box.descendants() if c.class_name() == "Button" and c.window_text().replace("&", "") == "Save")
        for i in range(60):
            if i == 0:
                save.click()
            elif i % 8 == 0 and any(w[0] == h[0] for w in windows()):      # the window was not ready and the click was lost: once more
                front(h[0])
                save.click_input()
            time.sleep(1)
            if os.path.exists(path) and not dialogs():
                time.sleep(2)
                log("saved", os.path.basename(path), os.path.getsize(path), "bytes")
                return
        picture(os.path.join(self.out, "not-saved.png"))
        raise SystemExit("the .pbix file was not saved")
