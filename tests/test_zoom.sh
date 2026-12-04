#!/bin/bash
# Simulated-unit tests for mod/zoom/zoom.sh (steering-wheel zoom and dial-layout
# following via the HMI DSI tracer, plus the RAM-only features=2 test switch).
# usage: bash tests/test_zoom.sh <workdir>
# Uses the real build tree (build/sd-zoom/mod) and the real files collected from
# the car (lsd.sh, lsd.jxe, DSITracer.jar, bundle list, tracer config, hook v1.1).
# Also needs a JDK (javac/java) for the java.util.Properties comparison.
set -u
W=$(cd "$(dirname "$0")/.." && pwd)
BUILD=${BUILD_DIR:-$W/build/sd-zoom/mod}
N=$W/car-data/navignore_collect/001/files
Z=$W/car-data/zoom_collect/001/files
if [ -z "${JAVAC:-}" ]; then JAVAC=$(command -v javac 2>/dev/null || true); fi
[ -n "$JAVAC" ] || JAVAC="/c/Program Files/Java/jdk-17/bin/javac.exe"
if [ -z "${JAVA:-}" ]; then JAVA=$(command -v java 2>/dev/null || true); fi
[ -n "$JAVA" ] || JAVA="/c/Program Files/Java/jdk-17/bin/java.exe"
# Private inputs (OEM files from your own car, build output): skip, do not fail, when absent.
need() { for f in "$@"; do [ -e "$f" ] || { echo "SKIP: $(basename "$0") needs $f (see car-data/README.md, inputs/README.md)"; exit 77; }; done; }
need "$BUILD/zoom/zoom.sh" "$N/ifs__lsd.jxe" "$N/mnt__app__eso__hmi__lsd__lsd.sh" \
     "$Z/mnt__app__eso__hmi__lsd__DSITracer.jar" "$Z/mnt__app__eso__hmi__lsd__bundles_dsitracer_enabled.properties" \
     "$Z/mnt__app__eso__hmi__lsd__traceConfig.properties" "$W/inputs/libaltscreen111-v11.so" \
     "$W/inputs/libaltscreen111.so" "$W/inputs/navignore/navignore_audi.jar" "$JAVAC" "$JAVA"
winpath() { if command -v cygpath > /dev/null 2>&1; then cygpath -w "$1"; else echo "$1"; fi; }
T=${1:?workdir}
PASS=0; FAIL=0
ok()   { echo "    PASS  $1"; PASS=$((PASS+1)); }
bad()  { echo "    FAIL  $1"; FAIL=$((FAIL+1)); }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }

L=mnt/app/eso/hmi/lsd
STOCK_JARS="AppDevelopment.jar DevelopmentStubEvo.jar RemoteHMI-Libs-Ext.jar diag.jar lang_data.zip locale.zip xEventRecorder.jar xEventRecorderEvo.jar xTcpKeyPanel.jar xTcpLog.jar"
mkdir -p "$T"
CACHE=$T/jxe-cache.jxe
[ -f "$CACHE" ] || cp "$N/ifs__lsd.jxe" "$CACHE"
chmod u+w "$CACHE"
SUT_SHELL=${SUT_SHELL:-dash}
mkdir -p "$T/shim"; printf '#!/bin/sh\nexec %s "$@"\n' "$SUT_SHELL" > "$T/shim/sh"; chmod +x "$T/shim/sh"
R=; CARD=

