#!/bin/sh
# zoom-mu0678 v2 - install / uninstall / log export for "steering-wheel zoom and
# dial-layout following of the CarPlay map in the Virtual Cockpit" on an Audi
# MHI2 MU0678 unit running MHI2_ER_AUG22_P3241 with the altscreen hook v1.1.
# v2 also traces the cluster map's zoom area (setZoomArea = the dial layout the
# View button selects); an installed v1 is upgraded in place.
#
# Run from M.I.B.:  GEM -> m.i.b -> Advanced Settings -> Run individual script
# with the word "zoom" in mod/RUN (mod/command.sh hands over to this file).
#
# What it does is the first word of mod/zoom/ACTION:
#   install    check everything, switch the HMI's own DSI tracer on, reboot
#   uninstall  switch the tracer off, put the stock tracer config back, reboot
#   logs       copy logs and status to the card, change nothing   [default]
# Every run writes its log to <card>/zoom_logs/NNN-<action>/.
#
# The change (the hook already has the wheel reader; it connects to the
# tracer's telnet stream on 127.0.0.1:1798 and sends changeMapZoomLevel):
#   1. /mnt/app/eso/hmi/lsd/traceConfig.properties gets 4 lines changed:
#        use.appender=client        -> use.appender=telnet
#        activate.extension=ctrl    -> #activate.extension=ctrl   (file-access
#                                      extension off)
#        #org.dsi.ifc.keypanel.DSIKeyPanel=full -> uncommented (wheel events)
#        #org.dsi.ifc.map.DSIMapViewerZoomEngine=full -> uncommented (layout)
#      Nothing in the HMI reads this file while the tracer is off.
#   FPS test: while mod/zoom/FPSTEST is on the card, a run on a unit that
#   already has v2 writes "2" to /tmp/mibr-alt111-audi.featv - the hook's own
#   test switch that advertises features=2 for the cluster display. /tmp is RAM:
#   the switch is gone at the next restart. Plug the phone in after that run.
#   2. the empty marker /mnt/app/eso/hmi/lsd/dsitracer_activated - the stock
#      lsd.sh then loads DSITracer.jar and bundles_dsitracer_enabled.properties.
#      This is the switch, written LAST and removed FIRST.
#
# Safety rules:
#   - Nothing is written before every check has passed: firmware train, SHA-1
#     of lsd.sh, lsd.jxe, DSITracer.jar, the tracer bundle list (the files the
#     tracer was link-checked against), the tracer config (stock), the hook
#     (v1.1), no other tracer settings file, no developer mode.
#   - Every file is copied to <name>.new, verified, then renamed into place.
#   - QNX 6.5 /bin/sh is pdksh: no printf, find, dirname, awk or sed is used.
set -u

# PC test harness only. Active only when ZOOM_TEST_ROOT names a directory
# that contains a file THIS_IS_A_TEST_ROOT; never the case on the unit.
R=
FAST=0
if [ -n "${ZOOM_TEST_ROOT:-}" ] && [ -f "$ZOOM_TEST_ROOT/THIS_IS_A_TEST_ROOT" ]; then
    R=$ZOOM_TEST_ROOT
    PATH=$R/bin:$PATH
    FAST=1
else
    PATH=/proc/boot:/bin:/usr/bin:/usr/sbin:/sbin:/mnt/app/armle/bin:/mnt/app/armle/usr/bin:/mnt/app/armle/sbin:/mnt/app/armle/usr/sbin
fi
export PATH
unset LD_PRELOAD

VERSION=zoom-mu0678-v2

case $0 in */*) D=${0%/*} ;; *) D=. ;; esac
D=$(cd "$D" && pwd) || exit 1

# GEM runs on the MMX, where the HMI and /mnt/app live. Forward a launch on RCC.
if [ -z "$R" ] && [ ! -d /mnt/app/eso/hmi/lsd ] && [ -d /net/mmx/mnt/app/eso/hmi/lsd ]; then
    exec on -f mmx /bin/sh "$D/zoom.sh" "$@"
fi

echo "=== $VERSION ==="

case $D in
    */mod/zoom) CARD=${D%/mod/zoom} ;;
    *) echo "FAILED: zoom.sh must be in <card>/mod/zoom/ (it is in $D)"; exit 1 ;;
