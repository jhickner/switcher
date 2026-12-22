import json
import os
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.path.join(ROOT, "build/Switcher.app/Contents/MacOS/switcher")
WORLD = os.path.join(ROOT, "pilot/world.json")
OUT = os.path.join(ROOT, "pilot/out")
BUDGET = 60
LIVE_SOCK = os.path.expanduser("~/Library/Caches/switcher/ctl.sock")

for k in list(os.environ):
    if k.endswith("_API_KEY") or k.endswith("AUTH_TOKEN"):
        del os.environ[k]


class Fail(Exception):
    pass


class Ctl:
    def __init__(self, path):
        self.path = path

    def send(self, line):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.connect(self.path)
        s.sendall((line + "\n").encode())
        out = b""
        while True:
            b = s.recv(65536)
            if not b:
                break
            out += b
        s.close()
        r = out.decode().strip()
        if r.startswith("error"):
            raise Fail(f"{line}: {r}")
        return r

    def state(self):
        return json.loads(self.send("state"))

    def key(self, *ks):
        self.send("key " + " ".join(ks))
        return self.state()

    def clock(self, a):
        self.send("clock " + a)
        return self.state()

    def reset(self):
        self.send("reset " + WORLD)


def check(cond, msg, st=None):
    if not cond:
        extra = ""
        if st is not None:
            extra = "\n  sel=%s footer=%r rows=%s" % (st.get("sel"), st.get("footer"), [r["id"] for r in st.get("rows", [])])
        raise Fail(msg + extra)


def ids(st):
    return [r["id"] for r in st["rows"]]


def row(st, rid):
    for r in st["rows"]:
        if r["id"] == rid:
            return r
    return None


def g_open(c):
    c.reset()
    st = c.key("opt-tab")
    check(st["open"] and not st["shown"], "panel open but not shown before showDelay", st)
    st = c.clock("+60")
    check(st["shown"], "panel shown after showDelay", st)
    check(st["sel"] == "a:so.stencil.tern", "selection lands on the previous app", st)
    check(ids(st)[:3] == ["a:com.google.Chrome", "t:202", "t:203"], "Chrome first with popped tabs under it", st)
    check(row(st, "a:com.google.Chrome")["count"] == "14", "Chrome shows tab count", st)
    check(row(st, "a:so.stencil.tern")["count"] == "2", "multi-window app shows window count", st)
    check(row(st, "a:com.apple.Notes")["detail"] == "Groceries", "detail is the window title", st)
    check(row(st, "a:com.spotify.client") is None, "drawer apps hidden while closed", st)
    check(st["footer"] == "6 more running | ` Drawer", "footer counts the drawer", st)
    check(st["height"] == 5 + 28 + 24 * 2 + 28 * 5 + 7 + 2 + 1 + 30 + 2, "height matches layout: %s" % st["height"], st)
    st = c.key("esc")
    check(not st["open"] and st["log"] == [], "esc cancels without switching", st)


def g_quick(c):
    c.reset()
    st = c.key("opt-tab", "release")
    check(not st["shown"] and not st["open"], "quick tap never shows the panel", st)
    check(st["log"] == ["activate app 101"], "quick tap flips to previous app", st)
    c.clock("settle")
    check(not c.state()["panelVisible"], "panel stays hidden after timers", None)


def g_nav(c):
    c.reset()
    c.key("opt-tab")
    st = c.key("tab")
    check(st["sel"] == "a:com.todesktop.2601167vjw8xe", "tab moves down", st)
    st = c.key("shift-tab", "shift-tab")
    check(st["sel"] == "t:203", "shift-tab moves up onto popped tab", st)
    st = c.key("up", "up", "up")
    check(st["sel"] == "a:com.apple.finder", "up wraps to the bottom", st)
    st = c.key("down")
    check(st["sel"] == "a:com.google.Chrome", "down wraps to the top", st)
    st = c.key("opt-tab")
    check(st["sel"] == "t:202", "opt-tab while open moves", st)
    st = c.key("release")
    check(st["log"] == ["activate tab 1 202"], "release on a popped tab switches to that tab", st)
    c.reset()
    st = c.key("opt-shift-tab")
    check(st["sel"] == "a:com.apple.finder", "opt-shift-tab starts at the end", st)
    c.key("esc")