park_jxe() { if [ -n "$R" ] && [ -f "$R/ifs/lsd.jxe" ] && [ ! -f "$CACHE" ]; then mv "$R/ifs/lsd.jxe" "$CACHE"; fi; }
make_env() {
    park_jxe
    rm -rf "$T/root" "$T/card" "$T/calls.log"
    R=$T/root; CARD=$T/card
    mkdir -p "$R/bin" "$R/$L/jars" "$R/ifs/jre/bin" "$R/mnt/app/eso/lib" "$R/mnt/app/root" "$R/mnt/ota" \
             "$R/net/rcc/usr/bin" "$R/net/rcc/mnt/efs-persist/SWDL" "$R/tmp"
    touch "$R/THIS_IS_A_TEST_ROOT"
    echo MHI2_ER_AUG22_P3241 > "$R/net/rcc/mnt/efs-persist/SWDL/CachedTrain.txt"
    cp "$N/mnt__app__eso__hmi__lsd__lsd.sh" "$R/$L/lsd.sh"
    cp "$Z/mnt__app__eso__hmi__lsd__DSITracer.jar" "$R/$L/DSITracer.jar"
    cp "$Z/mnt__app__eso__hmi__lsd__bundles_dsitracer_enabled.properties" "$R/$L/bundles_dsitracer_enabled.properties"
    cp "$Z/mnt__app__eso__hmi__lsd__traceConfig.properties" "$R/$L/traceConfig.properties"
    cp "$W/inputs/libaltscreen111-v11.so" "$R/mnt/app/eso/lib/libmibr_carplay111.so"
    mv "$CACHE" "$R/ifs/lsd.jxe"
    for j in $STOCK_JARS; do echo "stock $j" > "$R/$L/jars/$j"; done
    cp "$W/inputs/navignore/navignore_audi.jar" "$R/$L/jars/NavActiveIgnore.jar"   # dual nav is installed
    printf '#!/bin/sh\nexec sha1sum "$@"\n' > "$R/net/rcc/usr/bin/sha1sum"; chmod +x "$R/net/rcc/usr/bin/sha1sum"
    for c in mount on sloginfo df; do
        printf '#!/bin/sh\necho "%s $*" >> "%s/calls.log"\n' "$c" "$T" > "$R/bin/$c"; chmod +x "$R/bin/$c"
    done
    cat > "$R/bin/pidin" <<EOF
#!/bin/sh
if [ -f "$T/TRACER_RUNNING" ]; then B=" -Dlsd.bundles=/mnt/app/eso/hmi/lsd/bundles_dsitracer_enabled.properties"; else B=; fi
echo " 1 /ifs/jre/bin/j9\$B -Xbootclasspath::/ifs/lsd.jxe -jxe:/ifs/lsd.jxe"
EOF
    cat > "$R/bin/netstat" <<EOF
#!/bin/sh
if [ -f "$T/TRACER_RUNNING" ]; then echo "tcp        0      0  *.1798                 *.*                    LISTEN"; fi
echo "tcp        0      0  *.6000                 *.*                    LISTEN"
EOF
    chmod +x "$R/bin/pidin" "$R/bin/netstat"
    rm -f "$T/TRACER_RUNNING"
    mkdir -p "$CARD"; cp -r "$BUILD" "$CARD/mod"
}
set_action() { printf '%s\n' "$1" > "$CARD/mod/zoom/ACTION"; }
RC=0
run() { PATH="$T/shim:$PATH" ZOOM_TEST_ROOT="$R" "$SUT_SHELL" "$CARD/mod/command.sh" > "$T/out.txt" 2>&1; RC=$?; }
out() { grep -q -- "$1" "$T/out.txt"; }
snap() { (cd "$R" && find . -type f ! -path './bin/*' ! -path './tmp/*' -print0 | sort -z | xargs -0 sha256sum); }
ndiff() { diff <(echo "$1") <(echo "$2") | grep -c '^[<>]'; }
reboots() { [ -f "$T/calls.log" ] || { echo 0; return; }; grep -c 'on -f rcc /usr/apps/mib2_ioc_flash reboot' "$T/calls.log"; }
TCZ=$BUILD/zoom/payload/traceConfig.properties.zoom
TCS=$BUILD/zoom/payload/traceConfig.properties.stock
TCZ1=$BUILD/zoom/payload/traceConfig.properties.zoom-v1
tc_is() { cmp -s "$R/$L/traceConfig.properties" "$1"; }
mark_ours() { [ -f "$R/$L/dsitracer_activated" ] && [ ! -s "$R/$L/dsitracer_activated" ]; }
no_mark() { [ ! -e "$R/$L/dsitracer_activated" ]; }
no_tmp() { [ ! -e "$R/$L/traceConfig.properties.new" ] && [ ! -e "$R/$L/dsitracer_activated.new" ]; }
showfail() { [ $FAIL -gt $1 ] && sed 's/^/        | /' "$T/out.txt" | tail -25; }