esac
PKG=$D
APP=$R/mnt/app
L=$APP/eso/hmi/lsd
TC=$L/traceConfig.properties
MARK=$L/dsitracer_activated
DEVMARK=$L/development_activated
SPECIAL=$R/mnt/ota/dsiTraceSettings.properties
LSDSH=$L/lsd.sh
JXE=$R/ifs/lsd.jxe
TRACERJAR=$L/DSITracer.jar
BUNDLES_ON=$L/bundles_dsitracer_enabled.properties
HOOK=$APP/eso/lib/libmibr_carplay111.so
BACKDIR=$APP/root/zoom-backup
BACKUP=$BACKDIR/traceConfig.properties.stock
TMPD=$R/tmp
TC_STOCK_SRC=$PKG/payload/traceConfig.properties.stock
TC_ZOOM_SRC=$PKG/payload/traceConfig.properties.zoom
FEATV=$TMPD/mibr-alt111-audi.featv

# ------------------------------------------------------------ the SD card
can_write() { ( : > "$1/.zoom_write_test" ) 2>/dev/null && rm -f "$1/.zoom_write_test"; }   # subshell: a failed redirection must not end the script
if ! can_write "$CARD"; then
    for m in "$CARD" /fs/sda0 /fs/sdb0 /net/mmx/fs/sda0 /net/mmx/fs/sdb0; do
        [ -f "$m/mod/zoom/zoom.sh" ] || continue
        mount -uw "$m" 2>/dev/null
        if can_write "$m"; then CARD=$m; break; fi
    done
fi
can_write "$CARD" || { echo "FAILED: SD card at $CARD is not writable"; exit 1; }

ACTION=logs
if [ -f "$PKG/ACTION" ]; then
    a=
    read -r a < "$PKG/ACTION" 2>/dev/null
    case $a in
        install*)   ACTION=install ;;
        uninstall*) ACTION=uninstall ;;
        logs*)      ACTION=logs ;;
    esac
fi

BASE=$CARD/zoom_logs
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

# ------------------------------------------------------------ helpers
say() { echo "$@"; echo "$@" >> "$LOG" 2>/dev/null; }

CHANGED=0       # something under /mnt/app was written or removed

