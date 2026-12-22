# switcher

An opt-tab (or cmd-tab) app switcher for macOS.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/dark.png">
  <img alt="Apps on the left, three Chrome windows and their tabs on the right" src="screenshots/light.png">
</picture>

- shows the tabs from every Chrome window, one column per window
- pop a tab out to give it its own row in the app list
- lists unread Slack channels
- hides apps you rarely use in a drawer
- light and dark mode

## Install

Requires macOS 14+ and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/jhickner/switcher.git
cd switcher
make install
```

This installs to `~/Applications`, links `switcher` into `~/.local/bin`, and
starts it at login. Allow Accessibility access, and access to Chrome, when
macOS asks.

`make uninstall` removes it.

## Keys

Hold opt and press tab. Release opt to switch.

```
tab, up/down   move
left/right     move between apps and windows
`              open or close the drawer
w              close window
x              close tab
q              quit app
p              pop a tab out, or put it back
m              move app in or out of the drawer
n              never show app
z              undo the last m, n or p
esc            cancel
```

## Config

`~/.config/switcher/config.json`

To use cmd-tab instead of opt-tab, set `"activation": "command"`.

Tabs that match a `popOut` rule get their own row in the app list:

```json
{
  "popOut": [
    "mail.google.com/*",
    "youtube.com/*",
    "amazon.com/gp/video/*"
  ]
}
```

Leave off `https://` and `www.`. `*` matches anything. Pressing `p` on a tab
adds or removes a rule for its site.

See `switcher --help` for the rest.