# boot_args: run a copy of the unit's lsd.sh (paths moved into the fake root);
# print the -D lsd.bundles option and the -Xbootclasspath it would hand to j9.
boot_args() {
    S=$T/lsd-sim.sh
    { echo 'info() { :; }'; cat "$R/$L/lsd.sh"; } \
      | sed -e "s|^export MOUNT_DIR=.*|export MOUNT_DIR=$R|" \
            -e "s|^export MOUNT_APP_DIR=.*|export MOUNT_APP_DIR=$R/mnt/app|" > "$S"
    printf '#!/bin/sh\nfor a in "$@"; do case $a in -Xbootclasspath:*|-Dlsd.bundles=*) echo "$a" ;; esac; done > "%s/j9args.txt"\n' "$T" > "$R/bin/on"
    chmod +x "$R/bin/on"; : > "$T/j9args.txt"
    ( cd "$T" && PATH="$R/bin:$PATH" RUN_MODE=normal bash "$S" > "$T/lsd-sim.out" 2>&1; wait ); sleep 1
    cat "$T/j9args.txt"
    printf '#!/bin/sh\necho "on $*" >> "%s/calls.log"\n' "$T" > "$R/bin/on"; chmod +x "$R/bin/on"
}
cp_of() { echo "$1" | grep '^-Xbootclasspath:' | sed 's/^-Xbootclasspath://'; }
pos() { echo "$1" | tr ':' '\n' | grep -n -- "$2" | head -1 | cut -d: -f1; }

echo "== static checks"
for f in zoom/zoom.sh zoom/collect.sh command.sh; do
    check "no CR in $f" '[ "$(tr -cd "\r" < "$BUILD/$f" | wc -c)" -eq 0 ]'
    check "dash -n $f" 'dash -n "$BUILD/$f"'
done
check "card RUN is zoom, ACTION install" '[ "$(cat "$BUILD/RUN")" = zoom ] && [ "$(cat "$BUILD/zoom/ACTION")" = install ]'
check "payload stock config = the car's file" 'cmp -s "$TCS" "$Z/mnt__app__eso__hmi__lsd__traceConfig.properties"'
check "text diff: exactly 4 lines changed" '[ "$(diff "$TCS" "$TCZ" | grep -c "^>")" -eq 4 ] && [ "$(diff "$TCS" "$TCZ" | grep -c "^<")" -eq 4 ]'
check "v1 payload = the config installed on the car (sha1 1b12005f)" '[ "$(sha1sum "$TCZ1" | cut -d" " -f1)" = 1b12005fd18d8e4479ea3a7256e9cab7a8ee57db ]'
check "v2 = v1 + only the zoom-engine line" '[ "$(diff "$TCZ1" "$TCZ" | grep -c "^[<>]")" -eq 2 ] && diff "$TCZ1" "$TCZ" | grep -qx "> org.dsi.ifc.map.DSIMapViewerZoomEngine=full"'
mkdir -p "$T/java" && "$JAVAC" -d "$(winpath "$T/java")" "$(winpath "$W/tests/PropDiff.java")" 2>/dev/null
PD=$("$JAVA" -cp "$(winpath "$T/java")" PropDiff "$(winpath "$TCS")" "$(winpath "$TCZ")" | tr -d '\r')
echo "$PD" | sed 's/^/        java.util.Properties: /'
check "Properties: exactly 4 settings differ" '[ "$(echo "$PD" | grep -c .)" -eq 4 ]'
check "Properties: DSIMapViewerZoomEngine traced in full" 'echo "$PD" | grep -qx "org.dsi.ifc.map.DSIMapViewerZoomEngine : null -> full"'
check "buffered appender (bluepirat, port 20991) not used" '! grep -q "^use.appender=.*bluepirat" "$TCZ"'
check "Properties: use.appender client -> telnet" 'echo "$PD" | grep -qx "use.appender : client -> telnet"'
check "Properties: ctrl extension switched off" 'echo "$PD" | grep -qx "activate.extension : ctrl -> null"'
check "Properties: DSIKeyPanel traced in full" 'echo "$PD" | grep -qx "org.dsi.ifc.keypanel.DSIKeyPanel : null -> full"'
check "client appender (port 1800) not used" '! grep -q "^use.appender=.*client" "$TCZ"'
check "key-injection emulator stays off" '! grep -q "^activate.extension" "$TCZ"'

