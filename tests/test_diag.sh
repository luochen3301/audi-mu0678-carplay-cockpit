#!/bin/bash
# Simulated-unit tests for mod/diag/diag.sh via mod/command.sh.
# usage: bash tests/test_diag.sh <workdir>
set -u
W=$(cd "$(dirname "$0")/.." && pwd)
SRC=${SRC_DIR:-$W/src-sd}
T=${1:?workdir}
PASS=0; FAIL=0
ok()   { echo "    PASS  $1"; PASS=$((PASS+1)); }
bad()  { echo "    FAIL  $1"; FAIL=$((FAIL+1)); }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }
SUT_SHELL=${SUT_SHELL:-dash}
mkdir -p "$T/shim"; printf '#!/bin/sh\nexec %s "$@"\n' "$SUT_SHELL" > "$T/shim/sh"; chmod +x "$T/shim/sh"

L=mnt/app/eso/hmi/lsd
make_env() {
    rm -rf "$T/root" "$T/card" "$T/calls.log"
    R=$T/root; CARD=$T/card
    mkdir -p "$R/bin" "$R/$L/jars" "$R/tmp" "$R/mnt/ota/system/core" "$R/mnt/system/etc/eso/production" "$R/mnt/app/eso/lib"
    touch "$R/THIS_IS_A_TEST_ROOT"
    echo '"LD_PRELOAD=/mnt/app/eso/lib/libmibr_carplay111.so",' > "$R/mnt/system/etc/eso/production/smartphone_integrator.json"
    echo jar > "$R/$L/jars/NavActiveIgnore.jar"
    printf '1.0 [altscreen111] r25-autostart: spawn pid=1\n1.1 [altscreen111] SETUP entry streams=<none>\n9.0 [altscreen111] GEN2 TEARDOWN entry request=NULL reason=-6753\n' > "$R/tmp/altscreen111.log"
    echo vc > "$R/tmp/vc_render.log"; echo s > "$R/tmp/mibr-alt111-gen2.status"; echo big > "$R/tmp/mibr-alt111-cap.h264"
    cat > "$R/bin/sloginfo" <<'EOF'
#!/bin/sh
echo "Jan 01 00:02:15    5    12   100 USB-0.3:0: vid=05ac, did=12a8: Insertion"
echo "Jan 01 00:02:16    5    12   100 USB-0.1:0: vid=1a96, did=2018: Launch mm-ipod -d iap2"
echo "Jan 01 00:02:56    5    12   100 USB-0.3:0: vid=05ac, did=12a8: Insertion"
echo "Jan 01 00:03:07    2    10     0 run fault pid 123 ip 0x103e4b4"
EOF
    for c in mount on pidin netstat; do
        printf '#!/bin/sh\necho "%s $*" >> "%s/calls.log"\necho "%s output"\n' "$c" "$T" "$c" > "$R/bin/$c"; chmod +x "$R/bin/$c"
    done
    chmod +x "$R/bin/sloginfo"
    mkdir -p "$CARD/mod/diag"
    cp "$SRC/command.sh" "$CARD/mod/command.sh"; cp "$SRC/diag/diag.sh" "$CARD/mod/diag/diag.sh"
    printf 'diag\r\n' > "$CARD/mod/RUN"
}
set_action() { printf '%s\n' "$1" > "$CARD/mod/diag/ACTION"; }
flash() { (cd "$R" && find . -type f ! -path './bin/*' ! -path './tmp/*' -print0 | sort -z | xargs -0 sha256sum); }
whole() { (cd "$R" && find . ! -path './bin*' -print0 | sort -z | xargs -0 ls -ld --time-style=+ 2>/dev/null | awk '{print $1, $5, $NF}'; flash); }
RC=0
run() { PATH="$T/shim:$PATH" DIAG_TEST_ROOT="$R" "$SUT_SHELL" "$CARD/mod/command.sh" > "$T/out.txt" 2>&1; RC=$?; }
out() { grep -q -- "$1" "$T/out.txt"; }
SW1=tmp/mibr-alt111-audi.no-alt-display; SW2=tmp/mibr-alt111-audi.features-stock

