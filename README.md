# Cyrus Remote

A small native macOS app to control **Cyrus ONE** and **Cyrus ONE HD** integrated amplifiers over Bluetooth, as a replacement for the discontinued Cyrus remote app.

![Cyrus Remote window](docs/screenshot.png)

> This is an independent hobby project. It is not affiliated with, endorsed by, or supported by Cyrus Audio Ltd. "Cyrus" is a trademark of its owner and is used here only to describe which amplifiers the app works with.

## Features

- **Volume** (0–90) with slider, +/− buttons and **Mute**
- **Input selection**:
  - ONE HD: Bluetooth, USB, Optical, SPDIF, Phono, AUX 6, AUX 7, AV
  - ONE: Bluetooth, Phono, AUX 3–5, AV
- **Balance**, **AV Direct** (asks before turning on) and **display brightness**
- **Live state**: turning the knob or switching inputs on the amp updates the app
- **Menu bar panel** for quick access, plus the main window
- **Keyboard shortcuts**: ↑/↓ volume, `M` mute, `1`–`8` inputs
- **Automatic reconnection** after the amp is power-cycled or the Mac sleeps
- Shows the model, firmware version, serial number and whether headphones are plugged in

Requires macOS 14 (Sonoma) or later. Runs natively on Apple Silicon and Intel Macs.

## Install

1. Download `Cyrus-Remote-x.y.z.zip` from the [Releases](../../releases) page and unzip it.
2. Move **Cyrus Remote.app** to your **Applications** folder.
3. Open it. Because the app is not signed with a paid Apple Developer ID, macOS blocks it the first time:
   - Click **Done** in the warning dialog.
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the "Cyrus Remote" message. Confirm with your password.
   - You only have to do this once.
4. When asked, **allow Bluetooth access**.

The app finds the amplifier by itself: switch the amp on and keep it within Bluetooth range. It advertises as `ONE-xxx`. You don't pair it in System Settings.

> If you prefer not to bypass Gatekeeper, build the app yourself from source (below). A locally built app opens without the warning.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). The full Xcode is not required.

```sh
git clone https://github.com/rudeyyao/CyrusOneRemote.git
cd CyrusOneRemote
./build.sh --install    # builds a universal app and copies it to /Applications
```

Other options: `./build.sh` (build into `./build` only) and `./build.sh --zip` (create a release zip in `./dist`).

## Things to know

- **One controller at a time.** The amp accepts a single Bluetooth control connection. While this app is connected, a phone or another app can't control the amp. Quit the app to free it.
- **Volume resets on power-on.** The amplifier always starts at volume 0 after being switched on. That's the amp's own behaviour.
- **Control only, not audio.** This app is a remote control. To *play* audio to the amp over Bluetooth, pair it as a speaker in System Settings → Bluetooth. That's a separate connection.
- **AV Direct** sets the AV input to fixed full gain for use with an AV processor. Only enable it if the AV input is fed by a device with its own volume control.

## Troubleshooting

- **Stuck on "Searching for amplifier…"**:
  - Make sure the amp is on and that no phone or other device is connected to it as a remote.
  - Click the ↻ button in the app.
  - As a last resort, power-cycle the amp.
- **"Bluetooth access denied"**: enable Cyrus Remote in System Settings → Privacy & Security → Bluetooth.

## How it works

The amp exposes one Bluetooth LE GATT service. Commands and state updates use a short ASCII frame:

```
0x40 '+' <command> <'0' + payload length> <payload> '%'
```

| Command | Meaning | Payload |
|---|---|---|
| `V` | Volume | `00`–`90` |
| `M` | Mute | `0` / `1` |
| `I` | Input | `1`–`8` |
| `X` | Balance | `00`–`20` (`10` = centre) |
| `A` | AV Direct | `0` / `1` |
| `B` | Display brightness | `+` / `-` |
| `F` | Request current value | command letter (e.g. `V`) |
| `D`, `H`, `T`, `S` | Model (DAC present), headphones, firmware, serial | (reported by the amp) |

- Service: `bc2f4cc6-aaef-4351-9034-d66268e328f0`
- Characteristic: `06d1e5e7-79ad-4a71-8faa-373789f7d93c` (write + notify)

Credit: the protocol was worked out by the [cyrus-one-hass](https://github.com/vitkuv/cyrus-one-hass) Home Assistant integration (MIT) and is also used by [cyrus-one-remote-esphome](https://github.com/flakoo/cyrus-one-remote-esphome). Many thanks to their authors.

## License

[MIT](LICENSE)