echo "== Z1 install (dual navigation already installed)"
make_env; set_action install
BEFORE=$(snap); BOOT_BEFORE=$(boot_args); run; AFTER=$(snap); BOOT_AFTER=$(boot_args)
check "exit 0" '[ $RC -eq 0 ]'; showfail 0
check "INSTALL COMPLETE" 'out "INSTALL COMPLETE."'
check "tracer config = zoom payload" 'tc_is "$TCZ"'
check "marker is an empty file" 'mark_ours'
check "stock config backed up" 'cmp -s "$R/mnt/app/root/zoom-backup/traceConfig.properties.stock" "$TCS"'
check "no temporary files left" 'no_tmp'
check "exactly 3 unit files differ (config, marker, backup)" '[ "$(ndiff "$BEFORE" "$AFTER")" -eq 4 ]'
check "lsd.sh, DSITracer.jar, hook, dual-nav jar untouched" 'cmp -s "$R/$L/lsd.sh" "$N/mnt__app__eso__hmi__lsd__lsd.sh" && cmp -s "$R/$L/DSITracer.jar" "$Z/mnt__app__eso__hmi__lsd__DSITracer.jar" && cmp -s "$R/mnt/app/eso/lib/libmibr_carplay111.so" "$W/inputs/libaltscreen111-v11.so" && cmp -s "$R/$L/jars/NavActiveIgnore.jar" "$W/inputs/navignore/navignore_audi.jar"'
check "one reboot; /mnt/app rw then ro" '[ "$(reboots)" -eq 1 ] && grep -q "^mount -uw $R/mnt/app" "$T/calls.log" && grep -q "^mount -ur $R/mnt/app" "$T/calls.log"'
check "marker written after the config" '[ "$(grep -n "tracer config switched" "$T/out.txt" | cut -d: -f1)" -lt "$(grep -n "tracer switched on" "$T/out.txt" | cut -d: -f1)" ]'
CPB=$(cp_of "$BOOT_BEFORE"); CPA=$(cp_of "$BOOT_AFTER")
check "boot sim before: stock bundles, no DSITracer" '! echo "$BOOT_BEFORE" | grep -q "lsd.bundles" && ! echo "$CPB" | grep -q DSITracer.jar'
check "boot sim after: HMI uses the tracer bundle list" 'echo "$BOOT_AFTER" | grep -qx -- "-Dlsd.bundles=$R/$L/bundles_dsitracer_enabled.properties"'
check "boot sim after: DSITracer.jar on the class path" 'echo "$CPA" | grep -q "$R/$L/DSITracer.jar"'
check "boot sim after: dual-nav jar still before lsd.jxe" '[ "$(pos "$CPA" NavActiveIgnore.jar)" -lt "$(pos "$CPA" ifs/lsd.jxe)" ]'
check "boot sim after: lsd.jxe still last" 'case $CPA in *:$R/ifs/lsd.jxe) true ;; *) false ;; esac'
check "boot sim: only DSITracer.jar added to the class path" '[ "$(echo "$CPA" | tr ":" "\n" | grep -v DSITracer.jar | sort)" = "$(echo "$CPB" | tr ":" "\n" | sort)" ]'
check "the installing run does not switch the fps test on" '[ ! -e "$R/tmp/mibr-alt111-audi.featv" ] && ! out "FPS TEST ON"'

echo "== Z2 run again: already installed -> fps test on (RAM only) + logs"
BEFORE=$(snap); : > "$T/calls.log"; touch "$T/TRACER_RUNNING"
cat > "$R/tmp/altscreen111.log" <<'EOF'
20.1 [altscreen111] r52 wheel: connected to tracer stream on 127.0.0.1:1798
30.2 [altscreen111] r52 wheel: step up -> zoomDirection=0
31.4 [altscreen111] r52 wheel: step down -> zoomDirection=1
32.0 [altscreen111] r50 features override=2
40.1 [altscreen111] r55 zone: setZoomArea Rect=490:49:460:300
40.1 [altscreen111] r56 layout -> slot 1 (Rect width 460) viewAreaIndex=2 intent rc=0
41.0 [altscreen111] NATIVE-B rx 150 frames in 5000 ms = 30 fps; 440 KB
EOF
run; AFTER=$(snap)
check "exit 0, already installed" '[ $RC -eq 0 ] && out "Already installed and verified"'
check "unit files unchanged, no reboot, no remount" '[ "$BEFORE" = "$AFTER" ] && [ "$(reboots)" -eq 0 ] && ! grep -q "^mount -uw $R/mnt/app" "$T/calls.log"'
check "fps test switch written in /tmp with 2" '[ "$(cat "$R/tmp/mibr-alt111-audi.featv")" = 2 ] && out "FPS TEST ON"'
check "tells to plug the phone in after the run" 'out "Plug the phone in now"'
check "logs report the fps test on" 'out "fps test (features=2): on for this power cycle"'
check "reports HMI running with tracer, port open" 'out "HMI running with tracer: yes" && out "tracer port 1798:      open"'
check "reports hook connected and 2 zoom steps" 'out "hook connected to tracer: 1 time(s)" && out "wheel zoom steps:      2"'
check "reports layout announcement and switch" 'out "layout announcements:  1" && out "layout switches:       1" && out "last switch: slot 1 (Rect width 460)"'
check "reports the features=2 session and fps" 'out "sessions with features=2: 1" && out "30 fps"'

