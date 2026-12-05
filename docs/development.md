<!--
SPDX-FileCopyrightText: 2026 Reverblabr contributors
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Development

This page is for working on Reverblabr itself: setting up a machine, building and testing, the tools I use to look inside PipeWire, and how a release is made. If you only want to use Reverblabr, [Installing](installing.md) is enough.

## Platforms

Reverblabr targets **KDE Plasma on Wayland** only.

| Platform | Role |
|---|---|
| **Fedora 44 or newer, KDE Plasma** | Where development happens, and what gets tested the most |
| **Kubuntu 26.04 LTS** | Secondary. It ships the oldest libraries Reverblabr supports, so it sets the minimum versions below. CI, started by hand before a release, builds and tests on Ubuntu 26.04 as well as on Fedora |

The build checks these minimum versions:

| Component | Minimum |
|---|---|
| CMake | 3.24 |
| C++ compiler | GCC 15 or Clang 21 (C++23) |
| Qt | 6.10 |
| KDE Frameworks | 6.24 |
| PipeWire | 1.6 |
| WirePlumber (at run time) | 0.5 |

Stay within the Qt 6.10 and KDE Frameworks 6.24 APIs. Fedora ships newer versions, so code that uses something newer builds fine there and then breaks on Kubuntu. Check the "since" note in the API documentation before using a recent function. QML is the easy place to slip: a type from Qt 6.11 builds, and only fails when the file is loaded. `qmllint` on Qt 6.10 and the QML tests catch it: run `tools/container-check.sh ubuntu:26.04 test` (below) for a change that touches QML or a recent API, and the Ubuntu job of the CI run before a release runs both.

