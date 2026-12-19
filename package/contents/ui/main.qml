// OLED Blackout: KWin script for Plasma 6 (Wayland).
// Covers the configured outputs with a black window once neither the mouse
// cursor nor the focused window has been on them for the configured time.
// The overlay ignores input and disappears as soon as the cursor or focus
// returns to that output.
// When the oledblackout-idle helper reports that there was no input at all for a
// while ("away"), the outputs go black even with the cursor or focus on them,
// except for an output showing the focused window in fullscreen.

import QtQuick
import QtQml
// org.kde.kwin exports its own (uncreatable) "Window" type, which shadows
// QtQuick's Window, so the overlay window has to be referenced via a namespace.
import QtQuick.Window as QW
import org.kde.kwin

Item {
    id: root

    readonly property string overlayTitle: "OLED Blackout Overlay"
    property int timeoutMs: 60000
    property var managedNames: []
    property var lastActive: ({})
    property bool debug: false
    property bool paused: false
    property bool awayEnabled: true
    property bool away: false
    property bool hideCursor: false
    property bool loadedCursorEffect: false

    function log(message) {
        if (debug)
            console.log("oledblackout: " + message);
    }

    function loadConfig() {
        const seconds = Number(KWin.readConfig("TimeoutSeconds", 60));
        timeoutMs = Math.max(5, isNaN(seconds) ? 60 : seconds) * 1000;

        awayEnabled = Number(KWin.readConfig("AwayMinutes", 5)) !== 0;

        const raw = String(KWin.readConfig("Outputs", ""));
        // Each comma-separated entry starts with the output name. Anything
        // after it is the monitor description added by the settings dropdown
        // ("DP-1 - Brand Model") and is ignored.
        managedNames = raw.split(",").map(s => s.trim().split(/\s+/)[0]).filter(s => s.length > 0);

        const dbg = KWin.readConfig("Debug", false);
        debug = (dbg === true || String(dbg) === "true");

        if (managedNames.length === 0)
            console.warn("oledblackout: no monitors configured. Set 'Monitors to black out' (e.g. DP-1) in the script settings.");
        else
            log("managing " + managedNames.join(", ") + ", timeout " + (timeoutMs / 1000) + " s");
    }

    function rectContains(rect, x, y) {
        return x >= rect.x && x < rect.x + rect.width && y >= rect.y && y < rect.y + rect.height;
    }

    function findOutput(name) {
        const screens = Workspace.screens;
        for (let i = 0; i < screens.length; i++) {
            if (screens[i].name === name)
                return screens[i];
        }
        return null;
    }

    function outputNameAt(x, y) {
        const screens = Workspace.screens;
        for (let i = 0; i < screens.length; i++) {
            if (rectContains(screens[i].geometry, x, y))
                return screens[i].name;
        }
        return "";
    }

    function cursorOutputName() {
        const p = Workspace.cursorPos;
        return outputNameAt(p.x, p.y);
    }

    // Output of the focused window. Desktop, panels, OSDs and our own
    // overlay ("special" windows) do not count as focus.
    function focusOutputName() {
        const w = Workspace.activeWindow;
        if (!w || w.specialWindow || w.caption === overlayTitle)
            return "";
        if (w.output && w.output.name)
            return w.output.name;
        const g = w.frameGeometry;
        return outputNameAt(g.x + g.width / 2, g.y + g.height / 2);
    }

    // True while the focused window is fullscreen on that output (film, game).
    function fullscreenFocusOn(name) {
        const w = Workspace.activeWindow;
        return !!w && w.fullScreen === true && focusOutputName() === name;
    }

    function isManaged(name) {
        return name !== "" && managedNames.indexOf(name) !== -1;
    }

    function overlayFor(name) {
        for (let i = 0; i < overlays.count; i++) {
            const o = overlays.objectAt(i);
            if (o && o.outputName === name)
                return o;
        }
        return null;
    }

    function wake(name) {
        lastActive[name] = Date.now();
        const o = overlayFor(name);
        if (o && o.visible) {
            o.visible = false;
            log("woke " + name);
        }
    }

    function blackOut(name) {
        const o = overlayFor(name);
        const out = findOutput(name);
        if (!o || !out || o.visible)
            return;
        const g = out.geometry;
        o.x = g.x;
        o.y = g.y;
        o.width = g.width;
        o.height = g.height;
        o.visible = true;
        log("blacked out " + name + " at " + g.x + "," + g.y + " " + g.width + "x" + g.height);
    }

    // KWin draws the cursor above all windows, so the overlay cannot cover it.
    // While the cursor's output is black because the user is away, KWin's own
    // "Hide Cursor" effect is loaded. It shows the cursor again on mouse input.
    function updateCursor() {
        const o = overlayFor(cursorOutputName());
        const hide = away && !!o && o.visible;
        if (hide === hideCursor)
            return;
        hideCursor = hide;
        if (hide) {
            cursorEffectState.call();
        } else if (loadedCursorEffect) {
            loadedCursorEffect = false;
            unloadCursorEffect.call();
        }
    }

    function check() {
        const now = Date.now();
        const cursorOn = cursorOutputName();
        const focusOn = focusOutputName();
        for (let i = 0; i < managedNames.length; i++) {
            const name = managedNames[i];
            if (away) {
                if (fullscreenFocusOn(name))
                    wake(name);
                else
                    blackOut(name);
                continue;
            }
            if (name === cursorOn || name === focusOn) {
                wake(name);
                continue;
            }
            if (lastActive[name] === undefined)
                lastActive[name] = now;
            if (now - lastActive[name] >= timeoutMs)
                blackOut(name);
        }
        updateCursor();
    }

    // Called through the two shortcuts below by the oledblackout-idle helper.
    function setAway(value) {
        if (away === value || (value && !awayEnabled))
            return;
        away = value;
        log(value ? "user is away" : "user is back");
        if (paused)
            return;
        if (!value) {
            // Drop overlays that only the away rule put up. check() wakes the
            // outputs with the cursor or focus.
            const now = Date.now();
            for (let i = 0; i < managedNames.length; i++) {
                const o = overlayFor(managedNames[i]);
                if (o && o.visible && now - lastActive[managedNames[i]] < timeoutMs) {
                    o.visible = false;
                    log("woke " + managedNames[i]);
                }
            }
        }
        check();
    }

    function resetAll() {
        const now = Date.now();
        for (let i = 0; i < managedNames.length; i++) {
            lastActive[managedNames[i]] = now;
            const o = overlayFor(managedNames[i]);
            if (o)
                o.visible = false;
        }
        updateCursor();
    }

    Component.onCompleted: {
        loadConfig();
        resetAll();
        settingsListRefresh.restart();
    }

    // One black window per managed output, hidden until needed.
    Instantiator {
        id: overlays

        model: root.managedNames

        delegate: QW.Window {
            property string outputName: modelData

            title: root.overlayTitle
            color: "black"
            visible: false
            flags: Qt.BypassWindowManagerHint | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus | Qt.WindowTransparentForInput
        }
    }

    // Slow path: timeouts are checked once per second.
    Timer {
        interval: 1000
        repeat: true
        running: root.managedNames.length > 0 && !root.paused
        onTriggered: root.check()
    }

    // Safety net and manual override: Meta+Shift+B pauses/resumes the script
    // and removes any visible overlay. Rebindable under System Settings >
    // Keyboard > Shortcuts > KWin.
    ShortcutHandler {
        name: "OLED Blackout: Pause/Resume"
        text: "OLED Blackout: Pause/Resume"
        sequence: "Meta+Shift+B"
        onActivated: {
            root.paused = !root.paused;
            root.resetAll();
            osd.exec(root.paused ? "OLED Blackout paused" : "OLED Blackout active");
        }
    }

    // Signals from the oledblackout-idle helper. KWin scripts cannot offer their
    // own D-Bus interface, so the helper triggers these shortcuts by name. They
    // have no keys assigned.
    ShortcutHandler {
        name: "OLED Blackout: Away"
        text: "OLED Blackout: Away (used by the idle helper)"
        onActivated: root.setAway(true)
    }

    ShortcutHandler {
        name: "OLED Blackout: Back"
        text: "OLED Blackout: Back (used by the idle helper)"
        onActivated: root.setAway(false)
    }

    DBusCall {
        id: osd

        function exec(message) {
            service = "org.kde.plasmashell";
            path = "/org/kde/osdService";
            method = "showText";
            arguments = ["video-display", message];
            call();
        }
    }

    // Leaves the effect alone if the user has it enabled anyway.
    DBusCall {
        id: cursorEffectState

        service: "org.kde.KWin"
        path: "/Effects"
        dbusInterface: "org.kde.kwin.Effects"
        method: "isEffectLoaded"
        arguments: ["hidecursor"]
        onFinished: returnValue => {
            if (root.hideCursor && !root.loadedCursorEffect && returnValue[0] === false) {
                root.loadedCursorEffect = true;
                loadCursorEffect.call();
            }
        }
    }

    DBusCall {
        id: loadCursorEffect

        service: "org.kde.KWin"
        path: "/Effects"
        dbusInterface: "org.kde.kwin.Effects"
        method: "loadEffect"
        arguments: ["hidecursor"]
    }

    DBusCall {
        id: unloadCursorEffect

        service: "org.kde.KWin"
        path: "/Effects"
        dbusInterface: "org.kde.kwin.Effects"
        method: "unloadEffect"
        arguments: ["hidecursor"]
    }

    // Keeps the monitor dropdown in the script settings current. KWin's
    // settings dialog can only show a static list, so this starts the
    // oledblackout-refresh user service (installed by install.sh), which
    // rewrites that list from kscreen-doctor. Runs at startup and after
    // monitors are added, removed or change mode; the delay merges a burst of
    // changes into one run and lets the new configuration settle first.
    Timer {
        id: settingsListRefresh

        interval: 3000
        onTriggered: startRefreshService.call()
    }

    DBusCall {
        id: startRefreshService

        service: "org.freedesktop.systemd1"
        path: "/org/freedesktop/systemd1"
        dbusInterface: "org.freedesktop.systemd1.Manager"
        method: "StartUnit"
        arguments: ["oledblackout-refresh.service", "replace"]
        onFinished: root.log("refreshing the monitor list in the settings")
        onFailed: console.warn("oledblackout: could not start oledblackout-refresh.service; run install.sh again to keep the settings' monitor list current")
    }

    // Mode, scale or position changes of an existing output.
    Instantiator {
        model: Workspace.screens

        delegate: Connections {
            target: modelData

            function onChanged() {
                settingsListRefresh.restart();
            }
        }
    }

    // Fast path: wake immediately when the cursor or focus arrives.
    Connections {
        target: Workspace

        function onCursorPosChanged() {
            if (root.away)
                root.setAway(false);
            const name = root.cursorOutputName();
            if (root.isManaged(name))
                root.wake(name);
        }

        function onWindowActivated(window) {
            // A window taking focus by itself does not mean the user is back.
            if (root.away)
                return;
            const name = root.focusOutputName();
            if (root.isManaged(name))
                root.wake(name);
        }

        function onScreensChanged() {
            root.log("screens changed, resetting");
            root.resetAll();
            settingsListRefresh.restart();
        }
    }
}