def g_drawer(c):
    c.reset()
    c.key("opt-tab")
    st = c.key("grave")
    check(st["drawerOpen"] and st["sel"] == "a:com.spotify.client", "` opens drawer and selects its first row", st)
    check("hairline" in ids(st), "hairline separates drawer", st)
    check(row(st, "a:at.obdev.LaunchBar") is not None, "windowless apps land in the drawer", st)
    check(row(st, "a:com.spotify.client")["drawer"], "drawer rows are marked", st)
    check(st["footer"] == "Drawer open | ` Close", "footer says drawer open", st)
    st = c.key("grave")
    check(not st["drawerOpen"] and st["sel"] == "a:so.stencil.tern", "` closes drawer, selection returns", st)
    c.key("grave", "down")
    st = c.key("release")
    check(st["log"] == ["activate app 107"], "switch to a drawer app", st)


def tab_world(c, name, change):
    w = json.load(open(WORLD))
    change(w["tabs"])
    f = os.path.join(os.path.dirname(c.config), name + ".json")
    json.dump(w, open(f, "w"))
    c.send("reset " + f)


def one_window(tabs):
    for t in tabs:
        t["window"] = 1
        t["active"] = t["id"] == 201


def col(st, i):
    return st["columns"][i]


def to_chrome(c):
    st = c.key("opt-tab")
    st = c.key(*["up"] * st["nav"].index(st["sel"]))
    check(st["sel"] == "a:com.google.Chrome", "on Chrome", st)
    return st


def on_screen(st):
    x0, y0, x1, y1 = st["area"]
    f = st["fan"]
    check(f["x"] + f["width"] <= x1 - 8 and st["origin"][0] >= x0 + 8, "fan-out fits across the screen: %s" % f, st)
    check(st["origin"][1] - f["height"] >= y0 + 8, "fan-out fits down the screen: %s" % f, st)


def g_tabs(c):
    tab_world(c, "one", one_window)
    st = to_chrome(c)
    check(len(st["columns"]) == 1 and col(st, 0)["name"] == "Window" and col(st, 0)["count"] == "12 +2 popped out", "one window gives one column", st)
    check(col(st, 0)["items"][:3] == ["l:201", "l:204", "l:205"] and len(col(st, 0)["items"]) == 12, "popped tabs are left out of the column", st)
    check(row(st, "t:202") is not None, "popped rows stay in the app list", st)
    st = c.key("right")
    check(st["sel"] == "l:201" and st["column"] == 0, "→ lands on the active tab", st)
    check(st["footer"] == "← Back to apps | ` Drawer", "footer offers back", st)
    st = c.key("down")
    check(st["sel"] == "l:204", "down moves to Sprint 42", st)
    st = c.key("p")
    check(st["sel"] == "t:204" and row(st, "t:204")["fresh"], "P pops out and selects the new row", st)
    check("linear.app/*" in st["config"]["popOut"], "rule saved", st)
    check("l:204" not in col(st, 0)["items"] and col(st, 0)["count"] == "11 +3 popped out", "the tab leaves its column at once", st)
    check(st["toast"]["text"] == "Sprint 42 popped out" and st["toast"]["sub"] == "matches linear.app/*", "toast names the rule", st)
    saved = json.load(open(c.config))
    check("linear.app/*" in saved["popOut"], "rule written to config file", None)
    st = c.key("z")
    check("linear.app/*" not in st["config"]["popOut"] and row(st, "t:204") is None, "Z undoes the pop-out", st)
    check(st["sel"] == "l:204", "undo returns to the tab", st)
    st = c.key(*["down"] * 8)
    check(st["sel"] == "l:216", "down moves through the column", st)
    st = c.key("x")
    check(st["log"] == ["close tab 1 216"] and "l:216" not in col(st, 0)["items"], "X closes the tab", st)
    check(st["sel"] == "l:217", "selection moves to next tab", st)
    st = c.key("down", "down")
    check(st["sel"] == "l:201", "down wraps inside the column", st)
    st = c.key("left")
    check(st["sel"] == "a:com.google.Chrome" and st["fan"], "← goes back to apps", st)
    st = c.key("down")
    check(st["sel"] == "t:202", "on popped Inbox", st)
    st = c.key("p")
    check("mail.google.com/*" not in st["config"]["popOut"] and row(st, "t:202") is None, "P on popped tab folds it back", st)
    check(st["sel"] == "l:202" and col(st, 0)["items"][:3] == ["l:201", "l:202", "l:204"], "the tab is selected back in its place in the column", st)
    st = c.key("z")
    check(st["sel"] == "t:202" and "l:202" not in col(st, 0)["items"], "Z pops it out again", st)
    c.send("icon t:203 pop")
    st = c.state()
    check(st["sel"] == "l:203" and row(st, "t:203") is None, "hover icon folds back", st)
    c.send("icon l:203 pop")
    st = c.state()
    check(st["sel"] == "t:203" and "l:203" not in col(st, 0)["items"], "hover icon pops out", st)
    c.key("esc")

    def spread(tabs):
        tabs[0]["active"], tabs[1]["active"] = False, True
        tabs.append({"window": 3, "id": 301, "title": "Mail settings", "url": "https://mail.google.com/settings", "active": True})
        tabs.append({"window": 4, "id": 401, "title": "Page 4.1", "url": "https://site4.example.com/1", "active": True})

    tab_world(c, "spread", spread)
    st = to_chrome(c)
    check([(x["name"], x["count"]) for x in st["columns"]] == [("Window 1", "3 +2 popped out"), ("Window 2", "9"), ("Window 4", "1")], "an all-popped window gets no column", st)
    seen = [i[2:] for x in st["columns"] for i in x["items"]] + [i[2:] for i in ids(st) if i.startswith("t:")]
    check(len(seen) == len(set(seen)) == 16, "every tab shows exactly once", st)
    check(row(st, "t:202")["active"] and row(st, "t:301")["active"] and not row(st, "t:203")["active"], "active popped tabs are marked in the list", st)
    c.clock("+60")
    os.makedirs(OUT, exist_ok=True)
    c.send("shot " + os.path.join(OUT, "20-once.png"))
    st = c.key("right")
    check(st["sel"] == "l:201", "a column whose active tab is popped out opens on its first tab", st)
    st = c.key("right")
    check(st["footer"].startswith("← Window 1   → Window 4"), "footer names the next column", st)
    st = c.key("right", "p")
    check(st["sel"] == "t:401" and len(st["columns"]) == 2, "popping a window's last tab drops its column", st)
    st = c.key("p")
    check(st["sel"] == "l:401" and len(st["columns"]) == 3, "folding it back brings the column back", st)
    st = c.key("left", "left", "w")
    check(st["toast"]["text"] == "Closed window, 5 tabs" and row(st, "t:202") is None, "W closes a window with its popped-out tabs", st)
    c.key("esc")

    tab_world(c, "allpopped", lambda tabs: tabs.__delitem__(slice(0, len(tabs))) or tabs.extend(
        {"window": w, "id": w, "title": "Inbox %d" % w, "url": "https://mail.google.com/%d" % w, "active": True} for w in (1, 2)))
    st = c.key("opt-tab", "up", "up", "up", "right")
    check(st["sel"] == "a:com.google.Chrome" and st["fan"] is None, "all tabs popped out means no fan-out", st)
    st = c.key("down", "p")
    check(st["fan"] and len(st["columns"]) >= 1 and st["sel"] == "l:1", "folding back opens the fan-out", st)
    c.key("esc")


