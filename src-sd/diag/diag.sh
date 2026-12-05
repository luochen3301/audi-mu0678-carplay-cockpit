#!/bin/sh
# diag-mu0678 v1 - log export and a RAM-only A/B switch for CarPlay problems
# (written for: a wireless CarPlay adapter connects but shows no picture).
#
# Run from M.I.B.:  GEM -> m.i.b -> Advanced Settings -> Run individual script
# with the word "diag" in mod/RUN.
#
# What it does is the first word of mod/diag/ACTION:
#   collect    copy logs and status to the card, change nothing      [default]
#   test-on    collect, then create two marker files in /tmp that make the
#              CarPlay map hook answer the phone/adapter exactly like stock
#              (no second "cluster" display, stock feature list):
#                /tmp/mibr-alt111-audi.no-alt-display
#                /tmp/mibr-alt111-audi.features-stock
#              /tmp is RAM: both vanish at the next restart of the unit.
#   test-off   collect, then remove those two markers again
# Every run writes to <card>/diag_logs/NNN-<action>/.
#
# Nothing under /mnt/app, /mnt/system or any other flash partition is ever
# written; /mnt/app is never remounted. QNX 6.5 /bin/sh is pdksh.
set -u

# PC test harness only. Active only when DIAG_TEST_ROOT names a directory
# that contains a file THIS_IS_A_TEST_ROOT; never the case on the unit.
R=
if [ -n "${DIAG_TEST_ROOT:-}" ] && [ -f "$DIAG_TEST_ROOT/THIS_IS_A_TEST_ROOT" ]; then
    R=$DIAG_TEST_ROOT
    PATH=$R/bin:$PATH
else
    PATH=/proc/boot:/bin:/usr/bin:/usr/sbin:/sbin:/mnt/app/armle/bin:/mnt/app/armle/usr/bin:/mnt/app/armle/sbin:/mnt/app/armle/usr/sbin
fi
export PATH
unset LD_PRELOAD

VERSION=diag-mu0678-v1

case $0 in */*) D=${0%/*} ;; *) D=. ;; esac
D=$(cd "$D" && pwd) || exit 1

# GEM runs on the MMX, where CarPlay lives. Forward a launch on RCC.
if [ -z "$R" ] && [ ! -d /mnt/app/eso/hmi/lsd ] && [ -d /net/mmx/mnt/app/eso/hmi/lsd ]; then
    exec on -f mmx /bin/sh "$D/diag.sh" "$@"
fi

echo "=== $VERSION ==="

case $D in
    */mod/diag) CARD=${D%/mod/diag} ;;
    *) echo "FAILED: diag.sh must be in <card>/mod/diag/ (it is in $D)"; exit 1 ;;
esac
PKG=$D
TMPD=$R/tmp
SW1=$TMPD/mibr-alt111-audi.no-alt-display
SW2=$TMPD/mibr-alt111-audi.features-stock
L=$R/mnt/app/eso/hmi/lsd
CFG=$R/mnt/system/etc/eso/production/smartphone_integrator.json

# ------------------------------------------------------------ the SD card
can_write() { ( : > "$1/.diag_write_test" ) 2>/dev/null && rm -f "$1/.diag_write_test"; }   # subshell: a failed redirection must not end the script
if ! can_write "$CARD"; then
    for m in "$CARD" /fs/sda0 /fs/sdb0 /net/mmx/fs/sda0 /net/mmx/fs/sdb0; do
        [ -f "$m/mod/diag/diag.sh" ] || continue
        mount -uw "$m" 2>/dev/null
        if can_write "$m"; then CARD=$m; break; fi
    done
fi
can_write "$CARD" || { echo "FAILED: SD card at $CARD is not writable"; exit 1; }

ACTION=collect
if [ -f "$PKG/ACTION" ]; then
    a=
    read -r a < "$PKG/ACTION" 2>/dev/null
    case $a in
        test-on*)  ACTION=test-on ;;
        test-off*) ACTION=test-off ;;
        collect*)  ACTION=collect ;;
    esac
fi

BASE=$CARD/diag_logs
mkdir -p "$BASE" || { echo "FAILED: mkdir $BASE"; exit 1; }
last=0
for d in "$BASE"/*; do
    v=${d##*/}
    v=${v%%-*}
    case $v in ''|*[!0-9]*) continue ;; esac
    while :; do case $v in 0?*) v=${v#0} ;; *) break ;; esac; done   # 008 is octal to ksh
    if [ "$v" -gt "$last" ]; then last=$v; fi
done
n=$((last+1))
case $n in ?) NN=00$n ;; ??) NN=0$n ;; *) NN=$n ;; esac
OUT=$BASE/$NN-$ACTION
mkdir "$OUT" || { echo "FAILED: mkdir $OUT"; exit 1; }
mkdir "$OUT/cmd" "$OUT/tmp" 2>/dev/null
LOG=$OUT/log.txt
: > "$LOG"