echo "== Z2b without FPSTEST on the card the switch is not written"
make_env; set_action install; run; rm "$CARD/mod/zoom/FPSTEST"; run
check "no switch, no FPS TEST ON, logs say off" '[ ! -e "$R/tmp/mibr-alt111-audi.featv" ] && ! out "FPS TEST ON" && out "fps test (features=2): off"'

echo "== Zu1 upgrade from the v1 now on the car (config v1, marker on, backup)"
make_env; set_action install
cp "$TCZ1" "$R/$L/traceConfig.properties"; : > "$R/$L/dsitracer_activated"
mkdir -p "$R/mnt/app/root/zoom-backup"; cp "$TCS" "$R/mnt/app/root/zoom-backup/traceConfig.properties.stock"
BEFORE=$(snap); run; AFTER=$(snap); F0=$FAIL
check "exit 0, upgrades" '[ $RC -eq 0 ] && out "zoom v1 found - upgrading the tracer config to v2" && out "INSTALL COMPLETE."'
check "config is now v2, marker still ours, no temp" 'tc_is "$TCZ" && mark_ours && no_tmp'
check "only the config file changed" '[ "$(ndiff "$BEFORE" "$AFTER")" -eq 2 ] && diff <(echo "$BEFORE") <(echo "$AFTER") | grep -q "traceConfig.properties$"'
check "says the marker was already in place" 'out "tracer marker already in place"'
check "one reboot, no fps test on the installing run" '[ "$(reboots)" -eq 1 ] && [ ! -e "$R/tmp/mibr-alt111-audi.featv" ]'; showfail $F0

echo "== Zu2 upgrade from v1 config with the marker off (half state)"
make_env; set_action install; cp "$TCZ1" "$R/$L/traceConfig.properties"; run
check "config v2 and marker on" '[ $RC -eq 0 ] && tc_is "$TCZ" && mark_ours'

echo "== Zu3 uninstall straight from v1"
make_env; STOCK=$(snap); set_action uninstall
cp "$TCZ1" "$R/$L/traceConfig.properties"; : > "$R/$L/dsitracer_activated"; : > "$T/calls.log"; run
check "back to the stock config, marker gone, one reboot" '[ $RC -eq 0 ] && tc_is "$TCS" && no_mark && [ "$(reboots)" -eq 1 ]'

echo "== Zu4 an upgrade that fails to write keeps v1 working and says restart is fine"
make_env; set_action install
cp "$TCZ1" "$R/$L/traceConfig.properties"; : > "$R/$L/dsitracer_activated"
printf '#!/bin/sh\ncase "$2" in *traceConfig.properties.new) exit 1 ;; esac\nexec /usr/bin/cp "$@"\n' > "$R/bin/cp"; chmod +x "$R/bin/cp"
run
check "exit != 0, still v1 + marker, honest message, no reboot" '[ $RC -ne 0 ] && tc_is "$TCZ1" && mark_ours && out "restarting is fine" && [ "$(reboots)" -eq 0 ]'
rm "$R/bin/cp"

