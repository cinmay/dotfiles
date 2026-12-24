#!/usr/bin/env bash
#
# Behavior tests for check.sh. Fake bluetoothctl, rivalcfg and omarchy-notification-send
# commands stand in for the real devices, so the tests need no mouse, keyboard or desktop.
#
#   ./check.test.sh

set -uo pipefail

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/check.sh"
ORIGINAL_PATH="$PATH"
failures=0

# --- Helpers -------------------------------------------------------------

# A fresh state folder and fake commands for each test; no devices until a test adds them.
setup() {
    export PATH="$ORIGINAL_PATH"
    TEST_DIR="$(mktemp -d)"
    export XDG_STATE_HOME="$TEST_DIR/state" FAKE_DEVICES="$TEST_DIR/devices"
    export NOTIFICATIONS="$TEST_DIR/notifications"
    mkdir -p "$TEST_DIR/bin" "$FAKE_DEVICES"
    : > "$NOTIFICATIONS"

    # One file per connected device, named by its address.
    cat > "$TEST_DIR/bin/bluetoothctl" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
    "devices Connected")
        for f in "$FAKE_DEVICES"/*; do
            [ -e "$f" ] && echo "Device $(basename "$f") $(sed -n 's/^\tName: //p' "$f")"
        done ;;
    "info "*) cat "$FAKE_DEVICES/$2" ;;
esac
EOF
    # Records each notification as one line: headline | description.
    cat > "$TEST_DIR/bin/omarchy-notification-send" <<'EOF'
#!/usr/bin/env bash
args=()
while (($#)); do
    case $1 in
        -u | -i | -g | -t) shift 2 ;;
        --sticky) shift ;;
        *) args+=("$1"); shift ;;
    esac
done
echo "${args[0]} | ${args[1]:-}" >> "$NOTIFICATIONS"
EOF
    chmod +x "$TEST_DIR/bin/"*

    # Only the fakes and basic tools are on the PATH, so a test can never reach the real
    # Bluetooth devices, rivalcfg or notifications.
    mkdir -p "$TEST_DIR/tools"
    local tool
    for tool in bash env cat grep sed awk tr wc mkdir touch rm basename chmod dirname; do
        ln -s "$(command -v "$tool")" "$TEST_DIR/tools/$tool"
    done
    export PATH="$TEST_DIR/bin:$TEST_DIR/tools"
}

# A connected Bluetooth device as `bluetoothctl info` shows it. An empty level means the
# device reports no battery.
bluetooth_device() {
    local address="$1" name="$2" icon="$3" level="$4"
    {
        printf 'Device %s (random)\n\tName: %s\n\tIcon: %s\n\tConnected: yes\n' "$address" "$name" "$icon"
        [ -z "$level" ] || printf '\tBattery Percentage: 0x%02x (%d)\n' "$level" "$level"
    } > "$FAKE_DEVICES/$address"
}

bluetooth_mouse() {
    bluetooth_device D5:94:92:58:4D:10 "MX Master 2S" input-mouse "$1"
}

# The SteelSeries mouse answers `rivalcfg --battery-level` with this line.
steelseries_mouse_says() {
    printf '#!/usr/bin/env bash\necho %q\n' "$1" > "$TEST_DIR/bin/rivalcfg"
    chmod +x "$TEST_DIR/bin/rivalcfg"
}

run_check() {
    OUTPUT="$("$CHECK" 2>&1)" && EXIT_CODE=0 || EXIT_CODE=$?
}

notifications() {
    cat "$NOTIFICATIONS"
}

assert_equal() {
    if [ "$1" != "$2" ]; then
        echo "    expected: $1"
        echo "    actual:   $2"
        [ -z "${OUTPUT:-}" ] || echo "    output:   $OUTPUT"
        return 1
    fi
}

test_case() {
    local name="$1"
    setup
    # Not inside the if: bash ignores set -e in a condition, and every assertion must stop the test.
    ( set -e; "$name" )
    if [ $? -eq 0 ]; then
        echo "ok    $name"
    else
        echo "FAIL  $name"
        failures=$((failures + 1))
    fi
    rm -rf "$TEST_DIR"
}

# --- Tests ---------------------------------------------------------------

# Given a Bluetooth mouse at 20%.
# When the check runs.
# Then one notification names the mouse and tells how much is left.
test_bluetooth_mouse_at_threshold_is_announced() {
    # Given
    local expected="MX Master 2S battery is low | 20% left. Charge it soon."
    bluetooth_mouse 20

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given a Bluetooth keyboard at 5%.
# When the check runs.
# Then it is announced like a mouse.
test_bluetooth_keyboard_is_announced() {
    # Given
    local expected="Dual Tool battery is low | 5% left. Charge it soon."
    bluetooth_device C5:D4:C6:34:71:AD "Dual Tool" input-keyboard 5

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given a Bluetooth mouse just above the threshold.
# When the check runs.
# Then nothing is announced.
test_bluetooth_mouse_above_threshold_is_quiet() {
    # Given
    local expected=""
    bluetooth_mouse 21

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given low Bluetooth headphones, which are neither a mouse nor a keyboard.
# When the check runs.
# Then nothing is announced: the warning is for the devices that stop the work.
test_other_bluetooth_devices_are_ignored() {
    # Given
    local expected=""
    bluetooth_device 3C:B0:ED:F8:55:40 "Nothing Ear" audio-headset 10

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given a Bluetooth keyboard that reports no battery level.
# When the check runs.
# Then it succeeds and announces nothing.
test_bluetooth_device_without_battery_is_skipped() {
    # Given
    local expected_exit_code=0 expected_notifications=""
    bluetooth_device C5:D4:C6:34:71:AD "Dual Tool" input-keyboard ""

    # When
    run_check

    # Then
    assert_equal "$expected_exit_code" "$EXIT_CODE"
    assert_equal "$expected_notifications" "$(notifications)"
}

# Given a low mouse that has already been announced.
# When the check runs again half an hour later.
# Then no second notification is sent.
test_low_device_is_announced_only_once() {
    # Given
    local expected_count=1
    bluetooth_mouse 5
    run_check

    # When
    run_check

    # Then
    assert_equal "$expected_count" "$(notifications | wc -l)"
}

# Given a mouse that was announced as low and then charged.
# When it runs low again.
# Then it is announced again.
test_device_is_announced_again_after_charging() {
    # Given
    local expected_count=2
    bluetooth_mouse 5
    run_check
    bluetooth_mouse 100
    run_check

    # When
    bluetooth_mouse 20
    run_check

    # Then
    assert_equal "$expected_count" "$(notifications | wc -l)"
}

# Given a mouse that was announced as low and then reports 0%, which a split keyboard's far
# half also reports while it sleeps.
# When it reports its low level again.
# Then it is not announced a second time: 0% says nothing about the battery.
test_zero_percent_keeps_the_warning() {
    # Given
    local expected_count=1
    bluetooth_mouse 5
    run_check
    bluetooth_mouse 0
    run_check

    # When
    bluetooth_mouse 5
    run_check

    # Then
    assert_equal "$expected_count" "$(notifications | wc -l)"
}

# Given a Bluetooth mouse that reports 0%.
# When the check runs.
# Then nothing is announced.
test_zero_percent_is_not_announced() {
    # Given
    local expected=""
    bluetooth_mouse 0

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given the SteelSeries mouse is discharging at 20%.
# When the check runs.
# Then it is announced with the level.
test_steelseries_mouse_at_threshold_is_announced() {
    # Given
    local expected="SteelSeries mouse battery is low | 20% left. Charge it soon."
    steelseries_mouse_says "Discharging [==        ] 20 %"

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given the SteelSeries mouse is discharging just above the threshold.
# When the check runs.
# Then nothing is announced.
test_steelseries_mouse_above_threshold_is_quiet() {
    # Given
    local expected=""
    steelseries_mouse_says "Discharging [===       ] 25 %"

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given the SteelSeries mouse is low but on its cable.
# When the check runs.
# Then nothing is announced.
test_steelseries_mouse_charging_is_quiet() {
    # Given
    local expected=""
    steelseries_mouse_says "Charging [=         ] 15 %"

    # When
    run_check

    # Then
    assert_equal "$expected" "$(notifications)"
}

# Given the SteelSeries mouse was announced as low and is then switched off.
# When it is switched back on, still low.
# Then it is not announced a second time: off says nothing about the battery.
test_steelseries_mouse_switched_off_keeps_its_warning() {
    # Given
    local expected_count=1
    steelseries_mouse_says "Discharging [=         ] 15 %"
    run_check
    steelseries_mouse_says "Unable to get the battery level. Is the mouse turned on?"
    run_check

    # When
    steelseries_mouse_says "Discharging [=         ] 15 %"
    run_check

    # Then
    assert_equal "$expected_count" "$(notifications | wc -l)"
}

# Given rivalcfg is not installed, as on the laptop, and a Bluetooth mouse is low.
# When the check runs.
# Then it succeeds, so the timer does not report a failure on every run.
test_succeeds_without_rivalcfg() {
    # Given
    local expected_exit_code=0
    bluetooth_mouse 5

    # When
    run_check

    # Then
    assert_equal "$expected_exit_code" "$EXIT_CODE"
}

# Given the SteelSeries dongle is unplugged, so rivalcfg fails with a traceback.
# When the check runs.
# Then it succeeds and announces nothing.
test_succeeds_when_rivalcfg_fails() {
    # Given
    local expected_exit_code=0 expected_notifications=""
    printf '#!/usr/bin/env bash\necho "Traceback (most recent call last):" >&2\nexit 1\n' > "$TEST_DIR/bin/rivalcfg"
    chmod +x "$TEST_DIR/bin/rivalcfg"

    # When
    run_check

    # Then
    assert_equal "$expected_exit_code" "$EXIT_CODE"
    assert_equal "$expected_notifications" "$(notifications)"
}

for test in $(declare -F | awk '{ print $3 }' | grep '^test_' | grep -vx test_case); do
    test_case "$test"
done

if [ "$failures" -gt 0 ]; then
    echo "$failures test(s) failed"
    exit 1
fi
echo "All tests passed."
