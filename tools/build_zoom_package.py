#!/usr/bin/env python3
"""Assemble the SD-card files for the steering-wheel zoom step (HMI DSI tracer).

usage: python build_zoom_package.py --tracer-jar J --bundles-on B --traceconfig T
         --lsdsh S --jxe X --hook H --navignore-jar N --src-sd DIR --out DIR [--action install]

Every input is checked against the SHA-256 pinned below. Before anything is
written:
  - every class of DSITracer.jar is link-checked against this unit's lsd.jxe
    (tools/jxe/check_refs.py): all references must resolve and no class may
    replace an HMI class;
  - DSITracer.jar must share no class with the dual-navigation jar (it comes
    first on the boot class path and would hide it);
  - the new tracer config is made from the stock one by exactly three line
    edits, each of which must match exactly one whole line.
Output: <out>/mod/{command.sh,RUN,zoom/...} and <out>/SHA256SUMS.
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

PINS = {
    # stock files of MHI2_ER_AUG22_P3241 / MU0678, collected read-only (zoom_collect/001, 2026-11-16)
    "tracer_jar": "570e51da6ecbd166de909beeefa2c722a27d9605fec7f73c08cc5762230636b1",
    "bundles_on": "b3936aab85c2dcc42a59bcd4cb5fc73bdb0d4492d4ea73371fc4c625dccecc10",
    "traceconfig": "6782b9a7f7ad2ac4667ee6651f7af5794629a0ae3ed163f4ac6d5edab801c7b7",
    # navignore_collect/001 (2026-11-11)
    "lsdsh": "a21649b32c615366fe36a193fb9a9d82637f8deb346a853c0cefd9fdcec32f2d",
    "jxe": "12c4102c11a051732e142000d0a2a84dc1c908b82d2ea87f96d3236ec1426151",
    # altscreen hook v1.1 (r60 + 3 bytes), installed on the unit 2026-11-11
    "hook": "282d8722916785d3375b54327b60c7be179e5671800f704999384b0368b155f7",
    # M.I.B. 3.6.0 navignore_audi.jar, installed as NavActiveIgnore.jar
    "navignore_jar": "c962834de249459209f7c1aa4210f6b4179e563bad84e39e1312e4848278fd46",
}
TRAIN = "MHI2_ER_AUG22_P3241"
EDITS_V1 = [   # (stock line, new line) - zoom v1, installed on the MU0678 test unit 2026-11-16
    (b"use.appender=client", b"use.appender=telnet"),
    (b"activate.extension=ctrl", b"#activate.extension=ctrl"),
    (b"#org.dsi.ifc.keypanel.DSIKeyPanel=full", b"org.dsi.ifc.keypanel.DSIKeyPanel=full"),
]
# v2 adds the cluster map's zoom-area service: setZoomArea tells the hook the dial layout
EDITS = EDITS_V1 + [
    (b"#org.dsi.ifc.map.DSIMapViewerZoomEngine=full", b"org.dsi.ifc.map.DSIMapViewerZoomEngine=full"),
]
TC_V1_SHA1 = "1b12005fd18d8e4479ea3a7256e9cab7a8ee57db"   # the v1 config on the MU0678 test unit
HERE = os.path.dirname(os.path.abspath(__file__))


def sha256(p):
    return hashlib.sha256(open(p, "rb").read()).hexdigest()


def sha1b(b):
    return hashlib.sha1(b).hexdigest()


def sha1(p):
    return sha1b(open(p, "rb").read())


def write_text(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", newline="\n", encoding="ascii") as f:
        f.write(text)


def patch_config(stock, edits):
    if b"\r" in stock:
        sys.exit("REFUSING: stock traceConfig has CR line endings (unexpected)")
    lines = stock.split(b"\n")
    for old, new in edits:
        idx = [i for i, l in enumerate(lines) if l == old]
        if len(idx) != 1:
            sys.exit(f"REFUSING: line {old!r} found {len(idx)} times (need exactly 1)")
        lines[idx[0]] = new
    out = b"\n".join(lines)
    changed = sum(1 for a, b in zip(stock.split(b"\n"), out.split(b"\n")) if a != b)
    if changed != len(edits) or len(out.split(b"\n")) != len(lines):
        sys.exit("REFUSING: patched config differs in more than the planned lines")
    return out


def classes_of(jar):
    with zipfile.ZipFile(jar) as z:
        return {n[:-6] for n in z.namelist() if n.endswith(".class")}


def main():
    ap = argparse.ArgumentParser()
    for k in ("tracer_jar", "bundles_on", "traceconfig", "lsdsh", "jxe", "hook", "navignore_jar", "src_sd", "out"):
        ap.add_argument("--" + k.replace("_", "-"), dest=k, required=True)
    ap.add_argument("--action", default="install", choices=["install", "uninstall", "logs"])
    a = ap.parse_args()

    for k in PINS:
        got = sha256(getattr(a, k))
        if got != PINS[k]:
            sys.exit(f"REFUSING: {k} sha256 {got} != pinned {PINS[k]}")
        print(f"pin ok  {k:<13} {got[:16]}...")

    overlap = classes_of(a.tracer_jar) & classes_of(a.navignore_jar)
    if overlap:
        sys.exit(f"REFUSING: DSITracer.jar would hide dual-navigation classes: {sorted(overlap)}")
    print("DSITracer.jar shares no class with the dual-navigation jar")

    with tempfile.TemporaryDirectory() as td:
        with zipfile.ZipFile(a.jxe) as z:
            z.extract("rom.classes", td)
        cls = os.path.join(td, "classes")
        with zipfile.ZipFile(a.tracer_jar) as z:
            for n in z.namelist():
                if n.endswith(".class"):
                    z.extract(n, cls)
        r = subprocess.run([sys.executable, "-I", os.path.join(HERE, "jxe", "check_refs.py"),
                            os.path.join(td, "rom.classes"), cls], capture_output=True, text=True)
        report = r.stdout
    if r.returncode != 0 or "ALL RESOLVED" not in report or "classes also in HMI:    0 " not in report:
        print(report)
        sys.exit("REFUSING: DSITracer.jar does not link cleanly against this unit's HMI")
    print("link check: " + " / ".join(l.strip() for l in report.splitlines()[:3]))

    stock = open(a.traceconfig, "rb").read()
    zoomcfg = patch_config(stock, EDITS)
    v1cfg = patch_config(stock, EDITS_V1)
    if sha1b(v1cfg) != TC_V1_SHA1:
        sys.exit("REFUSING: rebuilt v1 config does not match the v1 config installed on the test unit")

    for name in ("command.sh", "zoom/zoom.sh", "zoom/collect.sh"):
        if b"\r" in open(os.path.join(a.src_sd, name), "rb").read():
            sys.exit(f"REFUSING: {name} has CR line endings")

    out_mod = os.path.join(a.out, "mod")
    if os.path.exists(a.out):
        shutil.rmtree(a.out)
    pkg = os.path.join(out_mod, "zoom")
    os.makedirs(os.path.join(pkg, "payload"))
    for name in ("command.sh", "zoom/zoom.sh", "zoom/collect.sh"):
        shutil.copyfile(os.path.join(a.src_sd, name), os.path.join(out_mod, name))
    shutil.copyfile(a.traceconfig, os.path.join(pkg, "payload", "traceConfig.properties.stock"))
    open(os.path.join(pkg, "payload", "traceConfig.properties.zoom"), "wb").write(zoomcfg)
    open(os.path.join(pkg, "payload", "traceConfig.properties.zoom-v1"), "wb").write(v1cfg)
    write_text(os.path.join(pkg, "FPSTEST"),
               "features=2 test. While this file is on the card, a run on a unit that already has\n"
               "zoom v2 writes /tmp/mibr-alt111-audi.featv (RAM only, gone at the next restart).\n")
    write_text(os.path.join(out_mod, "RUN"), "zoom\n")
    write_text(os.path.join(pkg, "ACTION"), a.action + "\n")
    write_text(os.path.join(pkg, "EXPECTED"),
               f"EXP_TRAIN {TRAIN}\n"
               f"EXP_LSDSH {sha1(a.lsdsh)}\n"
               f"EXP_JXE {sha1(a.jxe)}\n"
               f"EXP_TRACERJAR {sha1(a.tracer_jar)}\n"
               f"EXP_BUNDLES_ON {sha1(a.bundles_on)}\n"
               f"EXP_TC_STOCK {sha1b(stock)}\n"
               f"EXP_TC_ZOOM {sha1b(zoomcfg)}\n"
               f"EXP_TC_ZOOM_V1 {sha1b(v1cfg)}\n"
               f"EXP_HOOK {sha1(a.hook)}\n")
    write_text(os.path.join(pkg, "VERSION"),
               "zoom-mu0678-v2 (stock DSITracer: telnet appender, DSIKeyPanel=full, "
               "DSIMapViewerZoomEngine=full, ctrl off; features=2 test)\n")
    write_text(os.path.join(pkg, "LINK_CHECK.txt"), report)

    sums = []
    for d, _, files in os.walk(out_mod):
        for f in files:
            p = os.path.join(d, f)
            sums.append(f"{sha256(p)}  {os.path.relpath(p, a.out).replace(os.sep, '/')}")
    write_text(os.path.join(a.out, "SHA256SUMS"), "\n".join(sorted(sums, key=lambda s: s[66:])) + "\n")
    print(f"built {len(sums)} files into {out_mod} (action={a.action})")


if __name__ == "__main__":
    main()
