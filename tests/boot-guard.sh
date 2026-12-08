#!/bin/sh
# Tests for the boot guard of app/bin/usbeth.sh ("usbeth.sh boot").
# Runs on a PC (Git Bash, Linux, macOS): a temporary root replaces /var/lib, and stub
# commands replace luna-send (the TV's power history) and nohup (the background worker).
#
# Usage: sh tests/boot-guard.sh

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../app/bin/usbeth.sh"
FAILS=0

# setup STRIKES_BEFORE REASON...
#   A fresh TV state where the previous boot loaded the driver and never cleared the
#   guard (it ended within the guard window), with STRIKES_BEFORE strikes already
#   counted. REASON... is the power history, newest first (as the TV lists it).
setup() {
    T=$(mktemp -d)
    S="$T/var/lib/lg-a1-usb-ethernet"
    H="$T/var/lib/webosbrew/init.d/05-lg-a1-usb-ethernet"
    mkdir -p "$S" "${H%/*}" "$T/stub"
    echo "#!/bin/sh" > "$H"
    touch "$S/boot-pending"
    [ "$1" -gt 0 ] && echo "$1" > "$S/boot-strikes"
    shift
    _list=""
    for _r in "$@"; do _list="$_list${_list:+,}\"$_r\""; done
    # SILENT_CALLS: how many history calls print nothing first (luna-send sometimes
    # exits before the answer arrives).
    cat > "$T/stub/luna-send" <<EOF
#!/bin/sh
case "\$*" in
    *listPowerOnOffHistory*)
        n=\$(cat "$T/calls" 2>/dev/null || echo 0); echo \$((n + 1)) > "$T/calls"
        [ "\$n" -lt "\${SILENT_CALLS:-0}" ] && exit 0
        echo '{"reasonArray":[$_list],"count":$#,"returnValue":true,"startIndex":0}' ;;
    *) echo '{"returnValue":false}' ;;
esac
EOF
    printf '#!/bin/sh\nexit 0\n' > "$T/stub/nohup"
    # script -qc CMD FILE: run CMD (on the TV it gets a pseudo-terminal).
    printf '#!/bin/sh\nsh -c "$2"\n' > "$T/stub/script"
    printf '#!/bin/sh\nexit 0\n' > "$T/stub/sleep"
    chmod +x "$T/stub/luna-send" "$T/stub/nohup" "$T/stub/script" "$T/stub/sleep"
}

boot() { USBETH_TEST_ROOT="$T" USBETH_TEST_PATH="$T/stub" SILENT_CALLS="${SILENT_CALLS:-0}" sh "$SCRIPT" boot > /dev/null 2>&1; }

autostart_on() { [ -e "$H" ] && [ ! -e "$S/autostart-disabled-by-guard" ]; }
strikes() { cat "$S/boot-strikes" 2>/dev/null || echo 0; }

check() {
    if [ "$2" = "$3" ]; then echo "ok   $1"
    else echo "FAIL $1: expected '$3', got '$2'"; FAILS=$((FAILS + 1)); fi
    rm -rf "$T"
}

state() { if autostart_on; then echo "autostart=on strikes=$(strikes)"; else echo "autostart=off"; fi; }

setup 1 ON_BY_LAST_WARM OFF_BY_EDID_WRITE ON_BY_LAST_WARM
boot
check "a TV reboot to write the EDID is not a strike" "$(state)" "autostart=on strikes=0"

setup 1 ON_BY_REMOTE_KEY OFF_BY_REMOTE_KEY ON_BY_REMOTE_KEY
boot
check "switching off with the remote is not a strike" "$(state)" "autostart=on strikes=0"

setup 1 ON_BY_REMOTE_KEY OFF_BY_PNWASHDONE OFF_BY_REMOTE_KEY
boot
check "the end of an OLED panel refresh is not a strike" "$(state)" "autostart=on strikes=0"

# A frozen TV gets unplugged: no power-off is recorded between the two power-ons.
setup 0 ON_BY_REMOTE_KEY ON_BY_REMOTE_KEY OFF_BY_REMOTE_KEY
boot
check "no recorded power-off is a strike" "$(state)" "autostart=on strikes=1"

setup 1 ON_BY_REMOTE_KEY ON_BY_LAST_WARM
boot
check "two unrecorded power-offs in a row turn autostart off" "$(state)" "autostart=off"

setup 1 ON_BY_REMOTE_KEY OFF_BY_SOMETHING_NEW
boot
check "an unknown power-off reason is a strike" "$(state)" "autostart=off"

setup 1
boot
check "an empty power history is a strike" "$(state)" "autostart=off"

setup 1 ON_BY_LAST_WARM OFF_BY_EDID_WRITE
SILENT_CALLS=3 boot
check "no answer from the TV is a strike" "$(state)" "autostart=off"

# This boot's power-on not recorded yet: entry 2 is an older power-off, not this one's.
setup 1 OFF_BY_REMOTE_KEY OFF_BY_REMOTE_KEY ON_BY_REMOTE_KEY
boot
check "a history that does not start with this boot's power-on is a strike" "$(state)" "autostart=off"

setup 1 ON_BY_REMOTE_KEY
boot
check "a history with only this boot's power-on is a strike" "$(state)" "autostart=off"

setup 1 ON_BY_LAST_WARM OFF_BY_EDID_WRITE
SILENT_CALLS=1 boot
check "the history is asked again when the first answer is lost" "$(state)" "autostart=on strikes=0"

[ "$FAILS" -eq 0 ] || { echo "$FAILS failed"; exit 1; }
echo "all passed"
