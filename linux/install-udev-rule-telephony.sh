#!/bin/bash
# Grant the active local user access (uaccess) to hidraw devices that expose a
# HID Telephony usage page (0x0B). This is needed for Wine's hidraw backend so
# tSIP + the HidPhone plugin can use generic USB headsets/desk phones.
#
# Usage:
#   sudo ./install-udev-rule-telephony.sh             # auto-detect connected telephony HID devices
#   sudo ./install-udev-rule-telephony.sh 0b0e:030b   # add a specific VID:PID (repeatable)
#
# After install: unplug/replug the device (or re-login) so the ACL is applied.
# You also need Wine's hidraw backend enabled (Enable SDL=0 for winebus). The
# Polycom CX300 plugin's linux/setup-wine.sh does this and works for any HID device:
#   /path/to/tSIP-plugin-PhonePolycomCX300-master/linux/setup-wine.sh ~/.wine
set -e

RULE_FILE=/etc/udev/rules.d/70-hid-telephony.rules

if [ "$(id -u)" -ne 0 ]; then
    exec sudo "$0" "$@"
fi

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

add_rule() {
    local vid="$1" pid="$2" name="$3"
    vid=$(printf '%s' "$vid" | tr 'A-F' 'a-f')
    pid=$(printf '%s' "$pid" | tr 'A-F' 'a-f')
    # Note: udev rules do not support inline '#' comments; keep comments on their own line.
    echo "KERNEL==\"hidraw*\", ATTRS{idVendor}==\"$vid\", ATTRS{idProduct}==\"$pid\", MODE=\"0660\", TAG+=\"uaccess\"" >> "$tmp"
    echo "  + $name ($vid:$pid)" >&2
}

has_telephony_page() {
    # Prints "VID PID NAME" if the report descriptor contains Usage Page 0x0B.
    python3 - "$1" <<'PY'
import sys, os, re
path = sys.argv[1]
try:
    data = open(path, 'rb').read()
except Exception:
    sys.exit(1)
# Parse HID items; global Usage Page = type 1, tag 0.
pages = set()
i = 0
n = len(data)
while i < n:
    b = data[i]
    if b == 0xFE:  # long item
        if i + 2 >= n:
            break
        i += 3 + data[i + 1]
        continue
    size = [0, 1, 2, 4][b & 3]
    typ, tag = (b >> 2) & 3, (b >> 4) & 0xF
    if i + 1 + size > n:
        break
    val = sum(data[i + 1 + k] << (8 * k) for k in range(size))
    if typ == 1 and tag == 0:
        pages.add(val)
    i += 1 + size
if 0x0B not in pages:
    sys.exit(1)
props = {}
uevent = os.path.join(os.path.dirname(path), 'uevent')
try:
    for line in open(uevent):
        if '=' in line:
            k, v = line.rstrip('\n').split('=', 1)
            props[k] = v
except Exception:
    pass
hid_id = props.get('HID_ID', '')  # e.g. 0003:00000B0E:0000030B
name = props.get('HID_NAME', 'HID device')
parts = hid_id.split(':')
vid = parts[1][-4:] if len(parts) >= 3 else ''
pid = parts[2][-4:] if len(parts) >= 3 else ''
if not (vid and pid):
    m = props.get('MODALIAS', '')
    mv, mp = re.search(r'v([0-9A-Fa-f]{8})', m), re.search(r'p([0-9A-Fa-f]{8})', m)
    vid = mv.group(1)[-4:] if mv else ''
    pid = mp.group(1)[-4:] if mp else ''
if not (vid and pid):
    sys.exit(2)
print(vid.lower(), pid.lower(), name)
PY
}

if [ $# -gt 0 ]; then
    for arg in "$@"; do
        case "$arg" in
            ????\:????) add_rule "${arg%%:*}" "${arg##*:}" "manual" ;;
            *) echo "Invalid VID:PID '$arg' (expected e.g. 0b0e:030b)" >&2; exit 1 ;;
        esac
    done
else
    echo "Scanning /sys/class/hidraw for HID Telephony (usage page 0x0B) devices..." >&2
    found=0
    for rd in /sys/class/hidraw/hidraw*/device/report_descriptor; do
        [ -r "$rd" ] || continue
        info=$(has_telephony_page "$rd") || continue
        vid=$(echo "$info" | awk '{print $1}')
        pid=$(echo "$info" | awk '{print $2}')
        name=$(echo "$info" | cut -d' ' -f3-)
        add_rule "$vid" "$pid" "$name"
        found=1
    done
    if [ "$found" -eq 0 ]; then
        echo "No HID devices with Telephony usage page (0x0B) found." >&2
        echo "Connect the device, or pass VID:PID manually (e.g. 0b0e:030b)." >&2
        exit 1
    fi
fi

# Merge with any existing rules for this file (keep unique, drop blanks).
# udev does NOT support inline '#' comments, so strip any that may be present in an old file.
if [ -f "$RULE_FILE" ]; then
    cat "$RULE_FILE" >> "$tmp"
fi
sed -i 's/[[:space:]]#.*$//' "$tmp"
sed -i 's/[[:space:]]*$//' "$tmp"
sed -i '/^$/d' "$tmp"
sort -u "$tmp" -o "$tmp"
cp "$tmp" "$RULE_FILE"
chmod 644 "$RULE_FILE"

udevadm control --reload
udevadm trigger --subsystem-match=hidraw --action=change

echo "Installed $RULE_FILE"
echo "If permissions on /dev/hidraw* don't update, unplug and replug the device (or re-login)."
ls -l /dev/hidraw* 2>/dev/null || true