def g_fanout(c):
    def many(n, long=0):
        def f(tabs):
            tabs[5]["minimized"] = True
            for i in range(long):
                tabs.append({"window": 2, "id": 2000 + i, "title": "Extra page number %d with a long title" % i, "url": "https://docs.example.com/x%d" % i, "active": False})
            for w in range(3, n + 1):
                for i in range(3):
                    tabs.append({"window": w, "id": w * 100 + i, "title": "Page %d.%d" % (w, i), "url": "https://site%d.example.com/%d" % (w, i), "active": i == 1})
        return f

    def again(name):
        c.send("reset " + os.path.join(os.path.dirname(c.config), name + ".json"))
        return to_chrome(c)

    os.makedirs(OUT, exist_ok=True)
    tab_world(c, "four", many(4, 40))
    st = c.key("opt-tab")
    at, h = st["origin"], st["height"]
    check(st["columns"] and st["fan"]["pid"] == 101, "multi-window app fans its windows out", st)
    st = c.key("tab")
    check(st["fan"] is None and st["origin"] == at, "single-window app has no fan-out, list stays put", st)
    st = c.key("up", "up", "up", "up")
    check(st["sel"] == "a:com.google.Chrome" and st["column"] is None, "Chrome selected, no arrow pressed", st)
    check(st["origin"] == at and st["height"] == h, "app list doesn't move when the fan-out opens", st)
    check([(x["name"], x["detail"], x["count"]) for x in st["columns"]] == [
        ("Window 1", "", "3 +2 popped out"), ("Window 2", "minimized", "49"), ("Window 3", "", "3"), ("Window 4", "", "3")], "one column per window", st)
    check(all(x["visible"] for x in st["columns"]), "all columns visible at once", st)
    check([x["active"] for x in st["columns"]] == [["l:201"], ["l:210"], ["l:301"], ["l:401"]], "active tab marked per window", st)
    check(col(st, 1)["below"] > 0 and col(st, 0)["below"] == 0, "only the long column is cut", st)
    on_screen(st)
    c.clock("+60")
    c.send("shot " + os.path.join(OUT, "13-fanout.png"))
    c.send("scroll c:2 5")
    st = c.state()
    check(col(st, 1)["above"] == 5 and st["sel"] == "a:com.google.Chrome", "wheel scrolls one column", st)
    st = c.key("down")
    check(st["sel"] == "t:202" and st["fan"], "tab goes on to the popped rows", st)
    st = c.key("down", "down")
    check(st["sel"] == "a:so.stencil.tern" and st["fan"]["pid"] == 101 and st["origin"] == at, "moving past Chrome closes its fan-out", st)
    st = c.key("up", "up", "up", "right")
    check(st["sel"] == "l:201", "→ enters the first column", st)
    st = c.key("right")
    check(st["sel"] == "l:210" and st["footer"].startswith("← Window 1   → Window 3"), "→ moves to the second column", st)
    st = c.key("up")
    check(st["sel"] == "l:2039" and "l:2039" in col(st, 1)["rows"], "up wraps in the column and scrolls it", st)
    c.send("shot " + os.path.join(OUT, "14-fanout-long.png"))
    st = c.key("right", "right", "right")
    check(st["sel"] == "l:401", "→ stops at the last column", st)
    st = c.key("left", "left", "left")
    check(st["sel"] == "l:201", "← walks back", st)
    st = c.key("left", "left")
    check(st["sel"] == "a:com.google.Chrome", "← from the first column returns to the apps", st)
    st = c.key("release")
    check(st["log"] == ["activate app 100"], "release on Chrome just switches to Chrome", st)
    again("four")
    st = c.key("right", "right", "right", "down", "release")
    check(st["log"] == ["activate tab 3 302"], "release opens that tab in that window", st)
    again("four")
    c.send("hover l:402")
    check(c.state()["hover"] == "l:402", "tabs hover", None)
    c.send("click l:402")
    st = c.state()
    check(st["log"] == ["activate tab 4 402"] and not st["open"], "click picks a tab in another window", st)
    again("four")
    c.send("click g:2")
    check(c.state()["log"] == ["activate tab 2 210"], "clicking a heading raises that window on its current tab", None)
    tab_world(c, "twelve", many(12))
    st = to_chrome(c)
    f = st["fan"]
    check(f["columnWidth"] >= 180 and f["before"] == 0 and f["after"] > 0, "many windows narrow, then scroll", st)
    on_screen(st)
    c.send("shot " + os.path.join(OUT, "15-many-windows.png"))
    for _ in range(12):
        st = c.key("right")
        check(col(st, st["column"])["visible"], "selected column is always visible", st)
        on_screen(st)
    check(st["sel"] == "l:1201" and st["fan"]["after"] == 0, "→ reaches the last window", st)
    c.send("scroll columns -20")
    st = c.state()
    check(st["fan"]["before"] == 0 and st["sel"] == "l:1201", "sideways wheel scrolls the columns", st)
    c.key("esc")