# sha1_of <file>: the 40-hex-digit SHA-1 printed by the tool, or empty
SHA1=
sha1_of() {
    [ -n "$SHA1" ] && [ -f "$1" ] || { echo ""; return; }
    set -- $("$SHA1" "$1" 2>/dev/null)
    for t in "$@"; do
        case $t in
            *[!0-9a-f]*) ;;
            *) if [ ${#t} -eq 40 ]; then echo "$t"; return; fi ;;
        esac
    done
    echo ""
}

# size_of <file>: 5th field of ls -l, empty if missing
size_of() { set -- $(ls -l "$1" 2>/dev/null); echo "${5:-}"; }

tc_state() {     # stock | ours (v2) | old (v1) | missing | UNKNOWN(<sha1>)
    [ -f "$TC" ] || { echo missing; return; }
    c=$(sha1_of "$TC")
    if [ "$c" = "$EXP_TC_STOCK" ]; then echo stock
    elif [ "$c" = "$EXP_TC_ZOOM" ]; then echo ours
    elif [ "$c" = "$EXP_TC_ZOOM_V1" ]; then echo old
    else echo "UNKNOWN($c)"; fi
}

mark_state() {   # off | ours (empty file) | OTHER
    if [ ! -e "$MARK" ]; then echo off; return; fi
    if [ -f "$MARK" ] && [ "$(size_of "$MARK")" = 0 ]; then echo ours; else echo OTHER; fi
}

die() {
    say "!! $*"
    rm -f "$TC.new" "$MARK.new" "$BACKUP.new" 2>/dev/null
    if [ $CHANGED -eq 0 ]; then
        say "!! STOPPED. Nothing on the unit was changed."
    else
        case $(mark_state)/$(tc_state) in
            off/*)  say "!! STOPPED. The tracer is OFF: the HMI starts as stock."
                    say "!! Tracer config file: $(tc_state). Run 'uninstall' to tidy up, or 'install' again." ;;
            ours/ours|ours/old)
                    say "!! STOPPED. The tracer stays on with a known config ($(tc_state)); restarting is fine."
                    say "!! Run 'install' again, or 'uninstall'." ;;
            *)      say "!! STOPPED. The tracer marker IS in place; config: $(tc_state)."
                    say "!! Do not restart. Send this log; or run 'uninstall'." ;;
        esac
    fi
    mount -ur "$APP" 2>/dev/null
    sync
    say "Log: $LOG"
    exit 1
}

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

# Pick the first sha1sum that hashes the stock config on the card correctly.
find_sha1() {
    [ -n "$EXP_TC_STOCK" ] && [ -f "$TC_STOCK_SRC" ] || return 1
    for t in /net/rcc/usr/bin/sha1sum /usr/bin/sha1sum /bin/sha1sum /proc/boot/sha1sum; do
        [ -f "$R$t" ] || continue
        SHA1=$R$t
        if [ "$(sha1_of "$TC_STOCK_SRC")" = "$EXP_TC_STOCK" ]; then return 0; fi
        SHA1=
    done
    return 1
}

EXP_TRAIN=; EXP_LSDSH=; EXP_JXE=; EXP_TRACERJAR=; EXP_BUNDLES_ON=; EXP_TC_STOCK=; EXP_TC_ZOOM=; EXP_TC_ZOOM_V1=; EXP_HOOK=
load_expected() {
    [ -f "$PKG/EXPECTED" ] || return 1
    exec 4< "$PKG/EXPECTED"
    while read -r k v <&4; do
        v=${v%%[!A-Za-z0-9_]*}
        case $k in
            EXP_TRAIN)      EXP_TRAIN=$v ;;
            EXP_LSDSH)      EXP_LSDSH=$v ;;
            EXP_JXE)        EXP_JXE=$v ;;
            EXP_TRACERJAR)  EXP_TRACERJAR=$v ;;
            EXP_BUNDLES_ON) EXP_BUNDLES_ON=$v ;;
            EXP_TC_STOCK)   EXP_TC_STOCK=$v ;;
            EXP_TC_ZOOM)    EXP_TC_ZOOM=$v ;;
            EXP_TC_ZOOM_V1) EXP_TC_ZOOM_V1=$v ;;
            EXP_HOOK)       EXP_HOOK=$v ;;
        esac
    done
    exec 4<&-
    [ -n "$EXP_TRAIN" ] && [ -n "$EXP_LSDSH" ] && [ -n "$EXP_JXE" ] && [ -n "$EXP_TRACERJAR" ] && \
    [ -n "$EXP_BUNDLES_ON" ] && [ -n "$EXP_TC_STOCK" ] && [ -n "$EXP_TC_ZOOM" ] && \
    [ -n "$EXP_TC_ZOOM_V1" ] && [ -n "$EXP_HOOK" ]
}

read_train() {
    TRAIN=
    for f in "$R/net/rcc/mnt/efs-persist/SWDL/CachedTrain.txt" "$R/mnt/efs-persist/SWDL/CachedTrain.txt"; do
        if [ -f "$f" ]; then read -r TRAIN < "$f"; break; fi
    done
    TRAIN=${TRAIN%%[!A-Za-z0-9_]*}
}

# put_file <src> <dst> <sha1>: copy to dst.new, verify, rename, verify
put_file() {
    rm -f "$2.new"
    cp "$1" "$2.new" || return 1
    chmod 644 "$2.new" || return 1
    if [ "$(sha1_of "$2.new")" != "$3" ]; then rm -f "$2.new"; return 1; fi
    mv -f "$2.new" "$2" || { rm -f "$2.new"; return 1; }
    [ "$(sha1_of "$2")" = "$3" ]
}

reboot_countdown() {
    sync
    say ""
    say "The unit will REBOOT in 30 seconds to load the change."
    say "Take a photo of this screen now. Leave the SD card in."
    i=30
    while [ $i -gt 0 ]; do
        [ $FAST -eq 1 ] || sleep 5
        i=$((i-5))
        echo "  ... $i"
    done
    say "Rebooting now."
    sync
    on -f rcc /usr/apps/mib2_ioc_flash reboot >> "$LOG" 2>&1
    [ $FAST -eq 1 ] || sleep 20
    say "If the unit did not restart by itself, restart it by hand."
}

# ------------------------------------------------------------ logs (read-only)
grep_last() {   # grep_last <pattern> <file>: last matching line, or empty
    gl=
    grep "$1" "$2" > "$OUT/.grep" 2>/dev/null
    while read -r l; do gl=$l; done < "$OUT/.grep"
    rm -f "$OUT/.grep"
    echo "$gl"
}

do_logs() {
    say "Collecting logs (read-only)..."
    for f in "$TMPD/altscreen111.log" "$TMPD/vc_render.log" "$TMPD/r25-autostart.log" \
             "$TMPD/r44-watch.pid" "$TMPD"/mibr-*; do
        [ -f "$f" ] || continue
        case $f in *.h264) continue ;; esac
        cp "$f" "$OUT/tmp/" 2>/dev/null
    done
    run_t 10 pidin_ar pidin ar
    run_t 10 netstat  netstat -an
    run_t 30 sloginfo sloginfo
    run_t 10 ls_lsd   ls -la "$L" "$L/jars" "$BACKDIR" "$R/mnt/ota"
    say "  tracer marker:         $(mark_state)"
    say "  tracer config:         $(tc_state)"
    if grep 'bundles_dsitracer_enabled' "$OUT/cmd/pidin_ar.txt" > /dev/null 2>&1; then
        say "  HMI running with tracer: yes"
    else
        say "  HMI running with tracer: no"
    fi
    if grep '1798' "$OUT/cmd/netstat.txt" > /dev/null 2>&1; then
        say "  tracer port 1798:      open"
    else
        say "  tracer port 1798:      not open"
    fi
    if [ -f "$FEATV" ]; then say "  fps test (features=2): on for this power cycle"
    else say "  fps test (features=2): off"; fi
    A=$TMPD/altscreen111.log
    if [ -f "$A" ]; then
        say "  hook connected to tracer: $(grep -c 'r52 wheel: connected' "$A" 2>/dev/null) time(s)"
        say "  wheel zoom steps:      $(grep -c 'r52 wheel: step' "$A" 2>/dev/null)"
        x=$(grep_last 'r52 wheel: step' "$A"); [ -n "$x" ] && say "  last step: ${x#*r52 wheel: }"
        say "  layout announcements:  $(grep -c 'r55 zone: setZoomArea' "$A" 2>/dev/null)"
        say "  layout switches:       $(grep -c 'r56 layout -> slot' "$A" 2>/dev/null)"
        x=$(grep_last 'r56 layout -> slot' "$A"); [ -n "$x" ] && say "  last switch: ${x#*r56 layout -> }"
        say "  sessions with features=2: $(grep -c 'r50 features override=2' "$A" 2>/dev/null)"
        say "  route active seen:     $(grep -c 'MODES_CHANGED parsed.*turns=1' "$A" 2>/dev/null) time(s)"
        x=$(grep_last 'NATIVE-B rx' "$A"); [ -n "$x" ] && say "  last rx: ${x#*NATIVE-B }"
    else
        say "  no CarPlay map log yet (it appears once a phone is connected)"
    fi
    sync
}

# ------------------------------------------------------------ install
check_unit() {
    say "Checking the unit..."
    read_train
    [ "$TRAIN" = "$EXP_TRAIN" ] || die "firmware train '$TRAIN' is not $EXP_TRAIN"
    say "  train          $TRAIN  ok"
    [ "$(sha1_of "$LSDSH")" = "$EXP_LSDSH" ] || die "lsd.sh is not the stock file: another mod?"
    say "  lsd.sh         stock  ok"
    [ "$(sha1_of "$TRACERJAR")" = "$EXP_TRACERJAR" ] || die "DSITracer.jar is not the checked file"
    say "  DSITracer.jar  identical to the checked file  ok"
    [ "$(sha1_of "$BUNDLES_ON")" = "$EXP_BUNDLES_ON" ] || die "bundles_dsitracer_enabled.properties is not the checked file"
    say "  tracer bundle list  ok"
    [ ! -e "$SPECIAL" ] || die "${SPECIAL#$R} exists: it would replace the tracer config"
    [ ! -e "$DEVMARK" ] || die "${DEVMARK#$R} exists: developer mode is on"
    say "  no other tracer settings, no developer mode  ok"
    [ "$(sha1_of "$HOOK")" = "$EXP_HOOK" ] || die "the CarPlay map hook v1.1 is not installed (zoom needs it)"
    say "  CarPlay map hook  v1.1  ok"
    say "  checking the HMI image /ifs/lsd.jxe (58 MB, up to a minute)..."
    [ "$(sha1_of "$JXE")" = "$EXP_JXE" ] || die "/ifs/lsd.jxe is not the HMI image the tracer was checked against"
    say "  lsd.jxe        identical to the analysed image  ok"
}

# fps_test: the hook's own test switch, in RAM (/tmp), only while FPSTEST is on the card
fps_test() {
    [ -f "$PKG/FPSTEST" ] || return 0
    rm -f "$FEATV"
    ( echo 2 > "$FEATV" ) 2>/dev/null
    v=
    [ -f "$FEATV" ] && read -r v < "$FEATV"
    if [ "$v" = 2 ]; then
        say ""
        say "FPS TEST ON: the CarPlay map is offered with features=2 until the next restart."
        say "Plug the phone in now (or unplug it and plug it in again)."
    else
        say "  (fps test switch could not be written - no change)"
    fi
}

do_install() {
    say "Checking the files on the SD card..."
    [ "$(sha1_of "$TC_ZOOM_SRC")" = "$EXP_TC_ZOOM" ] || die "payload traceConfig.properties.zoom is damaged - remake the card"
    say "  card ok   traceConfig.properties.stock / .zoom"
    check_unit
    TS=$(tc_state); MS=$(mark_state)
    say "  tracer config  $TS"
    say "  tracer marker  $MS"
    case "$TS/$MS" in
        stock/off) ;;
        ours/off)  say "  (config already switched by an earlier run)" ;;
        old/off|old/ours) say "  zoom v1 found - upgrading the tracer config to v2" ;;
        ours/ours)
            say "Already installed and verified - nothing to install."
            fps_test
            say "Exporting logs instead."
            do_logs
            return 0 ;;
        *) die "tracer config '$TS' with marker '$MS' is not a state this installer knows" ;;
    esac
    if [ -e "$BACKUP" ] && [ "$(sha1_of "$BACKUP")" != "$EXP_TC_STOCK" ]; then
        die "an unknown file is already at ${BACKUP#$R}"
    fi

    say "All checks passed. Installing..."
    mount -uw "$APP" 2>/dev/null
    can_write "$L" || die "/mnt/app could not be made writable"
    CHANGED=1
    mkdir -p "$BACKDIR" || die "cannot create ${BACKDIR#$R}"
    if [ ! -f "$BACKUP" ]; then
        put_file "$TC_STOCK_SRC" "$BACKUP" "$EXP_TC_STOCK" || die "backup of the stock tracer config failed"
        say "  saved stock config  ${BACKUP#$R}"
    fi
    if [ "$TS" = stock ] || [ "$TS" = old ]; then
        cp "$TC" "$OUT/traceConfig.properties.before" 2>/dev/null
        put_file "$TC_ZOOM_SRC" "$TC" "$EXP_TC_ZOOM" || die "could not write the new tracer config"
        say "  tracer config switched  ${TC#$R}"
    fi
    sync
    if [ "$MS" = ours ]; then
        say "  tracer marker already in place  ${MARK#$R}"
    else
        # the switch, last
        rm -f "$MARK.new"
        ( : > "$MARK.new" ) 2>/dev/null || die "could not create ${MARK#$R}.new"
        mv -f "$MARK.new" "$MARK" || die "could not move the marker into place"
        sync
        [ "$(mark_state)" = ours ] || die "the marker did not verify"
        say "  tracer switched on  ${MARK#$R}"
    fi
    mount -ur "$APP" 2>/dev/null

    say "Final check..."
    [ "$(tc_state)" = ours ] || die "final check: tracer config is not ours"
    [ "$(mark_state)" = ours ] || die "final check: marker missing"
    [ ! -e "$TC.new" ] && [ ! -e "$MARK.new" ] || die "final check: temporary file left behind"
    [ "$(sha1_of "$LSDSH")" = "$EXP_LSDSH" ] || die "final check: lsd.sh changed"
    say "  everything verified  ok"
    say ""
    say "INSTALL COMPLETE."
    reboot_countdown
}

# ------------------------------------------------------------ uninstall
do_uninstall() {
    rm -f "$TC.new" "$MARK.new" 2>/dev/null
    TS=$(tc_state); MS=$(mark_state)
    say "  tracer marker  $MS"
    say "  tracer config  $TS"
    NEED_REBOOT=0
    case $MS in
        ours)
            mount -uw "$APP" 2>/dev/null
            CHANGED=1
            rm -f "$MARK"
            sync
            [ ! -e "$MARK" ] || die "could not remove ${MARK#$R}"
            say "  tracer switched off (marker removed)"
            NEED_REBOOT=1 ;;
        off) ;;
        *)
            say "  marker left in place (not ours): ${MARK#$R}"
            say "  It is not the empty file this installer creates; the tracer config"
            say "  is not touched either."
            say "No reboot needed."
            return 0 ;;
    esac
    case $TS in
        ours|old)
            if [ -f "$BACKUP" ] && [ "$(sha1_of "$BACKUP")" = "$EXP_TC_STOCK" ]; then src=$BACKUP
            else src=$TC_STOCK_SRC; say "  (using the stock copy on the card)"; fi
            mount -uw "$APP" 2>/dev/null
            CHANGED=1
            put_file "$src" "$TC" "$EXP_TC_STOCK" || die "could not put the stock tracer config back"
            sync
            say "  stock tracer config restored" ;;
        stock) say "  tracer config is already stock" ;;
        *)     say "  tracer config left in place (not ours): $TS" ;;
    esac
    mount -ur "$APP" 2>/dev/null
    say "  (the stock config backup stays in ${BACKDIR#$R})"
    say ""
    say "UNINSTALL COMPLETE."
    if [ $NEED_REBOOT -eq 1 ]; then reboot_countdown
    else say "No reboot needed."; fi
}

# ------------------------------------------------------------ main
say "action: $ACTION    log: $OUT"
if ! load_expected; then
    [ "$ACTION" = logs ] || die "mod/zoom/EXPECTED missing or incomplete on the card"
fi
if ! find_sha1; then
    [ "$ACTION" = logs ] || die "sha1 self-test failed: no working sha1sum, or the card is damaged"
    say "  (no working sha1sum - hashes skipped)"
else
    say "  sha1 tool: $SHA1"
fi
case $ACTION in
    install)   do_install ;;
    uninstall) do_uninstall ;;
    *)         do_logs ;;
esac
sync
say "DONE: $OUT"