echo "== Z3 uninstall: tracer off first, stock config back"
make_env; STOCK=$(snap); set_action install; run
set_action uninstall; : > "$T/calls.log"; run; AFTER=$(snap)
check "exit 0, UNINSTALL COMPLETE" '[ $RC -eq 0 ] && out "UNINSTALL COMPLETE."'; showfail 0
check "marker gone, stock config back" 'no_mark && tc_is "$TCS" && no_tmp'
check "unit = stock + the kept backup only" '[ "$(ndiff "$STOCK" "$AFTER")" -eq 1 ] && diff <(echo "$STOCK") <(echo "$AFTER") | grep -q "^> .*zoom-backup/traceConfig.properties.stock$"'
check "marker removed before the config was restored" '[ "$(grep -n "tracer switched off" "$T/out.txt" | cut -d: -f1)" -lt "$(grep -n "stock tracer config restored" "$T/out.txt" | cut -d: -f1)" ]'
check "one reboot" '[ "$(reboots)" -eq 1 ]'
check "boot sim: tracer no longer loaded" '! boot_args | grep -q "lsd.bundles\|DSITracer.jar"'

echo "== Z4 uninstall when not installed"
make_env; set_action uninstall; BEFORE=$(snap); run; AFTER=$(snap)
check "exit 0, nothing changed, no reboot" '[ $RC -eq 0 ] && [ "$BEFORE" = "$AFTER" ] && [ "$(reboots)" -eq 0 ] && out "No reboot needed."'

refuse() {   # refuse <title> <text expected on screen>
    WHY=$2
    check "$1: exit != 0" '[ $RC -ne 0 ]'
    check "$1: says why" 'out "$WHY"'
    check "$1: nothing changed, no reboot, no remount" 'out "Nothing on the unit was changed." && [ "$BEFORE" = "$AFTER" ] && [ "$(reboots)" -eq 0 ] && ! grep -q "^mount -uw $R/mnt/app" "$T/calls.log"'
}
r_case() {   # r_case <title> <text> <setup command>
    make_env; set_action install; eval "$3"; BEFORE=$(snap); run; AFTER=$(snap); refuse "$1" "$2"
}
echo "== Z5 refusals"
r_case "other train"            "is not MHI2_ER_AUG22_P3241"     'echo MHI2_ER_AUG22_P4000 > "$R/net/rcc/mnt/efs-persist/SWDL/CachedTrain.txt"'
r_case "lsd.sh changed"         "lsd.sh is not the stock file"   'echo "# x" >> "$R/$L/lsd.sh"'
r_case "other DSITracer.jar"    "DSITracer.jar is not the checked file" 'printf X >> "$R/$L/DSITracer.jar"'
r_case "other bundle list"      "bundles_dsitracer_enabled.properties is not the checked file" 'echo x >> "$R/$L/bundles_dsitracer_enabled.properties"'
r_case "special settings file"  "dsiTraceSettings.properties exists" 'echo x > "$R/mnt/ota/dsiTraceSettings.properties"'
r_case "developer mode"         "developer mode is on"           ': > "$R/$L/development_activated"'
r_case "hook missing"           "hook v1.1 is not installed"     'rm "$R/mnt/app/eso/lib/libmibr_carplay111.so"'
r_case "old hook (r60)"         "hook v1.1 is not installed"     'cp "$W/inputs/libaltscreen111.so" "$R/mnt/app/eso/lib/libmibr_carplay111.so"'
r_case "HMI image differs"      "is not the HMI image"           'printf X | dd of="$R/ifs/lsd.jxe" bs=1 seek=40000000 conv=notrunc 2>/dev/null'
cp "$N/ifs__lsd.jxe" "$R/ifs/lsd.jxe"; chmod u+w "$R/ifs/lsd.jxe"
r_case "unknown tracer config"  "is not a state this installer knows" 'echo "# x" >> "$R/$L/traceConfig.properties"'
r_case "someone else's tracer"  "is not a state this installer knows" ': > "$R/$L/dsitracer_activated"'
r_case "zoom payload damaged"   "traceConfig.properties.zoom is damaged" 'printf X >> "$CARD/mod/zoom/payload/traceConfig.properties.zoom"'
r_case "stock payload damaged"  "sha1 self-test failed"          'printf X >> "$CARD/mod/zoom/payload/traceConfig.properties.stock"'
r_case "EXPECTED missing"       "EXPECTED missing"               'rm "$CARD/mod/zoom/EXPECTED"'
r_case "unknown backup present" "an unknown file is already at"  'mkdir -p "$R/mnt/app/root/zoom-backup"; echo x > "$R/mnt/app/root/zoom-backup/traceConfig.properties.stock"'
r_case "no sha1 tool"           "sha1 self-test failed"          'rm "$R/net/rcc/usr/bin/sha1sum"'
make_env; set_action install; mkdir "$R/$L/.zoom_write_test"; BEFORE=$(snap); run; AFTER=$(snap)
check "/mnt/app not writable: refused, says why" '[ $RC -ne 0 ] && out "could not be made writable" && out "Nothing on the unit was changed."'
check "/mnt/app not writable: unit unchanged, no reboot" '[ "$BEFORE" = "$AFTER" ] && [ "$(reboots)" -eq 0 ]'

