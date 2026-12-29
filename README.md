# Thump

Turns physical taps on your MacBook into instant, powerful actions. 

Thump uses your MacBook's built-in sensors to detect physical taps on the palm rest area. By double, triple, or quad-tapping, you can trigger instant actions like taking screenshots, controlling media, launching apps, or running custom shell scripts, all without lifting a finger off the chassis!

Built as a beautiful Droplet for [Droppy](https://getdroppy.app), Thump sits perfectly in your dynamic island for seamless integration into macOS.

## Features

- **Custom Tap Sequences:** Trigger distinct actions for double, triple, and quad taps.
- **Auto-Calibration Wizard:** Thump comes with a gorgeous UI wizard to calibrate your exact tap strength and speed, creating a personalized threshold profile just for you.
- **Deep Action Integration:**
  - Launch Applications
  - Run Apple Shortcuts
  - Execute custom AppleScript & Shell Commands
  - Lock your Mac
  - Toggle Menu Bar (show / hide)
  - Take instant Screenshots (with native shutter sounds!)
  - Native Media Controls (Play/Pause, Volume, Mute)
  - Native Screen Brightness Controls
- **Shelf Widget & Context Menu:** Uses Droppy's shelf widget scaffold with a compact Start/Stop button when solo and right-click actions for Start/Stop, Recalibrate, and Open Settings when paired.
- **Command Center Integration:** Toggle tap detection from a `1x1` / `2x1` Command Center tile or compact island slot, view a detail popover to switch surface profiles or test tap actions, and see live listening status in the menu bar.
- **Thunderstorm Launcher:** Use root commands or `/thump` to toggle listening, trigger configured double/triple/quad tap actions, or jump straight to calibration or settings.
- **Companion Widget:** Publishes live listening status, active surface profile (or last tap), and quick actions to Droppy for iPhone.
- **Modern Settings UI:** Includes a hero status header, visual surface profile picker tiles (Dynamic, Desk, Lap), Liquid Menu action pickers, and modal-free confirmation dialogs.
- **Localized:** Ships a 28-language `Localizable.xcstrings` matching Droppy (`af`, `ar`, `cs`, `da`, `de`, `el`, `en`, `es`, `fi`, `fr`, `hi`, `hu`, `id`, `it`, `ja`, `ko`, `nb`, `nl`, `pl`, `pt-BR`, `ro`, `ru`, `sv`, `tr`, `uk`, `vi`, `zh-Hans`, `zh-Hant`).
- **Beautiful HUD:** Shows a live Dynamic Island / Notch Wing HUD strip confirming which action was fired.

## Installation

You can install Thump directly from the [Droppy Store](https://getdroppy.app/droplets).

### Local Testing via Droppy Playground
If you'd like to test Thump locally before it's officially approved on the Droppy Store, you can use the [Droppy Playground](https://getdroppy.app/download/playground):

1. Clone this repository.
2. Build the droplet using DroppyKit: `droppykit build`
3. Copy the compiled bundle to your Playground Droplets folder:
   ```bash
   cp .build/Thump.droplet ~/Library/Application\ Support/Droppy\ Playground/Droplets/thump/Thump.droplet
   ```
4. Restart Droppy Playground, and Thump will appear in your Local Droplets!

## Requirements

- macOS 26.0 or newer
- Droppy 17.0.0 or newer (DroppyKit 1.36.0+)
- A MacBook with a built-in accelerometer

## Permissions & Automation

- **Apple Events (`apple-events`):** Uses `/usr/bin/osascript` to drive **System Events** for the built-in Lock Screen action (`Ctrl+Cmd+Q`), and to execute any custom AppleScript you assign to a tap sequence. Because droplets run inside Droppy, macOS prompts for Automation permission under Droppy.
- **Accessibility (`accessibility`):** Posts system media and brightness key events for Play/Pause, Volume, Mute, and Brightness actions.
- **Screen Capture (`screen-capture`):** Saves a PNG screenshot to your Desktop via `/usr/sbin/screencapture` when a tap sequence is set to Screenshot.
- **HUD (`hud`):** Displays a brief confirmation HUD when a tap sequence triggers an action.
- **Command Center (`command-center`):** Adds a Thump listening toggle tile, detail popover, and menu bar status readout to Command Center.
- **Thunderstorm (`thunderstorm`):** Adds quick commands and the `/thump` scope to Thunderstorm.
- **Companion Widgets (`companion-widgets`):** Publishes Thump listening status and quick actions to Droppy for iPhone.

## Notices

Thump references reverse-engineered Apple Silicon SPU HID parameters from the open-source project [nocnoc](https://github.com/shaircast/nocnoc) at commit `00b283c2dbab1c975eca07cccbc4d147686db3b2`. For full details, see [NOTICE.md](NOTICE.md).

## License

Thump is open-source software licensed under the MIT License. See [LICENSE](LICENSE) for more details.
