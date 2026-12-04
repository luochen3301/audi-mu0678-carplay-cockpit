# How the installers protect the unit

The head unit runs QNX 6.5; its `/bin/sh` is pdksh with no `printf`, `find`, `dirname` or `cmp`, so the scripts use only
plain POSIX shell, `cp`, `mv`, `chmod`, `mount`, `grep` and the unit's `sha1sum`.

## Rules every installer follows

1. **Check everything before writing anything.** Firmware train (`CachedTrain.txt`), SHA-1 of every OEM file the change
   depends on, SHA-1 of every payload file on the card, and whatever already sits at each target path. Any mismatch stops
   the run with `!! STOPPED. Nothing on the unit was changed.`
2. **A self-tested hash tool.** The first `sha1sum` that reproduces a known hash of a file on the card is used; if none
   does, install and uninstall refuse to run.
3. **Copy → verify → rename → verify.** Each file is written as a temporary file, hashed, renamed into place on the same
   filesystem, and hashed again. A failed step removes the temporary file.
4. **The switch comes last, and goes first.** The CarPlay map installer rewrites `smartphone_integrator.json` (the only
   thing that makes the hook load) as its very last step; uninstall restores it first. The dual-navigation jar is copied
   to `lsd/` and only renamed into `lsd/jars/` (the folder the HMI loads) after it verified, so a half-written jar is never
   picked up. The zoom installer writes the tracer config first and the `dsitracer_activated` marker last; uninstall
   removes the marker first, then restores the stock config.
5. **Honest stop messages.** If a run stops after writing, the message says exactly what is now in place.
6. **Known older versions only.** An upgrade replaces a file only if its hash is listed in `UPGRADE`; anything unknown at a
   target path stops the install, and uninstall leaves unknown files where they are.
7. **Logs on the card.** Every run writes `log.txt` plus read-only status output to `<card>/<package>_logs/NNN-<action>/`.
8. **Collectors are read-only.** They never remount `/mnt/app` or `/mnt/system` writable and only write to the SD card.

## Tests (`tests/`)

| Suite | What it does |
|---|---|
| `run_tests.sh` | CarPlay map installer on a simulated unit built from the collected files: 25 scenarios (install, repeat, v1 → v1.1 upgrade, uninstall, refusals, mid-way failures, unknown files) |
| `test_r25_script.sh <hook> <dir>` | Extracts the autostart script embedded in a hook binary and runs it against recorder stubs (shows the v1.1 behaviour change) |
| `test_navignore.sh` | Dual-navigation installer with the real `lsd.sh`/`lsd.jxe`: 21 scenarios / 112 checks, including running the stock `lsd.sh` to show the jar lands on the boot class path right before `lsd.jxe` and nothing else changes |
| `test_zoom.sh` | Zoom installer with the real `lsd.sh`, `lsd.jxe`, `DSITracer.jar`, bundle list and tracer config: 122 checks — install, v1 → v2 upgrade (only the config changes), uninstall from v1 and v2 (marker removed before the config is restored), refusals (train, `lsd.sh`, `lsd.jxe`, `DSITracer.jar`, bundle list, hook version, `/mnt/ota/dsiTraceSettings.properties`, developer mode, unknown config or marker), mid-way failures, the RAM-only `features=2` test switch, `java.util.Properties` comparison of the configs, and running the stock `lsd.sh` to show the tracer is loaded while `NavActiveIgnore.jar` stays before `lsd.jxe` |
| `test_class_check.sh` | Proves `tools/jxe/check_override.py` rejects incompatible classes (missing/renamed members, changed signatures, static-ness, narrowed access, wrong superclass, unresolvable references) and that `tools/jxe/check_refs.py` catches unresolvable references |
| `test_diag.sh` | The read-only diagnostics package and its RAM-only A/B switch |
| `test_navignore_collect.sh`, `test_zoom_collect.sh` | Dispatcher (`mod/command.sh`) and the read-only collectors |

Suites run the scripts under `dash` and `bash`. Mutation runs (removing each safety check in turn: 11 for the
dual-navigation installer, 23 for the zoom installer) were used to make sure the suites catch every removed check.

## Network exposure (DSITracer, zoom)

The zoom configuration enables only the telnet appender (port 1798, read-only trace lines) and switches off the stock
`ctrl` extension (port 1797, which can read, write and delete files). The client appender (1800) and the buffered appender
(20991) stay off. The unit's packet filter (`/etc/pf.conf`) passes 1798 on loopback and the internal MMX↔RCC link and drops
it on the CarPlay USB link, mobile data and the debug Ethernet `en0`. On WLAN only traffic to the hotspot address is
blocked; a client already on the car's WLAN that addresses the MMX's internal IP may reach 1798 and read key events.
