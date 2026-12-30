<!--
SPDX-FileCopyrightText: Sudo Apt Holdings LLC
SPDX-License-Identifier: Apache-2.0
-->

# Packaging Trinity as a desktop binary

Written at Slice 001, the packaging spike. Every number and every command in this file was run
on the machine described under [Prerequisites](#prerequisites) on 2026-09-06; nothing is
quoted from a README. Where a thing was not measured, this file says so rather than estimating.

The commands are `mix release` and Burrito. The Tauri shell is Slice 100's; what this file
covers is the half a command can answer: a single binary that boots, serves and stops.

## Prerequisites

| Tool | Version | Pinned in | Why exactly this |
|---|---|---|---|
| Erlang/OTP | 28.5.0.6 | `.tool-versions` | The newest OTP whose ERTS Burrito can fetch for every target (`docs/adr/0005-otp-pin-driven-by-packaging.md`). It carries CVE-2026-89422, so every outbound TLS client is held to TLS 1.2 until a daily canary moves the pin to the container images' OTP, 28.5.0.7 (`docs/adr/0014-otp-pins-split.md`). |
| Elixir | 1.20.4-otp-28 | `.tool-versions` | |
| Zig | **exactly** 0.16.0 | `.tool-versions` | Burrito 1.6.0 compares for equality, not a range, and exits 1 on anything else. Installed with the asdf zig plugin. |
| Rust | 1.95.0 | `rust-toolchain.toml` | Only for the Tauri shell. **Not** `.tool-versions`: asdf here has no rust plugin and ignores such a line silently, so it would be a pin that pins nothing. `rustup` honours this file. |
| Tauri CLI | 2.11.4 | nothing in the tree | `ex_tauri` installs it into `_build/_tauri`, which is gitignored. `cargo tauri --version` exits 101 on a fresh machine; the real command is `_build/_tauri/bin/cargo-tauri tauri --version`. |
| 7z or 7zz | any | none | **Windows target only.** Absent on the build machine, so the Windows target is unbuilt here. See [Targets](#targets). |

`VERSIONS.md`'s toolchain table carries the same figures with a mark that names where each one
came from, and `mix versions.gen --check` fails the gate if the table and
`lib/trinity/versions.ex` disagree.

## Build

```
mix deps.get
mix assets.deploy                        # required: config/prod.exs sets cache_static_manifest
BURRITO_TARGET=linux_x86_64 MIX_ENV=prod mix release desktop --overwrite
```

Three gotchas, all measured, all of which cost time before they were understood:

1. **`--overwrite` is not optional in a script.** Without it, and with a release directory
   already present, `mix release` prompts `Overwrite? [Yn]`, receives no stdin, and **exits 0
   having built nothing.** A CI job that omits it reports success on a stale artifact.
2. **`mix assets.deploy` must run first.** `config/prod.exs` sets `cache_static_manifest`, and
   the endpoint raises at boot without `priv/static/cache_manifest.json`. That task also writes
   a digested copy and a `.gz` sibling next to every static file; both are gitignored.
3. **`BURRITO_TARGET` selects one target** out of those declared in `mix.exs`. Without it,
   Burrito builds all three and the run fails on the first target whose host prerequisites are
   missing: for this machine, Windows.

## Run

```
PHX_SERVER=true ./burrito_out/desktop_linux_x86_64 --no-halt      # serves until stopped
./burrito_out/desktop_linux_x86_64 --no-halt --smoke              # boots, prints its port, exits 0
```

**`--no-halt` is mandatory and is easy to omit.** Burrito launches the release as
`erl … -noshell -s elixir start_cli … -extra <argv>`
(`deps/burrito/src/erlang_launcher.zig`). `elixir start_cli` is the ordinary Elixir CLI entry
point, and it halts when its command list is empty, exactly as `elixir -e ''` does. Without
`--no-halt` the binary starts the endpoint and then exits immediately, and it exits **0**, so
nothing downstream notices.

`--smoke` boots the app, asks the endpoint which port Bandit actually bound, prints
`TRINITY_SMOKE_PORT=<port>` as a single key=value line a shell can `cut`, and halts the OS
process. It is the only part of "the desktop app works" that a terminal can answer on a machine
with no display.

As built at slice 032, `TRINITY_SMOKE=1` in the environment asks for the same run and is the form
the package workflow uses: `Kernel.CLI` reads the plain arguments once the application has started
and treats `--smoke` as a file to run ("No file named --smoke", exit 1), a race the halting Task
lost on macOS in run 35608084951. The run prints five lines: the port, the markdown renderer
(slice 013), whether the EXLA NIF loaded (`TRINITY_SMOKE_EXLA`, recorded), a fake-vector search
through the vector store in force on the binary's own database, rolled back (`TRINITY_SMOKE_VEC`,
binding: exit 4), and the semantic tier's status (`TRINITY_SMOKE_SEMANTIC`, recorded). Slice
032's PROOF.md AC7 has each bundle's answers.

As built at slice 100, three more lines follow: `TRINITY_SMOKE_FTS5` (an in-memory SQLite, a
virtual table, one `MATCH`; binding, exit 5), `TRINITY_SMOKE_WATCHER` (a watcher with the skills
registry's own options on a fresh directory, one file written, the event awaited; `ok:<backend>`,
or `fallback:fs_poll:<why>` when only polling delivered it, which is the registry's documented
fallback; recorded), and `TRINITY_SMOKE_MODEL_CACHE` (the local embedder's cache directory resolves
and is writable, created if absent and otherwise only looked at; binding, exit 6). `sqlite_vec`,
which the slice's criterion also names, is not in the bundle: slice 032 measured it incompatible
with the pinned `nx` and chose the Elixir scorer, which `TRINITY_SMOKE_VEC` already exercises.

Since the OTP overlay (ADR-0014) one more line follows: `TRINITY_SMOKE_TLS`, `ok:<versions>` when
`ssl` and `public_key` are the versions the desktop release ships and `ssl` refuses a loopback
server that sends no certificate, else `failed:<reason>`. Binding in a packaged binary (exit 7).

`mix release desktop` needs the OTP-28.5.0.11 source archive. It downloads it once into
`_build/<env>/otp_overlay/`; `TRINITY_OTP_SOURCE=/path/to/otp_src_28.5.0.11.tar.gz` names a local
copy instead. Either is held to the SHA-256 in `Trinity.OtpOverlay`, and the build stops on any
mismatch.

## The secrets directory (slice 135)

Trinity keeps its own secrets in a directory of their own, never inside the data directory: the
receipt signing key when no keychain holds it and its registry (`keys/`), the MCP state key, the MCP
bearer token (`mcp-server-token`) and the MCP client's OAuth tokens (`oauth/`). The directory is mode
0700. No filesystem root may be, contain or sit inside it or the data directory: the boot refuses one
that does, naming it.

| Where | Default |
|---|---|
| Linux | `$XDG_CONFIG_HOME/trinity/secrets`, else `~/.config/trinity/secrets` |
| macOS | `~/Library/Application Support/Trinity Secrets` |
| Windows | `%LOCALAPPDATA%\Trinity\Secrets` |
| The headless container | `/data/secrets`, beside the data directory on the `/data` volume |

`TRINITY_SECRETS_DIR` overrides all of them. An installation made before slice 135 keeps these files
under the data directory; the first boot after it moves them (a rename, so the key keeps its id and
every receipt signed before the move still verifies), and the boot receipt names what moved.

**A systemd service** can hold the directory in a credential store: with
`LoadCredential=` (or `LoadCredentialEncrypted=`) for each file, `$CREDENTIALS_DIRECTORY` is a
private, read-only directory only the service can read, and `TRINITY_SECRETS_DIR=%d` points Trinity
at it. **A Kubernetes pod** can mount a Secret as a volume (`tmpfs`, read-only, `defaultMode: 0400`)
and set `TRINITY_SECRETS_DIR` to the mount path. Either way the directory is read-only, so it must
already hold what Trinity would otherwise create on its first boot: run once with a writable secrets
directory, then load the resulting files (`keys/receipts-<algorithm>.key`, `keys/registry.json`,
`keys/mcp-state.key`, and `mcp-server-token` unless `TRINITY_MCP_SERVER_TOKEN` is set) into the
credential store. A read-only directory also means the MCP client cannot store new OAuth tokens and a
key rotation cannot write its registry rows; keep the secrets directory writable where either is
needed.

## The desktop shell (slice 100)

`src-tauri/` is the Tauri shell. It starts the sidecar (the Burrito binary, or in development a
script running `mix phx.server`) with these in its environment, beside `PORT` and
`SECRET_KEY_BASE`:

| Variable | What it is |
|---|---|
| `TRINITY_SHELL_TOKEN` | 32 random bytes per launch, hex. Its presence is how the BEAM knows a shell launched it (and selects `Trinity.Desktop.Tauri`); the shell presents it in a `hello` on the channel so Trinity believes this peer and no other (docs/07, the desktop shell's channel). |
| `TRINITY_KEYCHAIN_HELPER` | The shell binary's own path. `Trinity.Secrets.Keychain` runs it as `trinity --keychain probe \| get \| set \| delete <NAME>`, the value hex on stdin or stdout. |

The keychain mode returns before anything of the app exists, so it needs no display:

```
src-tauri/target/debug/trinity --keychain probe ; echo "exit=$?"     # 0 when the keychain answers
```

**A data directory the desktop app has used needs the helper.** The receipt signing key moves into
the keychain the first time the keychain answers, so a later `mix phx.server` on the same data
directory with no helper cannot sign, and every effect is denied (slice 024's fail-closed shape).
Point `TRINITY_KEYCHAIN_HELPER` at a built shell binary, or use a separate data directory
(`XDG_DATA_HOME` on Linux).

The plugins it adds (`tauri-plugin-global-shortcut`, `-autostart`, `-dialog`, `-opener`) are each
on the newest line whose release still accepts tauri 2.11; their next minors require tauri 2.12,
and the shell's tauri is held at 2.11.5 by `~` requirements in `src-tauri/Cargo.toml` rather than
moved in the same change. `keyring` 3.6.3 provides the keychain (on Linux through zbus with its own
executor and pure-Rust crypto, so no system library is added; `libdbus-1` was already linked by
`tao`).

Linux launch-at-login writes `~/.config/autostart/Trinity.desktop` under `HOME`, whatever
`XDG_CONFIG_HOME` says, and fails if `~/.config` does not exist (the `auto-launch` crate creates one
directory, not the path); the failure comes back to Trinity as an `error` event and is logged.

## Measurements: linux x86_64 only

Machine: Linux 6.14.0-37-generic, x86_64. **These figures are for this host and this target.**
Slice 001 AC6 asks for the same figures on macOS and Windows and they do not exist, because
those machines do not exist here.

| Measurement | Value | Command |
|---|---|---|
| Binary size | **20 777 960 bytes** (19.8 MiB) | `stat -c %s burrito_out/desktop_linux_x86_64` |
| Extracted payload on disk | **88 MB** | `du -sh ~/.local/share/.burrito` |
| Cold start to first HTTP 200, warm | **231, 235, 237, 237, 240, 245 ms** (6 runs) | exec to first `curl` success, `date +%s%N` either side |
| Cold start to first HTTP 200, **first run of a fresh install** | **1 578 ms** | the same, after `rm -rf ~/.local/share/.burrito` |

The first-run figure is the one a user sees once. Burrito unpacks its payload into
`~/.local/share/.burrito` on first launch and reuses it afterwards, so the 1.6 s is extraction
and the ~235 ms is every launch after that. Reporting only the warm figure would flatter the
binary by a factor of six on the one launch a person forms an impression from.

**Cold start to first *paint* is not measured and is not in this table.** First paint needs a
window. See AC6.

### Process behaviour

```
$ ps -eo pid,ppid,comm | grep -E 'desktop_linux|beam.smp|erl_child_setup'   # before
2487028 2485809 beam.smp
2487056 2487028 erl_child_setup

$ ./burrito_out/desktop_linux_x86_64 --no-halt --smoke ; echo "exit=$?"
TRINITY_SMOKE_PORT=45031
exit=0

$ ps -eo pid,ppid,comm | grep -E 'desktop_linux|beam.smp|erl_child_setup'   # after
2487028 2485809 beam.smp
2487056 2487028 erl_child_setup

$ diff before.txt after.txt ; echo "exit=$?"
exit=0
```

The `--no-halt` in that command is what makes the exit mean anything: staying alive is then the
default, so exiting is attributable to `--smoke` rather than to the CLI halting on its own.

**One known defect, and it is not fixed here.** The wrapper does not forward termination to the
BEAM it launched. `kill <wrapper pid>` leaves `beam.smp` running, reparented to init:

```
$ tr '\0' ' ' < /proc/2765267/cmdline
/home/aylac/.local/share/.burrito/desktop_erts-16.4.0.5_0.1.0/erts-16.4.0.5/bin/beam.smp -- -root …
```

That is the failure mode AC8 describes (closing the window should stop the sidecar), reached
by signal rather than by window. The fix belongs in the wrapper or in a supervisor around it,
neither of which is packaging wiring, so Slice 001 records it and Slice 100 owns it.

## Targets

Declared in `mix.exs`. Built here: one of three.

| Target | Built on this machine | Built and run on a runner | Blocker here |
|---|---|---|---|
| `linux_x86_64` | **yes**, 20 777 960 bytes | **yes**, 20 790 808 bytes, served HTTP 200 | none |
| `macos_aarch64` | **cross-compiles** only, 13 782 104 bytes, unsigned, never executed | **yes**, natively, 11 927 096 bytes, served HTTP 200 | Nothing here can execute a macOS binary. |
| `windows_x86_64` | **no** | **yes**, natively, 24 519 680 bytes, booted and exited under `--smoke`; not asked to serve | `** (RuntimeError) Couldn't find 7z/7zz`, the Windows ERTS ships as a `.exe` installer and Burrito unpacks it with 7z. None of `7z 7zz 7za 7zr` is installed and installing one needs root. |

Runner evidence: `package` run `34067973983`, three jobs green.

That `macos_aarch64` links under Zig here is a fact about the cross-compiler and **nothing about
whether the macOS app runs**: the runner is what established that it runs. The 11 927 096-byte
native build and the 13 782 104-byte cross build are different artifacts and are listed
separately rather than averaged into one number.

**No window has been opened on any of the three.** A runner has no desktop session, and every
job says so in its own summary.

## What a CI runner proves, and what it cannot

`.github/workflows/package.yml` runs the build on three runners. The distinction below is the
whole point of that workflow, and it is stated so that no artifact from it is offered as
something it is not.

**A runner proves:**

- the artifact **builds** on that OS, with that toolchain, from a clean checkout;
- the artifact **launches** and reaches serving, because the job curls the port `--smoke`
  printed and fails on anything but 200;
- the artifact **exits by itself** under `--no-halt --smoke`, and the job compares `ps` either
  side of the exit;
- a **launch log**, kept as an artifact.

**A runner cannot prove, and no job here will claim:**

- that a **native window opens** on a real desktop. A GitHub runner has no desktop session; on
  ubuntu-latest the job says which of two things it did: the shell under `xvfb-run`, or the
  sidecar smoked alone with no display at all, and never leaves that ambiguous.
- **first paint**, or anything else measured from pixels;
- that **closing a window** stops the sidecar;
- anything about **signing or notarisation**, which is Slice 101's.

A screenshot of a real window on a real desktop does not exist for macOS, Windows or Linux, and
Slice 001 exits saying so rather than counting those criteria as met.


## Native code in the bundle (slice 013)

Burrito's Linux ERTS is a musl build, and every NIF in the bundle has to be one too. Burrito cross-compiles C
NIFs (exqlite) with Zig by itself; a Rust NIF it does not touch. `mdex_native` (the markdown renderer's core)
ships precompiled artifacts, and neither the gnu nor the musl one loads in that ERTS: both need glibc's
`libgcc_s.so.1` (`_dl_find_object: symbol not found`). The linux package therefore builds it from source for
`x86_64-unknown-linux-musl` with Zig as the linker:

```
MDEX_NATIVE_BUILD=1 TRINITY_NIF_TARGET=x86_64-unknown-linux-musl \
CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=$PWD/scripts/zig-cc-musl \
MIX_ENV=prod BURRITO_TARGET=linux_x86_64 mix release desktop --overwrite
```

`rust-toolchain.toml` names the musl target so rustup installs its standard library; `rustler` is a build-time
dependency for this alone. The result needs `libc.so` only (`readelf -d`), the same shape as the exqlite NIF.
macOS and Windows load the precompiled artifact for their native ERTS. Whether it loaded is not inferred from
a boot: `--smoke` prints `TRINITY_SMOKE_MARKDOWN=ok` after rendering one line through the NIF and exits 3
otherwise, and the `package` workflow's smoke step reads that line on every target.

Two things measured on the way (slice 013 NOTES.md, findings 12 to 14): Burrito reuses the payload it
extracted to `~/.local/share/.burrito/<name>_erts-<v>_<app v>` for as long as the app version stays the same,
so a local run of a new binary at the same version runs the old code until that directory is removed; and the
Burrito wrapper starts `erlexec` directly, so `RELEASE_NAME` is unset in the packaged app (the migrator no
longer keys on it).

The same holds for an upgrade on a user's machine, so a build that changes what it ships takes a new
application version. On its first start 0.1.1 unpacks into its own folder and Burrito deletes the folders of
lower versions, 0.1.0's among them (measured on Linux x86_64). It does not remove a higher one, so running an
old binary again unpacks the old version beside the new. The data directory is under neither folder, so both
versions open the same one, and only one can hold it: quit the old version before starting the new.

## FIPS mode (slice 003)

The desktop bundle above does not run in FIPS mode: its ERTS is Burrito's prebuilt one, and whether Burrito can
wrap an ERTS built with `--enable-fips` is slice 100's question. What the tree proves about the mode it proves
on the gate's `fips` job: OTP built from source with `--enable-fips` against a UBI9 container's OpenSSL, the
whole gate run with the mode on, and the algorithms the mode removes listed in the tree. `docs/fips-leg.md` has
the image, how the mode is entered, the diff, and the findings (two of them about reaching hex.pm and GitHub
from inside the mode).

## Build reproducibility, measured

Measured 2026-09-23 for the OpenSSF Best Practices criteria `build_repeatable` (silver) and
`build_reproducible` (gold), which ask whether independent parties repeating the build from the
same sources get the same bit-for-bit result. Re-runnable by anyone: **`./scripts/check_reproducible.sh`**.
A reproducibility claim that cannot be re-run by the person doubting it is not worth making.

### The release: reproducible

Two release builds, each from a removed `_build`, compared file by file across the whole release
tree:

```
$ ./scripts/check_reproducible.sh
files in the release: 4561
files differing:      4

expected, by design:
  releases/COOKIE  (a per-release secret; a fixed one would be the defect)

non-deterministic dependencies (upstream's, not this project's):
  lib/llm_db-2026.9.4/ebin/Elixir.LLMDB.Model.beam
  lib/nx-0.13.1/ebin/Elixir.Nx.Defn.Kernel.beam
  lib/req_llm-1.24.0/ebin/Elixir.ReqLLM.beam

check_reproducible: PASS - every module this project compiles is bit-for-bit identical
across two independent builds from a clean tree.
```

**All 243 modules this project compiles are byte-identical.** Three things are not, and each is a
different kind of thing, which is why the script separates them rather than reporting one number:

- `releases/COOKIE` is the Erlang distribution cookie, generated fresh per release. It is a secret
  and it is *meant* to differ; a build that produced the same cookie every time would be a security
  defect wearing reproducibility as a disguise.
- Three or four modules from `llm_db`, `nx` and `req_llm` vary between builds. The count itself
  varies between runs, which says the non-determinism is in those dependencies' compile-time code
  generation rather than in anything this project does. Nothing here can fix them; the honest
  position is to name them.

### The intermediate build tree: not reproducible, and why

`_build` before the release step is a different matter, and the difference is instructive. Two
forced `MIX_ENV=prod mix compile --force` runs leave 24 of 243 modules differing, entirely in the
`Dbgi` (debug info) and `ExCk` (compile metadata) chunks; the `Code` chunk, the executable
bytecode, is identical in all 243. Setting `ERL_COMPILER_OPTIONS=deterministic` reduces that from
24 to 18 and does not close it, because what remains is abstract code carrying map literals whose
ordering follows the atom table, which differs between two separate virtual machines.

The release is reproducible anyway, and not by accident: `mix release` strips beams by default, and
the chunks it strips are exactly the ones that varied. The project already depended on this fact
from a different direction, long before the criterion was looked at: `Trinity.CorePolicy` hashes
**stripped** beams, because a policy hash taken over unstripped ones would change without the
policy changing.

### What is not claimed

**The packaged desktop binary.** Burrito wraps the release with a launcher and embeds build-time
information, and no claim is made that two package runs produce the same bytes. That belongs with
the signed release pipeline, where reproducibility stops being an internal property and becomes
something a third party has reason to check.

**A build environment pinned for others.** Reproducibility here is measured on one machine with the
toolchain in `.tool-versions`. Making it reproducible *for an independent party* additionally
requires that party to have the same toolchain, which the FIPS container leg already demonstrates
is expressible as an image digest, but which is not yet published as the defined build environment.
