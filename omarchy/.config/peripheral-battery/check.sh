#!/usr/bin/env bash
#
# Warns when a wireless mouse or keyboard runs low, so it gets charged before it dies mid-work.
# peripheral-battery-check.timer runs it every 30 minutes on both machines. Omarchy already
# warns about the laptop's own battery; this covers the devices it ignores.
#
# Each device gets one notification when it turns low, and another only after it has been
# charged and run low again, so it never nags every half hour. A device that is off, asleep or
# out of range says nothing about its battery, so it neither warns nor resets its warning.

set -euo pipefail

warned_dir="${XDG_STATE_HOME:-$HOME/.local/state}/peripheral-battery/warned"

# One threshold for every device. The Aerox 3 lasts days rather than weeks, and 20% leaves time
# to finish before plugging it in. The MX Master reports only coarse steps (100, 50, 20, 5), so
# a lower threshold would skip its "low" step and wait for "critical".
low_percent=20

# Each reading is one tab-separated line: id, name, status (low, ok or unknown), and level.
reading() {
    local id=$1 name=$2 status=$3 level=$4
    printf '%s\t%s\t%s\t%s\n' "$id" "$name" "$status" "$level"
}

# Bluetooth mice and keyboards, from BlueZ's Battery Service reading. Not from UPower: for the
# MX Master UPower trusts the Logitech driver, which flips between "low" and "unknown" with a
# made-up 50% while BlueZ still has the mouse's own figure. BlueZ has no charging state, so a
# device plugged in below the threshold may still get its one warning.
bluetooth_readings() {
    command -v bluetoothctl >/dev/null || return 0
    local address info name level status
    while read -r _ address _; do
        info=$(bluetoothctl info "$address" 2>/dev/null) || continue
        [[ $info =~ Icon:\ input-(mouse|keyboard) ]] || continue
        [[ $info =~ Battery\ Percentage:\ 0x[0-9a-fA-F]+\ \(([0-9]+)\) ]] || continue
        level=${BASH_REMATCH[1]}
        name=$(sed -n 's/^\s*Name: //p' <<<"$info")

        # 0% is what a ZMK split keyboard reports for a half it can't reach; a mouse that is
        # really empty disconnects instead.
        if ((level == 0)); then
            status=unknown
        elif ((level <= low_percent)); then
            status=low
        else
            status=ok
        fi
        reading "bluetooth-$address" "${name:-Bluetooth device}" "$status" "$level%"
    done < <(bluetoothctl devices Connected 2>/dev/null)
}

# SteelSeries mice on their own 2.4 GHz dongle, which only rivalcfg can read. Installed on
# stue-pc only (the Aerox 3); without it there is nothing to read.
steelseries_reading() {
    command -v rivalcfg >/dev/null || return 0
    local output state level status
    # "Discharging [==        ] 20 %". Anything else means the mouse is off, asleep or its
    # dongle is unplugged.
    output=$(rivalcfg --battery-level 2>/dev/null) || true
    [[ $output =~ ^(Charging|Discharging).*\ ([0-9]+)\ %$ ]] || return 0
    state=${BASH_REMATCH[1]}
    level=${BASH_REMATCH[2]}

    if [[ $state == Discharging ]] && ((level <= low_percent)); then
        status=low
    else
        status=ok
    fi
    reading steelseries-mouse "SteelSeries mouse" "$status" "$level%"
}

warn() {
    local name=$1 level=$2
    # Sticky: it warns only once per charge, so a toast that vanished while away would be missed.
    omarchy-notification-send --sticky -u normal -i battery-caution \
        "$name battery is low" "$level left. Charge it soon."
}

mkdir -p "$warned_dir"
{ bluetooth_readings; steelseries_reading; } | while IFS=$'\t' read -r id name status level; do
    warned="$warned_dir/${id//[^A-Za-z0-9._-]/_}"
    case $status in
        low) [[ -e $warned ]] || { warn "$name" "$level" && touch "$warned"; } ;;
        ok) rm -f "$warned" ;;
    esac
done
