# tinycast-extensions

Native extensions for [Tinycast](https://github.com/abue-ammar/tinycast), written in Swift.

| Extension | Commands |
| --- | --- |
| [Brew](extensions/brew) | Search Homebrew, Installed Packages, Package Upgrades, Homebrew Services, Homebrew Taps, Homebrew Doctor |
| [Coffee](extensions/coffee) | Caffeinate, Decaffeinate, Toggle Caffeinate, Caffeinate For, Caffeinate Until, Caffeinate Schedules, Caffeinate While, Caffeinate Status, Show Sleep Blockers |
| [Color Picker](extensions/color-picker) | Pick Color, Picked Colors, Convert Color, Colors in Menu Bar, Color Wheel, Generate Colors |
| [Search MDN](extensions/search-mdn) | Search MDN |
| [Set Audio Device](extensions/set-audio-device) | Set Output Device, Set Input Device |
| [Svgl](extensions/svgl) | Search SVG Logos |
| [Toothpick](extensions/toothpick) | Bluetooth Devices, Connect, Disconnect or Toggle Bluetooth Device, Toggle Favorite Device 1 to 3 |
| [Google Translate](extensions/google-translate) | Translate, Translate Form, Quick Translate, Quick Translate Results, Instant Translate Copy, Instant Translate Paste, Instant Translate View |
| [Home Assistant](extensions/homeassistant) | All Entities, Entity Settings, Custom Entities, Covers, Fans, Lights, Persons, Sensors, Binary Sensors, Media Players, Automations, Climate, Attributes, Batteries, Motions, Vacuums, Cameras, Scripts, Buttons, Scenes, Switches, Helpers, Updates, Doors, Weather, Windows, Zones, Calendars, Assist, Connection Check, Services, Dashboard, Run Service, Add To-Do Item, 12 menu bar commands |
| [Kill Process](extensions/kill-process) | Kill Process |
| [Macshot](extensions/macshot) | Capture Area, Capture Full Screen, Capture Last Area, Quick Capture, Capture OCR, Capture and Translate, Scroll Capture, Record Area, Record Full Screen, Stop Recording, Open File, Open from Clipboard, Copy Last Capture, Recent Captures, Open History in macshot, Open Settings |
| [Zoxide](extensions/zoxide) | Search Directories, Add from Finder |

The last five are ports of Raycast extensions (Google Translate by gebeto, Home Assistant by tonka3000,
Kill Process by rolandleth, Macshot by Tien-Lam, Zoxide by mrpunkin), rewritten against the same
native extension protocol. Their icons come from the Raycast extensions and are MIT licensed
(`LICENSES/raycast-extensions.txt`).

Release builds of Tinycast can't run native extensions yet. Until they can, these need **Tinycast
Dev**, a debug build of Tinycast. It keeps its own settings, so it can sit beside the normal app.

## Requirements

An Apple silicon Mac with macOS 26 or later and Xcode 27.

## Build Tinycast Dev

`TINYCAST_COMMIT` names the Tinycast commit these extensions are built against.

```sh
git clone https://github.com/abue-ammar/tinycast.git .upstream/tinycast
git -C .upstream/tinycast checkout "$(cat TINYCAST_COMMIT)"
git -C .upstream/tinycast apply "$PWD/patches/scroll-reading-views.patch"
```

The patch is optional. It makes ↑ and ↓ scroll an extension's reading view, such as an MDN page.
Without it those keys do nothing there. If Tinycast changes the same code, `git apply` refuses it.

Create the signing identity in Tinycast's `docs/signing.md`, section 1, then build the app as its
`docs/development.md` describes. In Tinycast Dev, open **Settings › Extensions** and turn on
**Enable Extensions** and **Run bundles from the developer folder**.

## Build an extension

```sh
swift test
./scripts/pack.sh --all --link
```

Pass an extension's id instead of `--all` to build one. `--link` puts the bundles in Tinycast Dev's developer folder. Run the script again after a change.

## Layout

- `extensions/<id>/`: one extension, with its manifest, sources, tests and assets.
- `Sources/ExtensionKit/`: the client that talks to Tinycast. It stands in for the official SDK,
  which isn't public yet.
- `Sources/TinycastProtocol/`: message types copied from Tinycast. Don't edit them. To update, change
  `TINYCAST_COMMIT` and run `./scripts/sync-protocol.sh <Tinycast checkout>`.

## License

AGPL-3.0, the license of the Tinycast code in `Sources/TinycastProtocol`.

The icons (`extensions/*/assets/icon.png`) come from the
[Raycast extensions](https://github.com/raycast/extensions) these replace: `brew`, `coffee`,
`color-picker`, `search-mdn`, `audio-device`, `svgl` and `toothpick`. They are under the
[MIT license](LICENSES/raycast-extensions.txt). Product logos belong to their owners.
