# OLED Blackout

Blacks out an unused OLED monitor on KDE Plasma 6 (Wayland) to reduce the risk
of burn-in. Your other monitors stay on and no windows move.

**Beta:** only tested on CachyOS with Plasma 6.8.

## What it does

The chosen monitor goes black when

- the cursor and the focused window have been elsewhere for 60 seconds, or
- there was no mouse or keyboard input at all for 5 minutes.

Moving the cursor there or focusing a window there brings it back. After being
away, any input does. Both times are adjustable.

Good to know:

- A video on that monitor gets covered too while you work on another one.
- A focused fullscreen window there is not covered when you are away.
- Input from a game controller may not count.

## Install

Build tools for the away feature (without them, the rest still works):

```bash
# Arch
sudo pacman -S --needed base-devel wayland
# Fedora
sudo dnf install gcc pkgconf-pkg-config wayland-devel systemd-devel
# Debian, Ubuntu
sudo apt install gcc pkg-config libwayland-dev libsystemd-dev
```

Then:

```bash
git clone https://github.com/DatIsKlar/kwin-oled-blackout.git
cd kwin-oled-blackout
./install.sh
```

To update, run `git pull` and `./install.sh`, then log out and back in.
To remove it, run `./uninstall.sh`.

## Use

- **Pause or resume:** `Meta+Shift+B`
- **Settings:** System Settings > Window Management > KWin Scripts > OLED
  Blackout. Turn the script off and on afterwards.

## Privacy

A small helper tells the script when there is no input. It only gets "away" and
"back" from KWin, never keys or window contents. It runs without network, root
rights or access to your files, and does not log when you are away.

## License

MIT
