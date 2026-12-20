# Linux (Wine) support for HidPhone (generic HID telephony headsets)

tSIP is a Windows application, so on Linux it runs under **Wine**. The `HidPhone.dll` plugin talks to
USB headsets/desk phones through the Windows HID API, which Wine maps to Linux `hidraw`.

This works for generic HID devices that expose a **Telephony usage page (0x0B)** (e.g. Jabra Evolve 65,
Gigaset ION, Mairdi M890DBT) — the same class of devices the plugin targets.

Tested setup: Debian 13 (trixie), Wine 10.0 (`wine-10.0 (Debian 10.0~repack-6)`), kernel 6.12, Jabra Evolve 65 (`0b0e:030b`).

## Quick start

```bash
cd linux
sudo ./install-udev-rule-telephony.sh     # 1. allow access to /dev/hidraw* for telephony (0x0B) devices
./setup-wine.sh ~/.wine                    # 2. make Wine use the hidraw backend (default prefix ~/.wine)

# unplug and replug the headset once, then start tSIP:
cd /path/to/tSIP && wine tSIP.exe
```

## Scripts

| Script | What it does |
|---|---|
| `install-udev-rule-telephony.sh` | Scans connected hidraw devices for a HID Telephony (usage page `0x0B`) collection and installs `/etc/udev/rules.d/70-hid-telephony.rules` (`MODE=0660`, `TAG+="uaccess"`). Needs sudo. You can also pass an explicit `VID:PID` (e.g. `0b0e:030b`). |
| `setup-wine.sh [WINEPREFIX]` | Sets `HKLM\System\CurrentControlSet\Services\winebus` -> `Enable SDL = 0` in the Wine prefix so winebus uses the udev/hidraw backend. `--revert` removes it. |

## Why these steps are needed

1. **udev rule** — `/dev/hidraw*` is `root:root 0600` by default. Wine's `winebus` runs as your user, so
   without access it never sees the headset. Symptom in the tSIP log: `Error opening HID device: Device not found`.
   Check with `getfacl /dev/hidraw*` — the telephony node should list your user (an ACL entry) after replug/re-login.
2. **`Enable SDL = 0`** — Wine 9's `winebus` starts only its SDL backend by default, which ignores hidraw devices.
   Disabling it starts the udev/hidraw backend instead. Side effect: SDL gamepad support is disabled in that prefix.

## Verifying the device is a telephony HID

```bash
lsusb
for d in /sys/class/hidraw/hidraw*; do
  echo "=== $d $(cat $d/device/uevent | grep HID_NAME)";
done
```

The install script auto-detects by parsing the HID report descriptor for usage page `0x0B`. To target a device
manually: `sudo ./install-udev-rule-telephony.sh 0b0e:030b`.

## tSIP / HidPhone config

In `tSIP/phone/HidPhone.cfg` the defaults auto-detect a telephony device:
- `usbVid`/`usbPid` = `0` (any)
- `usbUsagePage` = `11` (`0x0B`, Telephony)

`logReceivedHidReports` can be enabled to confirm reports arrive. The plugin log lines appear in the tSIP log.

## Troubleshooting

| Symptom (tSIP log) | Cause / fix |
|---|---|
| `Error opening HID device: Device not found` | udev rule missing / device not replugged, or Wine hidraw backend not enabled (`setup-wine.sh` not run for this prefix). |
| Works as root only | The udev ACL is not applied — replug the device or re-login, then check `getfacl /dev/hidraw*`. |
| `Unable to find the specified registry value` for `Enable SDL` | The winebus hidraw backend is not enabled; run `setup-wine.sh` for the prefix tSIP uses. |

Useful debug command (shows which winebus backend is active and hidraw access):

```bash
WINEDEBUG=+hid,+hidraw wine tSIP.exe 2>&1 | tee wine.log
```

Look for `bus_main_thread L"UDEV" main loop starting` (good) vs `L"SDL"` (hidraw not active).
