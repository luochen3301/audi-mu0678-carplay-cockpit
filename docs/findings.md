# Findings (MHI2_ER_AUG22_P3241 / MU0678)

All observations come from one car with firmware identical to upstream's test unit; log tag `build audi-mu0678-r23-rxstats`
(hook r60).

## 1. Black cockpit for the whole first session (fixed in v1.1)

**When:** the phone is connected for the first time in a boot *after* the car's navigation is ready (≈ 80 s after boot).
Unplugging and replugging fixed it.

**Why:** the r25 autostart script embedded in the hook takes a fast path when navigation is already ready
(`if [ $i -eq 0 ]`) and skips the UI re-acquire. `vc_render` is cold-started about 2 s after the stream begins, so the
phone's opening IDR is dropped; the hook's three `ForceKeyFrame` requests get no IDR (`no IDR after 3 requests; forwarding anyway`)
and nothing can be decoded for the rest of the session. On a replug `vc_render` is already listening (`IDR seen`).

**Fix (`tools/make_hook_v11.py`):** two strings in the hook's read-only data, 3 bytes:
`if [ $i -eq 0 ]` → `if [ $i -lt 0 ]` (the fast path is never taken, so this case also gets the author's single
re-acquire) and `else sleep 3` → `else sleep 5` (re-acquire after `vc_render` is up). Verified in the car: the same
"forwarding anyway" happens, then `gen2 explicit reacquire requested` 5 s later, an IDR-sized burst arrives and the map shows
about 9 s after plugging in. `tests/test_r25_script.sh` shows the old and new script behaviour side by side.

## 2. Frame rate drops to 14–21 fps (being tested)

29–30 fps parked without a route; 16–21 fps as soon as CarPlay route guidance starts (same before and after dual
navigation); and in the first wheel-zoom session 14–16 fps from the first zoom step on, even parked without a route.
Upstream's TRACE-012 says the phone caps stream 111 unless the alt display advertises `features=2` with a knob HID.
In the r60 source `libaltscreen111_gen2.c` calls `alt111_profile_mu1440(&g2_profile, 0)`, and `alt111_profile.c` sets
`features = hid_ready ? 2 : 0`, so `/info` always advertises `features=0` (log line `GEN2 /info ready: ... features=0`)
even though stage 7 (knob HID + `primaryInputDevice`) is applied.

The hook has a test override, `/tmp/mibr-alt111-audi.featv` (an integer), read at every `/info` (the string occurs once
in the binary). Zoom v2 writes `2` there when `mod/zoom/FPSTEST` is on the card and the unit already has v2; `/tmp` is
RAM, so the test is gone at the next restart. If it restores 30 fps, the permanent fix is a v1.2 hook that reads the
switch (and the last dial layout, see §7) from a persistent path.

## 3. Dual navigation (M.I.B. NavActiveIgnore) on this firmware

- The stock `lsd.sh` already contains `## Find and append jar files`: every `*.jar`/`*.zip` in `lsd/jars/` is put on
  `-Xbootclasspath` **before** `/ifs/lsd.jxe`. So on Audi, M.I.B. only copies the jar (its "Remove" button deletes it);
  `lsd.sh` needs no change. Confirmed on the car with `pidin ar`.
- The jar overrides two classes. Checked member by member against this unit's `lsd.jxe` (`tools/jxe/check_override.py`):
  same fields, methods, signatures, static-ness and access; every reference resolves; interface methods implemented.
  - `org.dsi.ifc.carplay.AppState`: only `getAppStateID()` and `getOwner()` differ — stock returns the field, the patch
    returns 0. The HMI's `IAppState` maps CarPlay app states to `PHONE=1, NAVIGATION=2, SPEECH=3`; with 0 the HMI never
    sees "navigation on device", so it does not switch the cockpit to the compass page (BAP `INFO_STATES = 6`).
    Side effect by design: `DSICarplay.responseUpdateMode(Resource[], AppState[])` echoes zeros. Siri and CarPlay calls
    use other interfaces (`CallState`, `TelephonyState`, `requestSIRIAction`, audio resources) and were tested fine.
  - `AndroidAuto2NavHandler`: only `updateNavFocus` differs (Android Auto only).
- After install: `NavActiveIgnore.jar` on the class path right before `lsd.jxe`; no Java exceptions in `sloginfo`; one
  continuous CarPlay session with 16 route state changes and 0 decode errors.

## 4. J9 ROM image notes (`/ifs/lsd.jxe`)

`lsd.jxe` is a ZIP; `rom.classes` (57.5 MB) is a J9 ROM image (`J99J`, version `0x06090906`, 29065 classes).
`tools/jxe/romimg.py` + `members.py` decode it (self-relative pointers; header `idTag, flagsAndVersion, romSize,
classCount, SRP jxe, SRP TOC, SRP firstClass, SRP aot, id[16]`; TOC = (SRP name, SRP class) pairs). ROM class offsets:
`+00 romSize, +08 className, +0c superclass, +10 modifiers, +14 interfaceCount, +18 interfaces, +1c methodCount,
+20 methods, +24 fieldCount, +28 fields`. Method header is 20 bytes and its **bytecode size is stored in 4-byte words**;
a static constant field is followed by its 4- or 8-byte value. With these rules all 29065 classes decode with exactly the
declared member counts and valid descriptors.