def g_close(c):
    def world(tabs):
        for w, n in ((3, 28), (4, 1)):
            for i in range(n):
                tabs.append({"window": w, "id": w * 100 + i, "title": "Page %d.%d" % (w, i), "url": "https://site%d.example.com/%d" % (w, i), "active": i == n // 2})

    def begin():
        tab_world(c, "close", world)
        return to_chrome(c)

    names = lambda st: [x["id"] for x in st["columns"]]
    os.makedirs(OUT, exist_ok=True)
    begin()
    c.clock("+60")
    c.key("right", "right", "down")
    st = c.clock("+700")
    check(st["sel"] == "l:211" and st["footer"] == "W Close window  X Close tab  P Pop out", "footer shows both close keys", st)
    c.send("shot " + os.path.join(OUT, "17-close-hints.png"))
    st = c.key("x")
    check(st["log"] == ["close tab 2 211"] and st["sel"] == "l:212" and names(st) == ["c:1", "c:2", "c:3", "c:4"], "X closes the tab, next one selected, columns stay", st)
    st = c.key("up", "up", "x")
    check(st["sel"] == "l:217" and st["column"] == 1, "X on the bottom tab selects the one above", st)
    st = c.key("right", "right", "x")
    check(st["log"][-1] == "close tab 4 400" and st["sel"] == "l:314" and names(st) == ["c:1", "c:2", "c:3"], "X on a window's only tab goes to the next column over", st)
    st = c.key("left", "w")
    check(st["log"][-1] == "close tab window 2" and names(st) == ["c:1", "c:3"] and st["sel"] == "l:314", "W closes the window and selects in the neighbour", st)
    check(st["toast"]["text"] == "Closed window, 7 tabs" and not st["toast"]["undo"], "toast counts the tabs", st)
    st = c.key("w")
    check(st["toast"]["text"] == "Closed window, 28 tabs" and st["sel"] == "l:201" and st["column"] == 0, "W on the last column goes left", st)
    c.send("shot " + os.path.join(OUT, "18-closed-window.png"))
    st = c.key("w")
    check(st["sel"] == "a:com.google.Chrome" and st["open"] and not st["columns"], "last window falls back to the app row", st)
    c.key("esc")

    begin()
    c.send("hover g:3 close")
    c.send("shot " + os.path.join(OUT, "19-close-icon.png"))
    c.send("icon g:3 close")
    st = c.state()
    check(st["log"] == ["close tab window 3"] and names(st) == ["c:1", "c:2", "c:4"] and st["sel"] == "a:com.google.Chrome", "column header icon closes that window", st)
    c.send("hover none")
    st = c.key("down", "w")
    check(st["log"][-1] == "close tab 1 202", "W on a popped row closes just that tab", st)
    c.key("esc")
    begin()
    st = c.key("down", "x")
    check(st["log"] == ["close tab 1 202"], "X on a popped row closes the same tab", st)
    c.key("esc")
    c.reset()
    st = c.key("opt-tab", "right", "x")
    check(st["log"] == ["close window 101 21"], "X on a window row acts like W", st)
    c.key("esc")
    c.reset()
    st = c.key("opt-tab", "tab", "tab", "x")
    check(st["log"] == ["close window 103 41"], "X on an app row acts like W", st)
    c.key("esc")

    c.reset()
    cfg = json.load(open(c.config))
    cfg["activation"] = "command"
    with open(c.config, "w") as f:
        json.dump(cfg, f)
    os.utime(c.config, (time.time() + 2, time.time() + 2))
    ev = lambda *a: c.send("event " + " ".join(a))
    ev("down", "48", "cmd")
    c.key("up", "up", "up", "right")
    for code, k, did in (("7", "X", "close tab 1 201"), ("13", "W", "close tab window 1")):
        n = len(c.state()["log"])
        check(ev("down", code, "cmd,repeat") == "swallowed" and len(c.state()["log"]) == n, "a held %s doesn't repeat" % k)
        check(ev("down", code, "cmd") == "swallowed" and ev("down", code, "cmd,repeat") == "swallowed" and ev("up", code, "cmd") == "swallowed", "⌘%s never reaches the front app" % k)
        st = c.state()
        check(st["log"][n:] == [did], "⌘%s closes once: %s" % (k, did), st)
    check(st["sel"] == "l:210", "⌘W lands in the next window", st)
    c.key("esc")
    for code, k in (("7", "X"), ("13", "W")):
        ev("down", "48", "cmd")
        ev("down", code, "cmd")
        c.key("esc")
        check(ev("down", code, "cmd,repeat") == "swallowed" and ev("up", code, "cmd") == "swallowed", "%s held while the panel closes never reaches the front app" % k)
        check(ev("down", code, "cmd") == "passed" and ev("up", code, "cmd") == "passed", "⌘%s passes through once the panel is closed" % k)


def g_windows(c):
    c.reset()
    st = c.key("opt-tab")
    check(st["fan"]["pid"] == 101 and col(st, 0)["rows"] == ["w:21", "w:22"], "multi-window app lists its windows", st)
    st = c.key("right")
    check(st["sel"] == "w:21", "→ enters the windows", st)
    st = c.key("down", "release")
    check(st["log"] == ["activate window 101 22"], "release switches to that window", st)
    c.reset()
    c.key("opt-tab", "tab")
    st = c.key("right")
    check(st["fan"] is None and st["sel"] == "a:com.todesktop.2601167vjw8xe", "→ on a single-window app does nothing", st)
    c.key("esc")


def g_actions(c):
    c.reset()
    c.key("opt-tab", "tab", "tab")
    st = c.state()
    check(st["sel"] == "a:com.apple.MobileSMS", "on Messages", st)
    st = c.key("m")
    check(st["drawerOpen"] and row(st, "a:com.apple.MobileSMS")["drawer"], "M moves to drawer and opens it", st)
    check(st["sel"] == "a:com.apple.MobileSMS", "selection follows", st)
    check(ids(st).index("a:com.apple.MobileSMS") > ids(st).index("hairline"), "row sits below the hairline", st)
    check(st["toast"]["text"] == "Messages moved to Drawer", "toast", st)
    check("com.apple.MobileSMS" in st["config"]["drawer"], "config updated", st)
    st = c.key("m")
    check(not row(st, "a:com.apple.MobileSMS")["drawer"] and "com.apple.MobileSMS" in st["config"]["desk"], "M on a drawer row moves it back", st)
    st = c.key("z")
    check(row(st, "a:com.apple.MobileSMS")["drawer"], "Z undoes the second move", st)
    st = c.key("z")
    check(not row(st, "a:com.apple.MobileSMS")["drawer"] and st["config"]["drawer"].count("com.apple.MobileSMS") == 0, "Z undoes the first move", st)
    c.key("esc")
    c.reset()
    c.key("opt-tab", "tab", "tab", "tab")
    st = c.key("n")
    check(row(st, "a:com.apple.Notes")["struck"] and row(st, "a:com.apple.Notes")["detail"] == "hidden", "N strikes the row", st)
    check(st["sel"] == "a:com.apple.finder", "selection moves to the next row", st)
    check("a:com.apple.Notes" not in st["nav"], "struck row is skipped", st)
    check(st["toast"]["sub"] == "app = com.apple.Notes", "toast names the filter rule", st)
    st = c.key("z")
    check(not row(st, "a:com.apple.Notes")["struck"] and st["sel"] == "a:com.apple.Notes", "Z restores and reselects", st)
    c.key("n", "esc", "opt-tab")
    st = c.state()
    check(row(st, "a:com.apple.Notes") is None, "never-shown app is gone next time", st)
    c.key("esc")
    c.reset()
    c.key("opt-tab", "tab", "tab")
    st = c.key("w")
    check(st["log"] == ["close window 103 41"], "W closes the app's window", st)
    check(st["toast"]["text"] == "Closed Rochel" and not st["toast"]["undo"], "close toast has no undo", st)
    st = c.key("q")
    check(st["log"][-1] == "quit 103" and row(st, "a:com.apple.MobileSMS") is None, "Q quits", st)
    check(st["sel"] == "a:com.apple.Notes", "selection moves on after quit", st)
    c.key("esc")


def g_hints(c):
    c.reset()
    c.key("opt-tab")
    st = c.clock("+699")
    check(not st["hints"], "no hints before the pause", st)
    st = c.clock("+1")
    check(st["hints"], "hints after the pause", st)
    check(st["footer"] == "W Close window  Q Quit  M To Drawer  N Never show", "footer spells out keys", st)
    st = c.key("tab")
    check(not st["hints"], "keys hide hints", st)
    st = c.clock("+700")
    check(st["hints"], "hints return after another pause", st)
    c.key("esc")


def g_mouse(c):
    c.reset()
    c.key("opt-tab")
    c.clock("+60")
    c.send("hover a:com.apple.Notes")
    st = c.state()
    check(st["hover"] == "a:com.apple.Notes" and st["sel"] == "a:so.stencil.tern", "hover leaves selection alone", st)
    c.send("icon a:com.apple.Notes never")
    st = c.state()
    check(row(st, "a:com.apple.Notes")["struck"], "hover icon never-shows", st)
    c.send("icon a:com.apple.MobileSMS move")
    st = c.state()
    check(row(st, "a:com.apple.MobileSMS")["drawer"], "hover icon moves to drawer", st)
    c.send("click a:com.todesktop.2601167vjw8xe")
    st = c.state()
    check(not st["open"] and st["log"] == ["activate app 102"], "click switches", st)


def g_config(c):
    c.reset()
    cfg = json.load(open(c.config))
    cfg["never"] = ["com.apple.finder"]
    cfg["popOut"].append("github.com/*")
    time.sleep(0.01)
    with open(c.config, "w") as f:
        json.dump(cfg, f)
    os.utime(c.config, (time.time() + 2, time.time() + 2))
    st = c.key("opt-tab")
    check(row(st, "a:com.apple.finder") is None, "hand-edited never list applies on next open", st)
    check(row(st, "t:205") is not None, "hand-edited popOut rule applies", st)
    c.key("esc")


def g_activation(c):
    c.reset()
    ev = lambda *a: c.send("event " + " ".join(a))
    check(ev("down", "48", "opt") == "swallowed", "option: ⌥Tab is swallowed")
    check(c.state()["open"], "option: ⌥Tab opens the panel")
    ev("up", "48", "opt")
    check(ev("flags", "58") == "passed", "option: releasing ⌥ passes through")
    st = c.state()
    check(not st["open"] and st["log"] == ["activate app 101"], "option: release ⌥ switches", st)
    check(ev("down", "48", "cmd") == "passed", "option: ⌘Tab left to macOS")
    check(not c.state()["open"], "option: ⌘Tab doesn't open the panel")
    c.reset()
    cfg = json.load(open(c.config))
    cfg["activation"] = "command"
    with open(c.config, "w") as f:
        json.dump(cfg, f)
    os.utime(c.config, (time.time() + 2, time.time() + 2))
    check(ev("down", "48", "cmd") == "swallowed", "command: ⌘Tab is swallowed")
    st = c.state()
    check(st["open"] and st["sel"] == "a:so.stencil.tern", "command: ⌘Tab opens on the previous app", st)
    check(ev("up", "48", "cmd") == "swallowed", "command: ⌘Tab key-up swallowed")
    check(ev("down", "48", "cmd,shift") == "swallowed", "command: ⌘⇧Tab swallowed")
    check(ev("down", "125", "cmd") == "swallowed", "command: panel keys swallowed while ⌘ held")
    check(ev("down", "13", "cmd") == "swallowed", "command: ⌘W goes to the panel, not the app")
    check(ev("down", "48", "opt") == "swallowed", "command: open panel still eats Tab")
    ev("flags", "55", "cmd")
    check(c.state()["open"], "command: panel stays open while ⌘ held")
    check(ev("flags", "55") == "passed", "command: releasing ⌘ passes through")
    st = c.state()
    check(not st["open"] and len(st["log"]) >= 1 and st["log"][-1].startswith("activate"), "command: release ⌘ switches", st)
    check(ev("down", "48", "opt") == "passed", "command: ⌥Tab left alone")
    check(ev("down", "12", "cmd") == "passed", "command: ⌘Q passes when closed")
    check(ev("down", "48", "cmd,ctrl") == "passed", "command: ⌃⌘Tab passes")


def g_shots(c):
    os.makedirs(OUT, exist_ok=True)
    def shot(name):
        p = os.path.join(OUT, name + ".png")
        r = c.send("shot " + p)
        check(r == p and os.path.getsize(p) > 10000, "shot " + name, None)
    c.reset()
    c.key("opt-tab")
    c.clock("+60")
    shot("01-desk")
    c.key("grave")
    shot("02-drawer")
    c.key("grave", "up", "up", "up", "right", "right", "down", "down")
    shot("03-chrome-tabs")
    c.key("p")
    shot("04-popped")
    c.key("down", "down", "down", "down")
    c.clock("+700")
    shot("05-hints")
    c.key("tab")
    c.send("hover a:com.apple.Notes")
    shot("06-hover")
    c.send("hover none")
    c.key("up", "m")
    shot("07-moved")
    c.key("z", "tab", "n")
    shot("08-never")
    c.key("esc")
    c.send("reload")
    cfg = json.load(open(c.config))
    cfg["appearance"] = "dark"
    with open(c.config, "w") as f:
        json.dump(cfg, f)
    os.utime(c.config, (time.time() + 4, time.time() + 4))
    c.key("opt-tab", "grave")
    shot("09-dark")
    c.key("grave", "up", "up", "up")
    shot("16-fanout-dark")
    c.key("esc")


def g_live(_):
    c = Ctl(LIVE_SOCK)
    st = c.state()
    check(st["trusted"] and st["tap"], "installed app is trusted and the key tap is on: trusted=%s tap=%s" % (st["trusted"], st["tap"]), None)
    check(len(st["apps"]) > 0 and st["windows"] > 0, "real apps and windows listed", None)
    c.send("key opt-tab")
    t0 = time.time()
    while not c.state()["panelVisible"]:
        check(time.time() - t0 < 2, "live panel appears", None)
        time.sleep(0.02)
    st = c.state()
    os.makedirs(OUT, exist_ok=True)
    p = os.path.join(OUT, "live.png")
    c.send("shot " + p)
    c.send("key esc")
    print("    live: %d rows, %d tabs, tabError=%r, shot %s" % (len(st["rows"]), st["tabs"], st["tabError"], p))


def g_slack(c):
    w = json.load(open(WORLD))
    w["apps"].insert(1, {"pid": 300, "bundle": "com.tinyspeck.slackmacgap", "name": "Slack", "hidden": False,
                         "windows": [{"id": 30, "title": "general - Acme - Slack", "minimized": False}]})
    w["channels"] = [{"id": "C01AAAAAAA", "name": "penske-env-deployments", "detail": "new messages", "dm": False},
                     {"id": "D02BBBBBBB", "name": "Tom Berg", "detail": "DM · 2 new", "dm": True}]
    f = os.path.join(os.path.dirname(c.config), "slack.json")
    json.dump(w, open(f, "w"))
    c.send("reset " + f)
    st = c.key("opt-tab")
    i = ids(st).index("a:com.tinyspeck.slackmacgap")
    check(ids(st)[i + 1:i + 3] == ["s:C01AAAAAAA", "s:D02BBBBBBB"], "unread channels sit under Slack", st)
    r = row(st, "s:D02BBBBBBB")
    check(r["kind"] == "channel" and r["name"] == "Tom Berg" and r["detail"] == "DM · 2 new", "channel row shows name and count", st)
    while c.state()["sel"] != "s:D02BBBBBBB":
        c.key("tab")
    st = c.clock("settle")
    check(st["footer"] == "" or "Close" not in st["footer"], "channel rows offer no close/pop hints", st)
    os.makedirs(OUT, exist_ok=True)
    c.send("shot " + os.path.join(OUT, "10-slack.png"))
    st = c.key("release")
    check(st["log"] == ["activate channel D02BBBBBBB"], "release on a channel jumps to it", st)
    check("s:D02BBBBBBB" not in ids(c.key("opt-tab")), "jumped channel drops off as read", None)
    c.key("esc")


def g_appearance(c):
    w = json.load(open(WORLD))
    w["config"]["appearance"] = "system"
    f = os.path.join(os.path.dirname(c.config), "system.json")
    json.dump(w, open(f, "w"))
    c.send("system light")
    c.send("reset " + f)
    os.makedirs(OUT, exist_ok=True)
    st = c.key("opt-tab", "grave")
    check(not st["dark"] and not st["fxDark"], "system light: panel light", st)
    c.send("shot " + os.path.join(OUT, "11-light.png"))
    c.send("system dark")
    st = c.state()
    check(st["open"] and st["dark"] and st["fxDark"], "system turns dark while open: panel flips live", st)
    c.send("shot " + os.path.join(OUT, "12-dark.png"))
    c.send("system light")
    st = c.state()
    check(not st["dark"] and not st["fxDark"], "system back to light: panel flips back", st)
    c.key("esc")
    w["config"]["appearance"] = "light"
    json.dump(w, open(f, "w"))
    c.send("system dark")
    c.send("reset " + f)
    check(not c.key("opt-tab")["dark"], "appearance light pins light over a dark system", None)
    c.key("esc")
    c.send("system light")


GROUPS = dict(open=g_open, quick=g_quick, nav=g_nav, drawer=g_drawer, tabs=g_tabs, fanout=g_fanout, close=g_close, windows=g_windows,
              actions=g_actions, hints=g_hints, mouse=g_mouse, config=g_config, activation=g_activation, shots=g_shots, slack=g_slack,
              appearance=g_appearance)
OPT_IN = dict(live=g_live)


def main():
    start = time.time()
    want = sys.argv[1:] or list(GROUPS)
    unknown = [g for g in want if g not in GROUPS and g not in OPT_IN]
    if unknown:
        print("unknown groups:", unknown, "available:", list(GROUPS) + list(OPT_IN))
        return 2
    tmp = tempfile.mkdtemp(prefix="switcher-pilot-")
    sock = os.path.join(tmp, "s.sock")
    cfg = os.path.join(tmp, "config.json")
    proc = None
    c = Ctl(sock)
    c.config = cfg
    if any(g in GROUPS for g in want):
        proc = subprocess.Popen([BIN, "--pilot", "--socket", sock, "--config", cfg], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        line = proc.stdout.readline().decode()
        if "ready" not in line:
            print("app failed to start:", line)
            return 1
    failed = []
    try:
        for g in want:
            t = time.time()
            try:
                (GROUPS.get(g) or OPT_IN[g])(c)
                print("ok   %-10s %.2fs" % (g, time.time() - t))
            except Fail as e:
                failed.append(g)
                print("FAIL %-10s %s" % (g, e))
    finally:
        if proc:
            try:
                c.send("quit")
            except Exception:
                pass
            proc.wait(timeout=5)
    total = time.time() - start
    print("%d/%d groups passed in %.1fs (budget %ds)" % (len(want) - len(failed), len(want), total, BUDGET))
    if failed:
        print("rerun: python3 pilot/pilot.py " + " ".join(failed))
    if total > BUDGET:
        print("FAIL over budget")
        return 1
    return 1 if failed else 0


sys.exit(main())