for f in "$SRC/diag/diag.sh" "$SRC/command.sh"; do
    check "no CR in ${f##*/}" '[ "$(tr -cd "\r" < "$f" | wc -c)" -eq 0 ]'
    check "dash -n ${f##*/}" 'dash -n "$f"'
done
WRX='(>|cp |mv |rm |mkdir ).*(\$L[/" ]|/mnt/app|/mnt/system|\$CFG)'
check "never writes /mnt/app or /mnt/system" '! grep -nE "$WRX" "$SRC/diag/diag.sh" | grep -v "^[0-9]*: *#" | grep -q .'
printf 'echo x > "$L/jars/evil"\n' > "$T/wrx_probe.sh"
check "  (that check does catch a write into \$L)" 'grep -nE "$WRX" "$T/wrx_probe.sh" | grep -q .'

echo "== D1 collect (default ACTION missing): read-only, also /tmp untouched"
make_env; BEFORE=$(whole); run; AFTER=$(whole); O=$(ls -d "$CARD"/diag_logs/001-collect)
check "exit 0, action collect" '[ $RC -eq 0 ] && out "action: collect"'
check "unit (incl. /tmp) unchanged" '[ "$BEFORE" = "$AFTER" ]'
check "never remounted" '! grep -q "^mount -uw" "$T/calls.log" 2>/dev/null'
check "hook logs copied, .h264 skipped" '[ -f "$O/tmp/altscreen111.log" ] && [ -f "$O/tmp/mibr-alt111-gen2.status" ] && [ ! -f "$O/tmp/mibr-alt111-cap.h264" ]'
check "sloginfo, pidin, netstat, dio env captured" '[ -s "$O/cmd/sloginfo.txt" ] && grep -q "^pidin ar" "$T/calls.log" && grep -q "^pidin -p dio_manager env" "$T/calls.log" && grep -q "^netstat -an" "$T/calls.log"'
check "summary counts" 'out "Apple USB device plug-ins:  2" && out "CarPlay USB link starts:    1" && out "dio_manager faults:         1" && out "CarPlay sessions (hook):    1" && out "whole-session teardowns:    1"'
check "reports hook + dual nav present, switches off" 'out "CarPlay map hook in config: yes" && out "dual navigation jar:        yes" && out "test switches (before):     off"'
check "no switch created" '[ ! -e "$R/$SW1" ] && [ ! -e "$R/$SW2" ]'

echo "== D2 test-on: logs first, then both RAM switches"
make_env; set_action test-on; BEFORE=$(flash); run; AFTER=$(flash)
check "exit 0, switches ON" '[ $RC -eq 0 ] && out "TEST SWITCHES ON" && [ -f "$R/$SW1" ] && [ -f "$R/$SW2" ]'
check "flash unchanged (only /tmp written)" '[ "$BEFORE" = "$AFTER" ]'
check "state reported before switching was off" 'out "test switches (before):     off"'
check "switches are empty files" '[ ! -s "$R/$SW1" ] && [ ! -s "$R/$SW2" ]'

echo "== D3 run test-on again: reports ON before"
run
check "second run sees ON, folder 002" 'out "test switches (before):     ON" && [ -d "$CARD/diag_logs/002-test-on" ]'

echo "== D4 test-off removes them"
set_action test-off; run
check "switches gone" '[ $RC -eq 0 ] && [ ! -e "$R/$SW1" ] && [ ! -e "$R/$SW2" ] && out "test switches now: off"'

echo "== D5 /tmp switch cannot be created is reported"
make_env; set_action test-on; mkdir "$R/$SW1"; run
check "says could not create" 'out "could not create the test switches"'

echo "== D6 garbage ACTION -> collect, read-only"
make_env; set_action "format-all"; BEFORE=$(whole); run; AFTER=$(whole)
check "collect, unchanged" '[ $RC -eq 0 ] && out "action: collect" && [ "$BEFORE" = "$AFTER" ]'

echo "== D7 no hook log yet"
make_env; rm "$R/tmp/altscreen111.log"; run
check "says no session log" '[ $RC -eq 0 ] && out "no CarPlay map log in /tmp"'

echo
echo "RESULT: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