echo "== Z6 failure: writing the new config fails -> tracer stays off"
make_env; set_action install
printf '#!/bin/sh\ncase "$2" in *traceConfig.properties.new) exit 1 ;; esac\nexec /usr/bin/cp "$@"\n' > "$R/bin/cp"; chmod +x "$R/bin/cp"
run; F0=$FAIL
check "exit != 0, says tracer OFF" '[ $RC -ne 0 ] && out "The tracer is OFF: the HMI starts as stock."'
check "config still stock, no marker, no temp, no reboot" 'tc_is "$TCS" && no_mark && no_tmp && [ "$(reboots)" -eq 0 ]'; showfail $F0
rm "$R/bin/cp"; set_action uninstall; run
check "uninstall afterwards is clean" '[ $RC -eq 0 ] && no_mark && tc_is "$TCS"'

echo "== Z6b failure: the config copy on the unit is corrupt -> never renamed, tracer off"
make_env; set_action install
printf '#!/bin/sh
case "$2" in *traceConfig.properties.new) head -c 100 "$1" > "$2"; exit 0 ;; esac
exec /usr/bin/cp "$@"
' > "$R/bin/cp"; chmod +x "$R/bin/cp"
run; F0=$FAIL
check "exit != 0, says tracer OFF" '[ $RC -ne 0 ] && out "could not write the new tracer config" && out "The tracer is OFF"'
check "config still stock, no marker, no temp, no reboot" 'tc_is "$TCS" && no_mark && no_tmp && [ "$(reboots)" -eq 0 ]'; showfail $F0

echo "== Z7 failure: the marker cannot be moved into place"
make_env; set_action install
printf '#!/bin/sh\ncase "$3" in *dsitracer_activated) exit 1 ;; esac\nexec /usr/bin/mv "$@"\n' > "$R/bin/mv"; chmod +x "$R/bin/mv"
run; F0=$FAIL
check "exit != 0, says tracer OFF" '[ $RC -ne 0 ] && out "The tracer is OFF"'
check "no marker, no temp marker, no reboot" 'no_mark && no_tmp && [ "$(reboots)" -eq 0 ]'; showfail $F0
rm "$R/bin/mv"; set_action install; run
check "install again completes from the half state (config ours, marker off)" '[ $RC -eq 0 ] && out "config already switched" && mark_ours && tc_is "$TCZ"'

echo "== Z8 a non-empty marker is not ours: uninstall leaves everything"
make_env; set_action install; run; echo "someone" > "$R/$L/dsitracer_activated"
set_action uninstall; BEFORE=$(snap); : > "$T/calls.log"; run; AFTER=$(snap)
check "left in place, nothing changed, no reboot" '[ $RC -eq 0 ] && out "marker left in place (not ours)" && [ "$BEFORE" = "$AFTER" ] && [ "$(reboots)" -eq 0 ]'

echo "== Z9 logs before any install"
make_env; set_action logs; BEFORE=$(snap); run; AFTER=$(snap)
check "exit 0, read-only, reports off/stock" '[ $RC -eq 0 ] && [ "$BEFORE" = "$AFTER" ] && out "tracer marker:         off" && out "tracer config:         stock" && out "HMI running with tracer: no" && out "tracer port 1798:      not open"'

echo "== Z10 CRLF in RUN and ACTION"
make_env; printf 'zoom\r\n' > "$CARD/mod/RUN"; printf 'install\r\n' > "$CARD/mod/zoom/ACTION"; run
check "still installs" '[ $RC -eq 0 ] && mark_ours && tc_is "$TCZ"'

park_jxe
echo
echo "RESULT: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