## 5. Steering-wheel zoom (working in the car)

The r60 hook already contains the reader: it connects to the HMI DSITracer telnet appender on `127.0.0.1:1798` and turns
`DSIKeyPanelListener#updateEncoder2 |int:4|int:40|±1` into `changeMapZoomLevel` (0 = in, 1 = out). The installer
(`src-sd/zoom/zoom.sh`) changes two things:

1. `lsd/traceConfig.properties`, by exact line edits from the stock file:
   `use.appender=client` → `telnet`; `activate.extension=ctrl` → commented out (see §6);
   `#org.dsi.ifc.keypanel.DSIKeyPanel=full` → uncommented; and (v2) `#org.dsi.ifc.map.DSIMapViewerZoomEngine=full` →
   uncommented. `java.util.Properties` sees exactly those settings differ.
2. The empty marker `lsd/dsitracer_activated`, written **last** and removed **first**. With it, the stock `lsd.sh` adds
   `DSITracer.jar` to the boot class path (before `jars/`) and starts the HMI with
   `-Dlsd.bundles=bundles_dsitracer_enabled.properties`. Nothing in `lsd.jxe` reads `traceConfig.properties`, so the
   marker is the only switch.

Result in the car: the HMI runs with the tracer bundle list, the class path is `DSITracer.jar … NavActiveIgnore.jar,
lsd.jxe` (dual navigation still effective), only `*.1798` listens (1797, 1800, 20991 closed), `HMI STARTUP FINISHED` at
44.3 s (44–47 s before), no Java exceptions in `sloginfo`, the hook connected at 42.5 s and 40 wheel steps all came back
`status=0`.

## 6. DSITracer checked against this firmware

- `DSITracer.jar` (1 161 684 bytes, built 2016-02-10 with the rest of the firmware): 558 classes, only in
  `de/audi/tghu/dsitrace` and `de/audi/tghu/emulator`. `tools/jxe/check_refs.py`: all 26 710 member references resolve
  against this unit's `lsd.jxe`; it replaces **no** HMI class and shares no class with `NavActiveIgnore.jar`.
- `bundles_dsitracer_enabled.properties` = the stock list + the uncommented `serviceDelegateConfigurator =
  de.audi.tghu.dsitrace.TraceConfigurator` + `DSITracer` first in `Bundle.Startup.Autostart`. The HMI's built-in
  `resources/bundles.properties` equals the on-disk `bundles.properties` apart from CRLF line ends.
- Behaviour from the bytecode: `TraceConfigurator` wraps only services that the config names; the trace proxy logs and
  then forwards the call (a tracing error is caught). Appenders sit behind `AsyncAppenderDelegate` with a 1024-event
  `BoundedFIFO` that **drops** when full, so an HMI thread never blocks on tracing. `TelnetAppender` drops events while no
  client is connected. `BufferedTelnetAppender` ("bluepirat", 20991) does **not** replay older events either.
- The stock config has `activate.extension=ctrl`: `ExternallyControlExtension` on port 1797 offers `FileGet`, `FilePut`,
  `FileDelete`, `MkDir`, `Mount`. Not needed for zoom, so the installer comments it out.
- If `/mnt/ota/dsiTraceSettings.properties` exists the tracer reads it **instead of** `traceConfig.properties`; the
  installer refuses in that case.
- Packet filter (`/etc/pf.conf`): the tracer's ports are reachable on loopback and the internal MMX↔RCC link. WLAN clients
  are blocked towards the hotspot address, but the ruleset has no catch-all, so a client already on the car's WLAN that
  addresses the MMX's internal IP may reach 1798 (read-only key events). CarPlay USB, mobile data and `en0` are blocked;
  `en0` passes only 1800 (client appender, not enabled here).

## 7. Dial layouts (View button) — zoom v2

The HMI calls `DSIMapViewerZoomEngine.setZoomArea` (instance 1 = cockpit) when the dial layout changes; the tracer writes
it as `{org.dsi.ifc.map.Rect:x:y:w:h}`, the format the hook's r55/r56 code parses: width ≤ 560 → slot 1 ("narrow", big
dials, 340×330 at x 550), ≤ 800 → slot 0 (small dials). Slot files were installed with the map package. Limits:

- The HMI announces the layout about 27.5 s after boot; on the test car CarPlay starts at ≈ 42 s, so the hook usually
  misses that announcement and starts on `/mnt/app/root/mibr-carplay111-startlayout` (persistent, read at hook start) or
  slot 0. Live View presses are followed.
- r60 remembers the last layout only in `/tmp/mibr-alt111-lastlayout` (lost at reboot). The string occurs twice in the
  binary (writer and reader); a persistent path is planned together with the `features=2` fix (§2).