`tools/container-check.sh ubuntu:26.04 test` builds and tests the committed tree on Ubuntu 26.04 on your own machine (see [Checking a clean install in a container](#checking-a-clean-install-in-a-container)).

For reference, my machine and a Kubuntu install as of September 2026:

| Component | Fedora 44 KDE | Kubuntu 26.04 |
|---|---|---|
| Qt | 6.11.2 | 6.10.2 |
| KDE Frameworks | 6.30 | 6.24 |
| PipeWire | 1.6.8 | 1.6.2 |
| WirePlumber | 0.5.17 | 0.5.13 |
| GCC / Clang | 16.2 / 22.1 | 15.2 / 21.1 |
| CMake | 4.3 | 4.2 |

## Setting up

Get the source and install the packages. The lists in [`tools/deps/`](../tools/deps/) have one package per line, and CI installs from the same files:

```sh
git clone --branch dev https://github.com/sorrelfox/reverblabr.git
cd reverblabr
sudo dnf install $(sed 's/#.*//' tools/deps/fedora.txt)        # Fedora
sudo apt install $(sed 's/#.*//' tools/deps/kubuntu.txt)       # Kubuntu 26.04
tools/check-deps.sh
```

`tools/check-deps.sh` prints each tool and library with the version it found, and fails if something required is missing or too old. Optional tools, such as the sanitizer runtimes or the PipeWire utilities, only produce warnings.

[What to install](dependencies.md) says what every package is for. A test (`tools.dependencies-documented`) fails when a list has a package that page doesn't mention, so a new dependency goes on the page in the same change.

Development happens on `dev`. `main` only receives releases.

### Git hooks

Reverblabr is an original work, and names or text from other products must not end up in it by accident. Two hooks in [`tools/hooks/`](../tools/hooks/) help with that: `pre-commit` rejects a commit when a staged file name or an added line contains a term from a local list, and `commit-msg` does the same for the message. Turn them on with:

```sh
git config core.hooksPath tools/hooks
```

The list lives in `.git/info/forbidden-terms`, one term per line, matched without regard to case; `#` starts a comment. It is never committed, and without it the hooks do nothing. The README is the one file they don't check, because it names the program that inspired this one.

## Building and testing

The build uses CMake presets:

```sh
cmake --preset debug
cmake --build --preset debug
ctest --preset debug
```

| Preset | What it is for |
|---|---|
| `debug` | Everyday development |
| `release` | An optimised build |
| `asan` | AddressSanitizer and UndefinedBehaviorSanitizer |
| `tsan` | ThreadSanitizer, for the engine's threads |
| `rtsan` | Clang's real-time sanitizer, which catches allocations and locks on the audio path |

Each preset builds into `build/<preset>/`, and warnings are errors in all of them. There are two extra test presets: `rtsan-offline`, which runs the `rtsan` build's tests without the suites that start a private PipeWire (the ones labelled `pipewire`), and `perf`, which runs the benchmarks and a short soak in the `release` build and nothing else (see [Soak and performance runs](#soak-and-performance-runs)). `build/<preset>/compile_commands.json` is there for clangd and other editor tooling.

The tests are GoogleTest cases for each engine layer, Qt Quick tests for the QML interface, and a check that the build refuses forbidden dependencies between the layers ([architecture.md](architecture.md) describes the layers). `ctest --preset debug -R <regex>` runs a subset; test names start with their layer, for example `dsp.` or `qml.`.

### PipeWire integration tests

The tests that need a real audio graph run inside a private PipeWire instance with its own devices, policy daemon and D-Bus. They never touch your desktop's audio, and they run the same way in CI.

```sh
ctest --preset debug -R '^pw\.'                  # the integration tests
tests/pw/harness/run-private-pipewire.sh bash    # a shell inside the private instance
```

[tests/pw/README.md](../tests/pw/README.md) describes the setup, the test devices and the helpers for writing tests.

`RB_PW_NO_REALTIME=1` keeps PipeWire's real-time module out of Reverblabr's own connection, so its data loop never asks rtkit for real-time scheduling. It helps tell a problem real-time scheduling causes from one it doesn't. rtkit also limits how many requests one user can make in a burst, so on a busy machine some test processes get real-time and some don't. A test that depends on real-time asks the node (`SessionTelemetry::realtime`) instead of assuming it.

### Engine daemon tests

`bus.engine` (`tests/bus`) runs the window's `RemoteEngine`, the daemon's `EngineService` and `reverblabrd` itself on a private session bus: `dbus-run-session` with a configuration whose only service directory holds an activation file for the `reverblabrd` just built. Nothing is installed or enabled for systemd, your own session bus never sees it, and `PIPEWIRE_REMOTE` names a socket that doesn't exist, so no daemon it starts can reach your audio.

Where the system allows it, the test also runs in a PID namespace of its own (`unshare --user --pid`). It starts and kills daemons by pid, and a wrong pid is not a small mistake: `kill(0, …)` signals the whole process group and `kill(-1, …)` every process you own, which is your desktop session. Inside the namespace the test can only reach what it started. Where unprivileged namespaces are refused (Ubuntu's AppArmor default), `signalProcess()`, which refuses anything but an ordinary pid, is the remaining guard. Any test that signals a process by pid has to go through such a guard: `signalProcess()` in `tests/bus`, or the one in the PipeWire test kit (`tests/pw/pwtest.h`).

Which engine a window gets: the daemon's when the session bus can start it, otherwise its own, with a banner explaining why. A build tree that hasn't been installed has no activation file on your session bus, so `build/debug/bin/reverblabr` runs the engine in the window. `--in-process` skips asking the bus, and it's what to use while working on the engine itself, because an installed `reverblabrd` is otherwise what a build-tree window would reach, not the engine you just built. The `bus.reach.*` tests check that choice on four private buses.

The plugin host and the model host are found the same way round: the installed one when there is one, otherwise the one in the build tree, unless `REVERBLABR_PLUGIN_HOST` or `REVERBLABR_MODEL_HOST` names another. The build tree's is there only while the CMake option `RB_BUILD_TREE_HOSTS` is on, as it is by default. Every package's recipe turns it off, so a packaged program starts the installed hosts only and carries no path of its build folder ([Packaging](../packaging/README.md#the-plugin-host)); `pw.HostLookup.*` checks both ways.

To try the window on the daemon without installing anything, give both the same private bus and a scratch home:

```sh
S=$(mktemp -d); mkdir -p $S/{data,state,config,cache}
env HOME=$S XDG_DATA_HOME=$S/data XDG_STATE_HOME=$S/state XDG_CONFIG_HOME=$S/config XDG_CACHE_HOME=$S/cache \
    dbus-run-session --config-file=build/debug/tests/bus/private-bus/session.conf -- build/debug/bin/reverblabr --daemon
```

Set the variables before `dbus-run-session`: the daemon is started by that bus and inherits its environment, not the window's.

The telemetry tests watch the bus with `dbus-monitor` ([ADR-0018](adr/0018-telemetry-in-shared-memory.md)). While a mock daemon publishes sixty level snapshots a second and a window reads every one, `dbus-monitor --profile` on the private bus must see no message at all. The same suite counts the descriptors in `/proc/<pid>/fd` and the shared-memory mappings in `/proc/self/maps`, so a leak across windows or daemons fails it.

### Comparing with the design

`ctest --preset design` compares the window with the design mock-up it was drawn from, state by state, as a share of differing pixels, and writes a report with images of where they differ. The mock-up isn't part of the repository and the comparison needs Firefox, so without either the test skips itself. It isn't part of the other presets. [tests/design/README.md](../tests/design/README.md) has the details.

### Soak and performance runs

Four tests measure rather than check, and no ordinary run includes them: a figure from a debug build, or from a machine busy compiling, says nothing worth keeping. They carry the labels `perf` and `soak`, which every test preset leaves out except `perf`:

```sh
cmake --preset release && cmake --build --preset release
ctest --preset perf    # all four, short; the figures go to build/release/perf-results/
```

| Test | Program | What it measures |
|---|---|---|
| `perf.dsp` | `reverblabr-bench-dsp` | Every registered block with its default settings, at 48 kHz in cycles of 256 frames, on pink noise in every input. Only `process()` is timed, and the fastest of several runs is kept. One figure a block, as a percentage of one core, the measure the "costs less than N % of a core" unit tests use. Plugin blocks are left out, as they run nothing until a plugin is chosen. |
| `perf.canvas` | `reverblabr-bench-canvas` | The session canvas with fifty tiles wired in a chain, against the mock engine, offscreen and drawn in software: empty, with the view panning, alive (meters moving, every wire's dash running), and alive with a slider being dragged. For each, the processor time a frame takes and the share of a core the scene keeps busy. Offscreen there's no vertical blank, so the frame rate is written down but never judged. |
| `pw.session-cost` | `reverblabr-pw-session-test --gtest_filter=SessionCost.*` | The reference session: five sources (three applications and two microphones), thirty blocks, and recorders writing WAV and MP3, built through the engine's interface. Its cost at 48 kHz with quantums of 1024 and 256, as the process's processor time while it runs less the same with it stopped. Its budget is 4 % of one core at 1024; the figure is recorded, and the trend report holds it against earlier runs. |
| `pw.soak` | `reverblabr-pw-session-test --gtest_filter=Soak.*` | The reference session left running, with a level changed every two seconds and a tone restarted every thirty. Each recorder starts a new file every minute, and each finished file is read back and deleted, so a long run doesn't fill the disk. |

`pw.soak` runs for `RB_SOAK_SECONDS` (ten by default) and fails when:

- fewer than 98 % of the cycles due were run, or more were missed than the machine itself was missing before the run;
- the process holds more threads at the end than after the warm-up (Qt's pool of idle threads aside), or more than three file descriptors more (the tones are the test's own processes, with pipes that come and go), or, in a run of half an hour or longer, its descriptors were still climbing in its second half;
- the resident memory grew by 32 MiB or more, or, in a run of half an hour or longer, was still growing by 2 MiB an hour or more in its second half;
- a block went quiet, the engine reported an error, or a recording didn't read back with the frames it was said to hold.

For a run of hours, start it directly, not through CTest, which stops a test after its own time limit:

```sh
RB_SOAK_SECONDS=14400 RB_PERF_OUT=$PWD/soak tests/pw/harness/run-private-pipewire.sh \
    build/release/bin/reverblabr-pw-session-test --gtest_filter='Soak.*'
```

The programs take options for longer measurements: `reverblabr-bench-dsp --seconds 20 --repeats 5 --only reverb`, `reverblabr-bench-canvas --frames 600 --tiles 50`, and `RB_PERF_WINDOW_SECONDS` for the session's cost.

#### The figures and the report

Each suite writes one JSON file (`dsp.json`, `canvas.json`, `session.json`, `soak.json`) into `--json`'s file or `RB_PERF_OUT`'s folder:

```json
{
  "schema": 1, "suite": "dsp", "build": "release", "when": "2026-10-29T02:17:00Z",
  "host": {"cpu": "...", "cores": 16, "kernel": "...", "machine": "x86_64"},
  "notes": {"cycle": "48000 Hz, 256 frames"},
  "metrics": {
    "dsp.effect.reverb": {"value": 0.15, "unit": "% of a core", "better": "lower", "noise": 0.02, "detail": "..."}
  }
}
```

`better` is `lower`, `higher` or `neither` (kept for the record, never judged). `tolerance` is how far the figure may move the wrong way, as a share of the baseline, and `noise` the smallest change that counts at all, in the figure's own unit.

[`tools/perf/report.py`](../tools/perf/report.py) holds a run against a baseline:

```sh
tools/perf/report.py build/release/perf-results --merge before.json   # keep a run as a baseline
tools/perf/report.py build/release/perf-results --baseline before.json --markdown report.md
```

A figure is a regression when it moved the wrong way by more than its noise and by more than its tolerance (10 % when it gives none); the exit status is then 1. Runs from another processor or another build kind are compared with a warning and never fail. `--history` adds earlier runs as columns, oldest first, for the trend. `tools.perf-report`, in the ordinary suite, checks these rules, and that a block made twice as slow on purpose (`reverblabr-bench-dsp --inject-cost 100`) is caught.

#### The performance run

[`.github/workflows/perf.yml`](../.github/workflows/perf.yml) runs by hand (Actions, Performance, Run workflow) on a self-hosted runner labelled `reverblabr-perf`: the release build, the benchmarks with longer measurements, the session's cost, and a soak of `RB_SOAK_HOURS` hours (a repository variable, 4 when unset). The figures are compared with the last successful run's on the same branch, or with `tools/perf/baseline.json` when that file exists, and uploaded as the `perf-results` artifact with the report, which also goes to the job's summary. A regression fails the run, and GitHub notifies about failed runs. A failed run is never a baseline, so a regression goes on failing until it's fixed or a baseline is chosen on purpose.

By hand, the run takes three inputs: `soak-hours` (72 for the long soak), `skip-soak` for the benchmarks alone, and `inject-cost`, which makes every block that many per cent slower to prove that the alert fires.

The job runs only when the repository variable `RB_PERF_RUNNER` is `true`. Without it the job is skipped, so nothing waits for a runner that doesn't exist and nothing fails. To set the runner up:

1. A machine kept for it, running Fedora 44, with nothing else to do while the job runs, and an ordinary user account for the runner. Install the build dependencies and the GitHub CLI: `sudo dnf install $(sed 's/#.*//' tools/deps/fedora.txt) gh`, then check with `tools/check-deps.sh`.
2. On GitHub: Settings, Actions, Runners, New self-hosted runner, Linux x64. Run the download and `config.sh` commands it shows as that user, adding `--labels reverblabr-perf` to `config.sh`. Then install it as a service so it survives a reboot: `sudo ./svc.sh install <user>` and `sudo ./svc.sh start`.
3. Settings, Actions, General: under fork pull request workflows, require approval for all outside collaborators. Only this workflow asks for the runner's label and it has no pull request trigger; keep it that way, because a self-hosted runner on a public repository runs whatever code it's given.
4. Settings, Secrets and variables, Actions, Variables: add `RB_PERF_RUNNER` with the value `true`, and `RB_SOAK_HOURS` to change the soak's length.
5. Run the workflow by hand with `skip-soak` ticked: it should pass with "No baseline yet". Run it again with `inject-cost` set to `100`: it should fail and name the blocks. Then let later runs build the baseline (a schedule can be added to the workflow once the runner exists; the file says how), or commit a trusted run's `merged.json` (from the artifact) as `tools/perf/baseline.json`.

## Sanitizers

The sanitizer presets build everything with one sanitizer and run the whole test suite under it:

```sh
cmake --preset asan && cmake --build --preset asan && ctest --preset asan
```

| Preset | Catches | Runtime options (set by the test preset) |
|---|---|---|
| `asan` | Out-of-bounds access, use after free and leaks, plus undefined behaviour such as signed overflow or misaligned access | `ASAN_OPTIONS` turns on leak, stack-use-after-return and initialisation-order checks; `UBSAN_OPTIONS` stops at the first report; `PIPEWIRE_DLCLOSE=false` keeps PipeWire's modules loaded (see below) |
| `tsan` | Data races and lock-order problems | `TSAN_OPTIONS` loads [`tools/sanitizers/tsan.supp`](../tools/sanitizers/tsan.supp) |
| `rtsan` | Allocations, locks and system calls inside functions marked `RB_NONBLOCKING`. Needs Clang | `RTSAN_OPTIONS` stops at the first violation |

To run the app or a single test binary outside CTest, set the same options yourself:

```sh
TSAN_OPTIONS="suppressions=$PWD/tools/sanitizers/tsan.supp" build/tsan/bin/reverblabr
```

### Real-time safety

Every function that runs on the audio thread is marked `RB_NONBLOCKING`, from [`engine/rt/realtime.h`](../engine/rt/realtime.h). It goes after `noexcept`, on both the declaration and the definition:

```cpp
void process(ProcessContext &context) noexcept RB_NONBLOCKING;
```

- With Clang, the compiler checks every marked function (`-Wfunction-effects`, an error because warnings are errors). It rejects heap allocation, locks, and calls to anything it can't prove safe. Inline functions with visible bodies, math functions and other marked functions are fine, so mark the helpers a real-time function calls as well.
- The `rtsan` preset also checks at run time and stops a test at the first violation. `sanitizers.rtsan-reports-allocation` proves the sanitizer works: it expects a report from a deliberate allocation.
- With GCC, `RB_NONBLOCKING` does nothing. There, the allocation trap in the DSP test kit catches allocations on real-time paths.

### Suppressions

Qt, KDE Frameworks, GLib, libdbus, PipeWire, the graphics drivers and the third-party plugins the tests load come from elsewhere and aren't built with ThreadSanitizer, so TSan reports races, lock-order warnings and thread leaks inside them that aren't real. [`tools/sanitizers/tsan.supp`](../tools/sanitizers/tsan.supp) suppresses reports whose stack runs through those libraries, and each entry says why. Never add Reverblabr's own code to it: a race in our code has to be fixed.

PipeWire unloads its modules (`dlclose`) when a client shuts down. Memory a module still refers to from its globals then looks leaked, so LeakSanitizer reports dozens of "leaks" with unknown frames under `pw_context_load_module`, even after a clean `pw_deinit()`. The `asan` test preset sets `PIPEWIRE_DLCLOSE=false`, which keeps the modules loaded: the false reports go away and real leaks still show. Set it too when you run a PipeWire client built with ASan by hand.

## Formatting and linting

- **C++:** `clang-format -i <files>` applies [`.clang-format`](../.clang-format), and `clang-tidy -p build/debug <file>` runs the checks in [`.clang-tidy`](../.clang-tidy).
- **QML:** `qmllint -I build/debug/bin <files>`. On Fedora the tool is `/usr/lib64/qt6/bin/qmllint`, also installed as `qmllint-qt6`; on Kubuntu it's `/usr/lib/qt6/bin/qmllint`.
- **Translatable strings:** `tools/lint-i18n.py app` flags user-visible strings that bypass KI18n, and `cmake --build --preset debug --target extract-messages` writes the template `po/reverblabr.pot`. See [i18n.md](i18n.md).
- **Workflows:** [`actionlint`](https://github.com/rhysd/actionlint), run from the top of the tree, checks `.github/workflows/` and the shell in them (with `shellcheck` installed). A workflow can't be tried on GitHub without spending the project's Actions minutes, so run its steps in a container instead.
- **Editors** pick up indentation and line endings from [`.editorconfig`](../.editorconfig).

## Before a change goes in

CI runs only when started by hand, right before a release, on Fedora 44, on Fedora 45 and on Ubuntu 26.04: the project's GitHub Actions minutes are limited, so no push or pull request starts it, and the checks are yours to run. This is the full list:

```sh
reuse lint
git ls-files '*.cpp' '*.h' | xargs clang-format --dry-run -Werror
cmake --build --preset debug   && ctest --preset debug
cmake --build --preset release && ctest --preset release
cmake --build --preset asan    && ctest --preset asan
cmake --build --preset rtsan   && ctest --preset rtsan-offline
cmake --build --preset debug --target all_qmllint   # a warning counts as a failure
```

Run each suite whole. `-R` is for narrowing things down while you work on one problem, not for the final check. A suite has passed when nothing failed and nothing was left out, apart from the skips it declares itself (such as the performance tests that refuse to report a timing measured without optimisation).

| Suite | What only it tells you |
|---|---|
| `debug` | Assertions, the layer rules and the QML tests. The build you develop in, and the cheapest place to find a mistake. |
| `release` | What the optimiser makes of code that is only nearly right. A `std::string_view` that outlived the value it pointed into once sent the wrong device channel through every optimised build, and only this suite failed. |
| `asan` | Memory read after it was freed, read past its end, or never given back. For a dangling view like the one above it names `stack-use-after-scope`, with the line that freed the memory and the line that read it. |
| `rtsan` | The only build with Clang, so the only one where Clang's own diagnostics become errors, including `-Wfunction-effects`. At run time it stops a test at the first allocation, lock or system call inside an `RB_NONBLOCKING` function. |

`release` and `asan` aren't extras for changes that look risky. A check you only run when you already suspect something doesn't catch the problems nobody suspected. Each suite takes around four minutes on my machine, and all of them together well under a quarter of an hour.

`rtsan-offline` leaves out the suites under `tests/pw` that start a private PipeWire, which keeps it short. When a change reaches the audio path (`engine/rt`, `engine/dsp`, `blocks`, `engine/graph`, or the node and processor in `engine/pw`), run the whole `ctest --preset rtsan` on top: those suites are the ones where a real process callback runs on a real real-time thread. Add `ctest --preset tsan` when a change touches threads or state shared between them.

Leave the PipeWire suites out by label, not by name. `-E '^pw\.'` looks the same and isn't: the pw layer's own unit tests are called `pw.SessionProcessorTest.*`, `pw.VirtualDeviceConf.*` and so on. They need no daemon and include the tests of the code that runs in the process callback.

Read the build output before the test output. A target that fails to compile doesn't show up as a failing test: its tests are reported as "Not Run" underneath an otherwise clean result, or aren't listed at all. `cmake --build` has to succeed before a `ctest` result means anything.

## Running the app

```sh
build/debug/bin/reverblabr
```

Run it from a Plasma Wayland session. To see debug logging, enable the categories you need:

```sh
QT_LOGGING_RULES='reverblabr.*.debug=true' build/debug/bin/reverblabr
```

Only one Reverblabr runs at a time. Starting it again hands the new launch's options to the running one (`--new-session` opens a session there, `--sessions` the Sessions window, `--open-session <id>` that saved session, nothing at all brings its window forward), and the new process exits. So with an installed Reverblabr open, `build/debug/bin/reverblabr` only raises the installed one's window; quit that first. `--mock` is the exception: it opens a window of its own next to whatever else runs, with a mock engine and no PipeWire. `bus.launch` checks both.

### Trying the all-users helper

Virtual devices for all users go through a helper that the system bus starts as root, asked through KAuth, and polkit shows the administrator's password prompt. A build makes the helper when KF6Auth is found (`RB_BUILD_AUTH_HELPER`), but the prompt only appears once its four files are where D-Bus and polkit look for them, which only root can arrange. They are one install component, so nothing else of the build gets installed:

```sh
cmake --build --preset debug
sudo cmake --install build/debug --component authhelper --prefix /usr
```

That writes exactly these files:

| File | What it is |
|---|---|
| `/usr/libexec/kf6/kauth/reverblabr-virtualdevices-helper` | the helper, where KAuth's service file expects it |
| `/usr/share/dbus-1/system.d/io.github.reverblabr.virtualdevices.conf` | lets root own the helper's name on the system bus |
| `/usr/share/dbus-1/system-services/io.github.reverblabr.virtualdevices.service` | lets the system bus start it on demand |
| `/usr/share/polkit-1/actions/io.github.reverblabr.virtualdevices.policy` | the action and its prompt text |

`--prefix /usr` matters: the two D-Bus files follow the prefix, and D-Bus only reads `system.d` under `/usr/share` and `/etc`. The helper is built from the tree you installed it from, so install it again after changing `helper/`. To remove it:

```sh
sudo xargs rm -v < build/debug/install_manifest_authhelper.txt
```

The devices it wrote stay in `/etc/pipewire/pipewire.conf.d/90-reverblabr-virtual-devices-system.conf` until they are deleted in the app, or the file is.

### Trying the panel widget

The panel widget ([ADR-0024](adr/0024-panel-widget.md)) is a Plasma package in `build/debug/plasmoid/package` and a QML module in `build/debug/bin/io/github/reverblabr/plasmoid`. It talks to the background engine, so it needs an installed one ([Installing](installing.md)); a build tree has none on your session bus. To try it in a window of its own, put the package where Plasma looks for your own widgets and show the module to Qt:

```sh
cmake --build --preset debug
kpackagetool6 --type Plasma/Applet --upgrade build/debug/plasmoid/package \
  || kpackagetool6 --type Plasma/Applet --install build/debug/plasmoid/package
QML_IMPORT_PATH="$PWD/build/debug/bin" plasmawindowed io.github.reverblabr.sessions
```

To try it in the panel, Plasma's shell has to find the module too: start it again with the same `QML_IMPORT_PATH` (`QML_IMPORT_PATH="$PWD/build/debug/bin" plasmashell --replace &`), or install the whole build. `kpackagetool6 --type Plasma/Applet --remove io.github.reverblabr.sessions` takes the package away again.

`plasmoid.list` and `plasmoid.representations` test it offscreen against an engine of the test's own on a private bus; `plasmoid.package` checks the package with `kpackagetool6`.

## Looking inside PipeWire

Reverblabr's nodes are named `reverblabr.<session-id>.seg<N>`, and their description is `Reverblabr — <session name>`.

| Tool | What it's for |
|---|---|
| `qpwgraph` | A live view of nodes, ports and links: the quickest way to see what is connected to what |
| `pw-top` | DSP load, quantum, sample rate and xrun counts per node |
| `pw-dump` | The whole graph as JSON. Pipe it to `jq`, for example `pw-dump \| jq '.[] \| select(.info.props."node.name"? // "" \| startswith("reverblabr."))'` |
| `pw-cli` | `pw-cli ls Node`, `pw-cli info <id>`: list and inspect objects |
| `pw-metadata` | Graph settings. `pw-metadata -n settings 0 clock.force-quantum 256` forces a quantum, `clock.force-rate 44100` a rate, and `0` resets either |
| `wpctl` | `wpctl status` shows devices, streams and the defaults WirePlumber picked |
| `pw-play` | Plays a file as a stand-in application: `pw-play -P '{ application.name = "Test Player" }' tone.wav` |

## Checking a clean install in a container

[`tools/container-check.sh`](../tools/container-check.sh) copies the committed tree (`git archive HEAD`) into a fresh container, installs the package list, runs `tools/check-deps.sh` and configures the project:

```sh
tools/container-check.sh fedora:44              # install, check, configure
tools/container-check.sh fedora:44 test         # also build and run the tests
tools/container-check.sh fedora:45 test         # the same on the newer Fedora
tools/container-check.sh ubuntu:26.04           # the secondary platform
tools/container-check.sh ubuntu:26.04 test      # what CI's Ubuntu job runs
```

It uses Podman; set `CONTAINER_ENGINE=docker` to use Docker instead. Only committed changes are checked.

### What is different on Ubuntu 26.04

Ubuntu 26.04 is the secondary platform. Its build and test run differ from Fedora's in a few places, all on purpose:

- **No Speech Denoise, no CLAP block and no VST3 block.** Ubuntu 26.04 packages neither RNNoise nor the CLAP SDK, and its VST3 SDK is 3.7, older than the MIT-licensed 3.8 the build takes ([ADR-0028](adr/0028-vst3-hosting.md)), so the build leaves all three out, and their tests with them.
- **The QML tests collect garbage all at once.** Qt 6.10's QML garbage collector, which works a little at a time, now and then crashes in the long QML suite. Built against Qt 6.10, the QML tests set `QV4_GC_TIMELIMIT=0`.
- **The Reverblabr-style QML run doesn't go through KDE's platform theme.** On Ubuntu 26.04 that theme brings Breeze's own controls into a test that picks its style with `QT_QUICK_CONTROLS_STYLE`. The application picks its style in code and is not affected.

## Making a release

The version is written in exactly one place, the first line of [`VERSION`](../VERSION) (`MAJOR.MINOR.PATCH`). CMake reads it into `project()`, and every program takes it from there through `version/buildversion.h` (`rb::version()`, `rb::versionFull()`): the window's About and `--version`, `reverblabrd --version`, `reverblabr-ctl --version`, `reverblabr-plugin-host --version`, and the engine's line in the diagnostics. Never write the version anywhere else; packaging files take it as `@VERSION@`.

Between releases a build says where it is: `0.1.0+42.gabc1234` is 42 commits after the tag `v0.1.0`, at commit `abc1234`; `0.1.0+gabc1234` is before that tag exists; `.dirty` means the tree had changes. `cmake/RbVersionDescribe.cmake` works this out from `git describe` on every build. A tree without git, such as a release tarball, just says `0.1.0`.

A release is two commands, with the release notes and the checks in between. They run on `dev`, and then `main` moves forward to the release:

```sh
tools/release.sh prepare 0.2.0   # writes VERSION, adds a dated 0.2.0 release to the AppStream data, with @NOTES@ to fill in, and dates the handbook
$EDITOR app/io.github.reverblabr.Reverblabr.metainfo.xml   # the notes, in place of @NOTES@
# the checks from "Before a change goes in"
tools/release.sh tag             # commits "release: 0.2.0" (signed off) and tags v0.2.0; never pushes
git push origin dev              # then Actions, CI, Run workflow on dev, and wait for it to pass
git switch main && git merge --ff-only dev && git switch dev
git push origin main v0.2.0
```

CI is the one run of the whole check on GitHub before the release; nothing starts it by itself, because the project's Actions minutes are limited. Start it once, on `dev` with the release commit, after the local checks have passed: it is a last look, not where problems are found.

`prepare` refuses a tree with changes, a version that isn't newer, or a tag that already exists. `tag` refuses notes that still say `@NOTES@` and changes to anything but `VERSION`, the AppStream data and the handbook, and makes nothing when it refuses. `tools.desktop-entry` fails whenever the newest AppStream release isn't `VERSION`'s or its notes are missing, and `tools.handbook-release` whenever the handbook's `<releaseinfo>` isn't, so none of them can drift apart unnoticed. `prepare` also sets the handbook's `<date>` to the release's day.

The pushed tag starts the release workflow on GitHub ([`.github/workflows/release.yml`](../.github/workflows/release.yml)). It checks the tag with `tools/check-release-tag.sh`, which fails unless the tag is `v` + `VERSION` with that release the newest in the AppStream data and its notes written. Then it builds the source tarball and builds and tests Reverblabr from that tarball on Fedora. From the same tarball it builds the Fedora packages, one for Fedora 44 and one for Fedora 45 ([packaging/README.md](../packaging/README.md#fedora)), the `.deb` packages for Debian testing and Ubuntu 26.04 ([Debian and Ubuntu](../packaging/README.md#debian-and-ubuntu)), the Flatpak bundle ([A Flatpak](../packaging/README.md#a-flatpak)) and the AppImage ([An AppImage](../packaging/README.md#an-appimage)), and installs and starts each in a clean system, the AppImage on Ubuntu 24.04. Last it creates a draft release on GitHub with the tarball, the two Fedora packages and one source RPM, the two `.deb` files, the `.flatpak` bundle, the AppImage and their checksums (`SHA256SUMS`); every file but `SHA256SUMS` gets a build provenance attestation. The release's text is the version's notes from the AppStream data, followed by [`packaging/release-downloads.md`](../packaging/release-downloads.md) with `@VERSION@` filled in (`tools/release-notes.py`): which file is for which system, how to install and check it, and what each package lacks. The draft is published by hand after a last look. Publishing it sends the source RPM to COPR ([`.github/workflows/copr.yml`](../.github/workflows/copr.yml)), which builds and publishes the packages for each Fedora; until the repository has the `COPR_CONFIG` secret, that step says so and does nothing ([COPR](../packaging/README.md#copr)).

The website, `https://sorrelfox.github.io/reverblabr/`, is GitHub Pages serving the branch `gh-pages`. Its pages are in [`website/`](../website/), and [`tools/publish-website.sh`](../tools/publish-website.sh) builds them from `HEAD`, with the screenshots, typefaces and icon taken from the rest of the tree and `@VERSION@` filled in, and commits the result to `gh-pages`. Its download links go to the release, so it comes last, once the release is published:

```sh
tools/publish-website.sh --preview /tmp/site   # look at it first (--help says how to serve it)
tools/publish-website.sh                       # one commit on gh-pages; never pushes
git push origin gh-pages
```

VST is a registered trademark of Steinberg Media Technologies GmbH.
