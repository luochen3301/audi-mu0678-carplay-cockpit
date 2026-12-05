# MHI2 AltScreen SD-card kit — CarPlay map in the Audi Virtual Cockpit (MU0678)

**English** | [中文说明](#中文说明)

SD-card installers for Audi MHI2 head units that put the **CarPlay map on the Virtual Cockpit**, using
[joeyQuery/MHI2-altScreen](https://github.com/joeyQuery/MHI2-altScreen). Everything runs from the
[M.I.B.](https://github.com/Mr-MIBonk/M.I.B._More-Incredible-Bash) green engineering menu — **no OBD tool, no network
cable, no SSH**. On top of the map, the kit adds dual navigation (the cockpit keeps the CarPlay map while a CarPlay route
is active), steering-wheel zoom, dial-layout following and a frame-rate test.

> [!WARNING]
> **Only for `MHI2_ER_AUG22_P3241` / MU0678.** Every installer checks the firmware train and the SHA-1 of each file it
> depends on **before writing anything**, and refuses otherwise. Changing a head unit is at your own risk; the worst case
> (the HMI no longer starts) needs a USB-Ethernet adapter or a dealer reflash to recover. Tested on **one car** (Audi A4
> B9) whose firmware is identical to upstream's test car. Not affiliated with Audi, Volkswagen, Harman, Apple or the
> M.I.B. team.

## Features and status

| Feature | Package | Status |
|---|---|---|
| CarPlay map on the Virtual Cockpit (upstream hook r60) | `altscreen` | ✅ working in the car |
| v1.1: black cockpit when the phone is first plugged in after the car's navigation is ready — fixed (3 bytes in the hook) | `altscreen` | ✅ verified in the car |
| Dual navigation: no compass page while a CarPlay route runs (M.I.B. NavActiveIgnore) | `navignore` | ✅ verified (Siri and CarPlay calls fine) |
| Steering-wheel zoom of the cockpit map (HMI DSITracer) | `zoom` | ✅ verified (40/40 zoom steps, HMI start-up time unchanged) |
| Dial-layout following: map moves between the big dials when you press **View** | `zoom` v2 | 🧪 built and simulation-tested; in-car test pending |
| Frame-rate fix (`features=2`): 14–21 fps while navigating/zooming → 30 fps? | `zoom` v2 (RAM-only test) | 🧪 test switch ready; in-car result pending |
| Diagnostics: log export + RAM-only A/B switch (e.g. wireless CarPlay adapter without picture) | `diag` | ✅ simulation-tested |

## What it changes on the unit

| Package | Change on the unit | Uninstall |
|---|---|---|
| `altscreen` (map) | Adds the hook, `vc_render`, 8 small config files, a backup of the stock config and an install record under `/mnt/app`; adds **8 lines** to the CarPlay environment in `smartphone_integrator.json` | Restores the stock config first, then removes the files |
| `navignore` (dual navigation) | Adds **one file**, `/mnt/app/eso/hmi/lsd/jars/NavActiveIgnore.jar`. `lsd.sh` is **not** changed (the stock script already loads every jar in `jars/`) | Deletes that file — or, in the car without a PC, M.I.B. → navigation → NavActiveIgnore → **Remove dual navigation** |
| `zoom` (wheel zoom, dial layouts) | Edits **4 lines** of `lsd/traceConfig.properties` (stock copy kept in `/mnt/app/root/zoom-backup/`) and adds the empty switch file `lsd/dsitracer_activated` | Removes the switch first, then restores the stock config |
| `diag`, `*-collect` | Nothing on flash. `diag` can put two marker files in `/tmp` (RAM, gone at the next restart) | — |

Shared rules: **check everything before writing**; every file goes to a temporary name, is verified, then renamed into
place; the switch that activates a change is written **last** and removed **first**; every run writes its log to the SD
card; a run that stops says exactly what is now on the unit. See [docs/safety.md](docs/safety.md).

## How it works

M.I.B.'s **Advanced Settings → Run individual script** runs `mod/command.sh` from the SD card. `command.sh` reads one word
from `mod/RUN` and hands over to that package; each package reads `install`, `uninstall` or `logs` from its own `ACTION`
file (an installed package given `install` only exports logs).

| `mod/RUN` | Runs | Changes the unit? |
|---|---|---|
| *(no file)* / `altscreen` | `mod/custom.sh` — CarPlay map installer | per `mod/altscreen/ACTION` |
| `navignore-collect`, `zoom-collect` | read-only collectors | no |
| `navignore` | dual-navigation installer | per `mod/navignore/ACTION` |
| `zoom` | wheel zoom + dial-layout installer (+ `FPSTEST`) | per `mod/zoom/ACTION` |
| `diag` | diagnostics | no flash writes |

Because the kit must not ship OEM files, each step starts with a **read-only collector** that copies the stock files the
build needs from *your* unit to the SD card. The build scripts on the PC pin every input by SHA-256 and stop on any
mismatch.

## Quick start

Full step-by-step guide (Chinese): **[docs/安装指南.md](docs/安装指南.md)**.

1. Install **M.I.B. V3.6.0** on a full-size SD card and activate the green engineering menu.
2. Run the read-only collector (`sd-collect/`) and copy the result to `car-data/` on your PC.
3. Fetch the upstream files and build the map package:

   ```bash
   bash tools/fetch_upstream.sh
   python tools/check_collect.py car-data/altscreen_collect/001
   python tools/make_hook_v11.py inputs/libaltscreen111.so inputs/libaltscreen111-v11.so
   python inputs/make_patched_carplay_json.py car-data/altscreen_collect/001/files/mnt__system__etc__eso__production__smartphone_integrator.json inputs/smartphone_integrator.json.patched
   python tools/build_install_package.py --hook inputs/libaltscreen111-v11.so --upgrade-from inputs/libaltscreen111.so \
       --vcrender inputs/vc_render --stock car-data/altscreen_collect/001/files/mnt__system__etc__eso__production__smartphone_integrator.json \
       --patched inputs/smartphone_integrator.json.patched --libairplay car-data/altscreen_collect/001/files/mnt__app__eso__lib__libairplay.so \
       --src-sd src-sd --out build/sd
   ```

4. Copy `build/sd/mod/` into the card's `mod/`, then in the car (ignition on, phone unplugged):
   green menu → **m.i.b → Advanced Settings → Run individual script**.
5. Dual navigation and zoom follow the same pattern (collect → build → copy → run):

   ```bash
   C=car-data/navignore_collect/001
   python tools/build_navignore_package.py --jar inputs/navignore/navignore_audi.jar \
       --lsdsh $C/files/mnt__app__eso__hmi__lsd__lsd.sh --jxe $C/files/ifs__lsd.jxe \
       --listing $C/cmd/ls_lsd.txt --src-sd src-sd --out build/sd-navignore

   Z=car-data/zoom_collect/001/files; N=car-data/navignore_collect/001/files
   python tools/build_zoom_package.py \
       --tracer-jar $Z/mnt__app__eso__hmi__lsd__DSITracer.jar \
       --bundles-on $Z/mnt__app__eso__hmi__lsd__bundles_dsitracer_enabled.properties \
       --traceconfig $Z/mnt__app__eso__hmi__lsd__traceConfig.properties \
       --lsdsh $N/mnt__app__eso__hmi__lsd__lsd.sh --jxe $N/ifs__lsd.jxe \
       --hook inputs/libaltscreen111-v11.so --navignore-jar inputs/navignore/navignore_audi.jar \
       --src-sd src-sd --out build/sd-zoom
   ```

   The dual-navigation build checks the jar's two classes **member by member** against your own `lsd.jxe`
   (`tools/jxe/check_override.py`); the zoom build **link-checks every reference** of `DSITracer.jar` against it
   (`tools/jxe/check_refs.py`) and makes sure it cannot hide the dual-navigation jar. Either build refuses on any mismatch.

## Testing

```bash
bash tests/run_all.sh
```

The suites run the real SD-card scripts (under `dash` and `bash`) against a simulated head-unit file system built from
your collected files: install, repeat, upgrade, uninstall, every refusal, copy/verify/rename failures half-way, and a
byte-for-byte check that uninstall restores the unit. The stock `lsd.sh` is executed in the simulation to show exactly
which jars the HMI would load. Mutation runs (removing each safety check in turn) confirmed the suites catch every
removed check. Suites that need files you have not collected are reported as **SKIP**, not as failures.

| Suite | Checks |
|---|---|
| `run_tests.sh` | CarPlay map installer, 25 scenarios / 122 checks |
| `test_navignore.sh` | dual-navigation installer, 112 checks |
| `test_zoom.sh` | wheel zoom / dial layout / fps test installer, 122 checks |
| `test_class_check.sh` | the class and link checkers reject what they must |
| `test_r25_script.sh`, `test_diag.sh`, `test_*_collect.sh` | hook autostart script, diagnostics, collectors and dispatcher |

## Repository layout

```
src-sd/           scripts that go on the SD card (command.sh dispatcher, custom.sh map installer,
                  navignore/, zoom/, diag/)
sd-collect/       step-1 read-only collector
tools/            build scripts (pinned SHA-256 inputs), make_hook_v11.py, fetch_upstream.sh,
                  jxe/ — J9 ROM image reader, class and link checkers for lsd.jxe
tests/            simulated-unit test suites (run_all.sh)
docs/             findings.md, safety.md, 安装指南.md (install guide, Chinese)
car-data/, inputs/, build/   git-ignored: your collected files, third-party inputs, build output
```

## Not included in this repository

- **Head-unit firmware files** (`lsd.jxe`, `lsd.sh`, `DSITracer.jar`, `libairplay.so`, stock configuration):
  Audi/Harman property — the collectors copy them from your own unit into the git-ignored `car-data/`.
- **Your unit's data**: M.I.B. backups (EEPROM, FEC, shadow) and logs that contain device identifiers.
- **Upstream binaries** (hook r60, `vc_render`): `tools/fetch_upstream.sh` downloads them at a pinned commit and checks
  their SHA-256.
- **M.I.B.'s `navignore_audi.jar`**: copy it from your own M.I.B. 3.6.0 card (`mod/java/`) into `inputs/navignore/`.

## Findings

[docs/findings.md](docs/findings.md): cause and fix of the black first session; why the frame rate drops (`features=0` in
r60); dual-navigation jar checked against this firmware; J9 ROM image (`lsd.jxe`) format notes; DSITracer behaviour from
its bytecode (async bounded queue, no replay, the file-access `ctrl` extension); dial-layout announcements and their
timing.

## Known limitations

- One firmware (`MHI2_ER_AUG22_P3241` / MU0678), one test car.
- The cockpit's own bottom bar (altitude / road name / scale) stays; upstream's attempt to hide it crashed navigation.
- Dual navigation: start the car's own route first and CarPlay second if you want both; the other way round the car stops
  CarPlay's route.
- Zoom: the wheel keeps its normal function, so scrolling a list on another cockpit page also zooms the map behind it.
- Dial layout: the HMI announces the layout ≈ 27 s after boot, before CarPlay usually connects; press **View** twice if
  the map does not match the big dials after a restart.
- Uninstall everything before a firmware update: installers refuse on other firmware, but installed files stay.

## Credits and license

- The map feature, hook, `vc_render` and all configuration values come from
  [joeyQuery/MHI2-altScreen](https://github.com/joeyQuery/MHI2-altScreen); this repository adds the SD-card installers,
  tests, checkers and small fixes.
- Dual-navigation jar: [M.I.B. – More Incredible Bash](https://github.com/Mr-MIBonk/M.I.B._More-Incredible-Bash)
  (not redistributed here).
- More in [CREDITS.md](CREDITS.md). License: **GPL-3.0-or-later** (same as upstream), see [LICENSE](LICENSE).

---

## 中文说明

用 **M.I.B. + SD 卡**（不需要 OBD、网线或 SSH）在 Audi MHI2 车机上安装
[joeyQuery/MHI2-altScreen](https://github.com/joeyQuery/MHI2-altScreen) 的"**CarPlay 地图显示在虚拟座舱**"，
并附带双导航（开 CarPlay 导航时仪表不再变成指南针页）、方向盘滚轮缩放、大表盘适配和帧率测试。

> ⚠️ **只适用于 `MHI2_ER_AUG22_P3241` / MU0678。** 所有安装脚本在写入任何东西之前都会核对固件版本和相关文件的指纹，
> 对不上就拒绝、不改车机。修改车机有风险，后果自负；最坏情况（车机界面起不来）需要 USB 网卡接入或经销商重刷。
> 目前只在一台车（A4 B9）上实测过。本项目与 Audi、VW、Harman、Apple、M.I.B. 团队无关。

**功能与状态**

| 功能 | 状态 |
|---|---|
| CarPlay 地图显示在仪表 | ✅ 实车可用 |
| v1.1：开机一段时间后才第一次插手机时仪表黑屏 | ✅ 已修复并实车验证 |
| 双导航（开导航时仪表保持 CarPlay 地图） | ✅ 实车验证，Siri 和通话正常 |
| 方向盘滚轮缩放仪表地图 | ✅ 实车验证，开机速度不变 |
| 大表盘适配（按 View 切换时地图跟着移动） | 🧪 已完成并通过模拟测试，等实车测试 |
| 帧率（导航、缩放时 14–21 帧 → 30 帧？） | 🧪 内存里的临时测试开关已就绪，等实车结果 |
| 诊断包（导出日志 + 临时开关） | ✅ 通过模拟测试 |

**怎么用**：完整步骤见 **[docs/安装指南.md](docs/安装指南.md)**。概括为：装好 M.I.B. → 运行只读收集脚本把原厂文件拿回电脑
→ 在电脑上生成安装包（每个输入都核对固定的 SHA-256）→ 拷进 SD 卡 → 车上绿色菜单 **m.i.b → Advanced Settings →
Run individual script**。

**安全设计**：先全部检查再写；每个文件先写成临时文件、校验后再改名到位；起作用的开关最后写、最先删；每次运行的日志写在
SD 卡上；中途停下时如实说明车机现在的状态。详见 [docs/safety.md](docs/safety.md)。

**测试**：`bash tests/run_all.sh`，在电脑上模拟车机文件系统运行真实的安装脚本（dash 和 bash 都跑），缺少你自己的原厂
文件时显示 SKIP，不算失败。

**仓库不包含**：车机原厂文件、你的车机备份和日志（含设备标识）、原作者的二进制（由 `tools/fetch_upstream.sh` 下载校验）、
M.I.B. 的 `navignore_audi.jar`（从你自己的 M.I.B. 卡拷贝）。

**致谢与许可**：地图功能、hook、`vc_render` 和配置值来自 [joeyQuery/MHI2-altScreen](https://github.com/joeyQuery/MHI2-altScreen)；
双导航 jar 来自 M.I.B.（不随本仓库分发）。详见 [CREDITS.md](CREDITS.md)。许可：**GPL-3.0-or-later**。