say() { echo "$@"; echo "$@" >> "$LOG" 2>/dev/null; }

# run_t <seconds> <name> <command...>: output to cmd/<name>.txt, stopped after <seconds>
run_t() {
    t=$1; f=$OUT/cmd/$2.txt; shift 2
    echo "# $*" > "$f"
    "$@" >> "$f" 2>&1 &
    p=$!; i=0
    while kill -0 $p 2>/dev/null; do
        if [ $i -ge $t ]; then
            kill $p 2>/dev/null
            echo "(stopped after ${t}s)" >> "$f"
            break
        fi
        sleep 1; i=$((i+1))
    done
    wait $p 2>/dev/null
    echo "(exit $?)" >> "$f"
}

count() { c=$(grep -c "$1" "$2" 2>/dev/null); echo "${c:-0}"; }
sw_state() { if [ -f "$SW1" ] && [ -f "$SW2" ]; then echo ON; elif [ -f "$SW1" ] || [ -f "$SW2" ]; then echo PARTIAL; else echo off; fi; }

# ------------------------------------------------------------ collect (read-only)
say "action: $ACTION    log: $OUT"
say "Collecting logs (read-only)..."
for f in "$TMPD/altscreen111.log" "$TMPD/vc_render.log" "$TMPD/r25-autostart.log" "$TMPD/r44-watch.pid" "$TMPD"/mibr-*; do
    [ -f "$f" ] || continue
    case $f in *.h264) continue ;; esac
    cp "$f" "$OUT/tmp/" 2>/dev/null
done
run_t 10 ls_tmp   ls -la "$TMPD"
run_t 10 pidin_ar pidin ar
run_t 10 dio_env  pidin -p dio_manager env
run_t 10 netstat  netstat -an
run_t 10 ls_core  ls -la "$R/mnt/ota/system/core"
run_t 10 ls_jars  ls -la "$L/jars"
run_t 60 sloginfo sloginfo
sync

S=$OUT/cmd/sloginfo.txt
A=$TMPD/altscreen111.log
if grep 'LD_PRELOAD=/mnt/app/eso/lib/libmibr_carplay111.so' "$CFG" > /dev/null 2>&1; then H=yes; else H=no; fi
if [ -e "$L/jars/NavActiveIgnore.jar" ]; then J=yes; else J=no; fi
say ""
say "  CarPlay map hook in config: $H"
say "  dual navigation jar:        $J"
say "  test switches (before):     $(sw_state)"
say "  Apple USB device plug-ins:  $(count 'vid=05ac.*Insertion' "$S")"
say "  CarPlay USB link starts:    $(count 'vid=1a96.*Launch mm-ipod' "$S")"
say "  dio_manager faults:         $(count 'run fault' "$S")"
if [ -f "$A" ]; then
    say "  CarPlay sessions (hook):    $(count 'r25-autostart: spawn' "$A")"
    say "  session setups (hook):      $(count 'SETUP entry' "$A")"
    say "  whole-session teardowns:    $(count 'TEARDOWN entry request=NULL' "$A")"
    say "  /info with test switch:     $(count 'no-alt-display marker present' "$A")"
else
    say "  no CarPlay map log in /tmp (no CarPlay session since the last restart)"
fi

# ------------------------------------------------------------ RAM-only switches
case $ACTION in
    test-on)
        ( : > "$SW1" ) 2>/dev/null; ( : > "$SW2" ) 2>/dev/null
        say ""
        if [ "$(sw_state)" = ON ]; then
            say "TEST SWITCHES ON (in RAM, gone at the next restart)."
            say "The hook now answers the phone/adapter like stock:"
            say "no cluster display, stock feature list."
            say "Unplug the wireless adapter, wait 10 s, plug it in again."
        else
            say "!! could not create the test switches in /tmp ($(sw_state))"
        fi ;;
    test-off)
        rm -f "$SW1" "$SW2"
        say ""
        say "test switches now: $(sw_state)" ;;
esac
sync
say ""
say "DONE: $OUT"
say "Nothing on the unit's flash was changed."
