# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
defmodule Trinity.Versions do
  @moduledoc """
  The machine-readable pin list: finding M6's single source of truth.

  `VERSIONS.md`'s tables are generated from this module by `mix versions.gen`, so the prose
  cannot drift from the checked data, and `mix versions.verify` compares it against `mix.lock`.
  Neither reads the markdown: those cells hold emoji, footnotes and phrases like "decided by
  Slice 059", and a parser over them breaks on the first edit, which is when it is needed.

  ## The verification mark is derived, not remembered

  A row's ✅ means **its package is in `mix.lock` at this sha**, which `mix versions.gen`
  derives from `Mix.Dep.Lock.read/0`. A row whose package is absent keeps 🔍. The two toolchain
  rows carry ✅ on `.tool-versions` and `elixir --version` instead, since they are not hex
  packages.

  That replaces the old meaning, "someone ran `curl` against hex.pm on some date", which is
  precisely the unverifiable claim finding B3 caught wrong twice, on the two packages the OTP
  pin rested on.

  `lock: nil` marks a row that is not a single hex package: a toolchain component, an
  undecided choice, or two packages named together. Those are never ✅ by lock membership.

  ## Toolchain rows name their own pin file, added at Slice 001 line 3

  Until this slice every toolchain row was marked `✅ .tool-versions` from a hardcoded clause,
  including Rust and Zig, which that file did not carry. Each toolchain row now states its
  `:from`:

    * `{:file, path, needle}`: the pin lives in a file in the tree. `mix versions.gen` reads
      that file and marks the row from what it finds, so a row naming a file that stops
      carrying its pin fails the gate rather than keeping a stale ✅.
    * `{:command, cmd}`: no file in the tree carries this pin, and only running `cmd` can
      answer. Marked 📐, never ✅, because nothing at this sha verifies it; the measurement
      lives in the slice's PROOF.md with its exit code.

  `VersionsToolchainMarkTest` is the enforcer, and it was committed failing first.

  **Deviation from `SLICE.md`, recorded here and in NOTES.md.** The spec named `versions.exs`,
  a data file. A `.exs` data file has to be evaluated at runtime, and
  `Trinity.Credo.NoEvalOnModelOutput` forbids the whole evaluation family under `lib/`. A
  compiled module carries the same data, needs no evaluation, and is checked by the compiler.
  """

  @type source :: {:file, Path.t(), String.t()} | {:command, String.t()}
  @type row :: %{
          required(:name) => String.t(),
          required(:pin) => String.t(),
          required(:lock) => String.t() | nil,
          required(:note) => String.t(),
          optional(:from) => source()
        }
  @type table :: %{title: String.t(), kind: :toolchain | :deps, rows: [row()]}

  @toolchain [
    %{
      name: "Erlang/OTP",
      pin: "**28.5.0.6**",
      lock: nil,
      from: {:file, ".tool-versions", "erlang 28.5.0.6"},
      note:
        "The desktop build and the gate. Pinned to the newest OTP whose ERTS Burrito 1.6.0 can fetch for all three targets (macOS universal, Linux x86_64, Windows), measured by probing Burrito's artifact sources, not read from a README (ADR-0005). Was 28.5.0.5 from Slice 000. 28.5.0.6 since 2026-10-08 (owner decision D2, ADR-0014): 200 on all three; 28.5.0.7, which fixes CVE-2026-89422, is 404 on Burrito's CDN for Linux and macOS, so this runtime carries that CVE and `Trinity.TLS` holds every outbound TLS client to TLS 1.2 while it runs. `.github/workflows/otp-canary.yml` probes the CDN daily and opens the pull request that moves this pin to the container's. The packaged desktop release replaces this runtime's `ssl` and `public_key` (the row below the container's), so it does not clamp. ⚠️ Windows tracks OTP releases immediately while the other two lag a third-party CDN's build queue."
    },
    %{
      name: "Erlang/OTP (container images)",
      pin: "**28.5.0.11**",
      lock: nil,
      from: {:file, "ci/container.tool-versions", "erlang 28.5.0.11"},
      note:
        "Added 2026-10-08 (owner decision D2, ADR-0014): the OTP the hardened headless image (`ci/ironbank/`) and the FIPS leg's image (`ci/fips/Containerfile`) build from source, so it does not wait for Burrito. Moved from 28.5.0.7 to 28.5.0.8 on 2026-10-20 (slice 141), the headless release's floor (`Trinity.Toolchain`): 28.5.0.8 (released 2026-10-14) fixes CVE-2026-94200 and CVE-2026-105236 (ssl), CVE-2026-42789 (public_key) and CVE-2026-48856 (inets). Moved to 28.5.0.11 on 2026-12-29, ahead of the headless release's floor, which stays 28.5.0.8: the releases from 28.5.0.9 to 28.5.0.11 fix, among others, CVE-2026-124286 and CVE-2026-123639 (ssl), and CVE-2026-128875 and CVE-2026-133565 (erts). The source archive's SHA-256, `8a16d1cc815be6c3ae327cfafb56bc84b309334867df2cf477e6778dd215d717`, was read from the release's SHA256.txt and its asset digest and matched a download. `mix trinity.ironbank.lint` holds the manifest to this file, and this pin to the desktop's major and to no older than it."
    },
    %{
      name: "Erlang/OTP (desktop ssl and public_key)",
      pin: "**OTP-28.5.0.11**",
      lock: nil,
      from: {:file, "lib/trinity/otp_overlay.ex", ~s(@release "28.5.0.11")},
      note:
        "The source archive the desktop release's `ssl` 11.6.0.10 and `public_key` 1.20.3.8 are compiled from (ADR-0014, `Trinity.OtpOverlay`), because Burrito has no runtime that carries them. SHA-256 `8a16d1cc815be6c3ae327cfafb56bc84b309334867df2cf477e6778dd215d717`, read from the release's SHA256.txt and matched against a download. Not used once `.tool-versions` names an OTP with these versions or newer."
    },
    %{
      name: "Elixir",
      pin: "**1.20.4-otp-28**",
      lock: nil,
      from: {:file, ".tool-versions", "elixir 1.20.4-otp-28"},
      note:
        "Confirmed at Slice 000: `elixir --version` reports Elixir 1.20.4 on Erlang/OTP 28, erts-16.4.0.5. Built-in type checker is part of the gate. `boundary` 0.10.4 compiles and enforces on this pair, measured at Slice 000 (H7)."
    },
    %{
      name: "asdf",
      pin: "v0.18.0",
      lock: nil,
      from: {:command, "asdf --version"},
      note:
        "`.tool-versions` committed in Slice 000. `mise` is absent on the build machine; measured at Slice 000 G1 with `which mise asdf`. asdf cannot pin itself, so this row is a command, not a file. ⚠️ Measured at Slice 001 line 3: asdf does **not** fail on a tool it has no plugin for, a `rust 1.92.0` line is omitted from `asdf current` and `asdf install` still exits 0. A pin file entry is only a pin where a plugin exists."
    },
    %{
      name: "Rust",
      pin: "**1.95.0**",
      lock: nil,
      from: {:file, "rust-toolchain.toml", "1.95.0"},
      note:
        "Measured at Slice 001 line 3: `rustc --version` reported 1.92.0 (ded5c06cf 2025-12-08), exit 0. Pinned in `rust-toolchain.toml`, **not** `.tool-versions`: `asdf` here has no rust plugin and silently ignores a rust line, whereas `rustup show active-toolchain` reports this file as an override. See NOTES.md deviation D1. Corrected 2026-09-06: this row previously read `Rust + Tauri CLI | stable | ✅ .tool-versions`, which named a file carrying neither. Moved from 1.92.0 on 2026-12-30: `rustc --version` reports 1.95.0 (59807616e 2026-04-14), and `mdex_native` 0.4.1, which the linux package builds from source, refuses anything older."
    },
    %{
      name: "Tauri CLI",
      pin: "**2.11.4**",
      lock: nil,
      from: {:command, "_build/_tauri/bin/cargo-tauri tauri --version"},
      note:
        "Measured at Slice 001 line 3. Not on `PATH` and not pinned by any file in the tree: `ex_tauri` provisions it with `cargo install tauri-cli --version ^2 --root .` inside `_build/_tauri`, which is gitignored, so `cargo tauri --version` exits 101 on a fresh machine. 📐 rather than ✅ because nothing at this sha verifies it. The `^2` floats; 2.11.4 is what it resolved to on 2026-09-06."
    },
    %{
      name: "Zig",
      pin: "**0.16.0**",
      lock: nil,
      from: {:file, ".tool-versions", "zig 0.16.0"},
      note:
        "Measured at Slice 001 line 3: burrito 1.6.0 compares Zig for **equality**, not a range (`@zig_version_expected` in `deps/burrito/lib/burrito.ex`), and exits 1 on any other version. `zig version` reports 0.16.0, exit 0. Installed through the asdf zig plugin, added this slice. Corrected 2026-09-06: this row previously read `version required by Burrito | ✅ .tool-versions` and that file carried no zig line."
    },
    %{
      name: "FIPS leg base image (UBI9)",
      pin: "**sha256:2d21cd0f4df65ece0483d3c4469887d09070077ebef20efb9f3da67016718096**",
      lock: nil,
      from:
        {:file, "ci/fips/Containerfile",
         "registry.access.redhat.com/ubi9/ubi@sha256:2d21cd0f4df65ece0483d3c4469887d09070077ebef20efb9f3da67016718096"},
      note:
        "Added at Slice 003: the base of the FIPS build leg's image (docs/fips-leg.md), `registry.access.redhat.com/ubi9/ubi:9.9` resolved by digest on 2026-12-30 (Red Hat Enterprise Linux release 9.9, `openssl-libs 3.5.10-1.el9_9`, `openssl-fips-provider-so 3.0.7-11.el9_8`, the same `fips.so` as the 9.8 base of 2026-09-20 to 2026-12-30). The image itself is OTP built from source with `--enable-fips` against that OpenSSL (the container pin, `ci/container.tool-versions`: 28.5.0.5 until 2026-10-08, 28.5.0.7 since), plus Elixir 1.20.4; the two archives are pinned by SHA-256 in the Containerfile and the image tag is `scripts/fips_image_tag.sh` over `.tool-versions`, `ci/container.tool-versions` and the Containerfile. The FIPS provider the image runs is what the distribution ships and names; docs/fips-leg.md states what Trinity does and does not claim about it."
    },
    %{
      name: "Headless image runtime base (UBI9 micro)",
      pin: "**sha256:f9040e09c09956e5088ccecfd1fcffc0b10c30c87eef3c4e0e41bffb3c13c558**",
      lock: nil,
      from:
        {:file, "ci/headless/bases.env",
         "BASE_TAG=9.9@sha256:f9040e09c09956e5088ccecfd1fcffc0b10c30c87eef3c4e0e41bffb3c13c558"},
      note:
        "Added at Slice 130: the final stage of the hardened headless image as this project publishes it (`ci/ironbank/Dockerfile`, docs/regulated/headless-image.md), `registry.access.redhat.com/ubi9/ubi-micro` 9.9, the linux/amd64 manifest, resolved on 2026-12-30 with a Red Hat release-key signature (9.8 from Slice 130 until then). Iron Bank builds the same Dockerfile from its own registry with the tags in `ci/ironbank/hardening_manifest.yaml`."
    },
    %{
      name: "Headless image builder base (UBI9)",
      pin: "**sha256:68cb9b63bd19260a232c95dd24878dbe663b3f813b202701789698c850886cb2**",
      lock: nil,
      from:
        {:file, "ci/headless/bases.env",
         "BUILDER_TAG=9.9@sha256:68cb9b63bd19260a232c95dd24878dbe663b3f813b202701789698c850886cb2"},
      note:
        "Added at Slice 130: the builder stages of the hardened headless image (OTP from source, the release, the runtime root filesystem), `registry.access.redhat.com/ubi9` 9.9, the linux/amd64 manifest, resolved on 2026-12-30 with a Red Hat release-key signature (9.8 until then). Nothing from these stages reaches the final image except the release and the root filesystem `dnf --installroot` assembles."
    },
    %{
      name: "Image vulnerability scanner (grype)",
      pin: "**v0.119.0**",
      lock: nil,
      from:
        {:file, ".github/workflows/headless-image.yml",
         "anchore/grype:v0.119.0@sha256:8c2c9234a345577a6d321a4753aa3ee1276d8975c8452d2344a56b57733ecad3"},
      note:
        "Added at Slice 130 and chosen by measurement over Trivy 0.74.0: grype identifies the Erlang/OTP runtime inside a release from `beam.smp` and matches its advisories, which Trivy does not see at all (slice 130 NOTES, D-130-6). Pinned by image digest in the workflow, and to a release at least two weeks old when chosen."
    },
    %{
      name: "SCAP Security Guide",
      pin: "**0.1.82**",
      lock: nil,
      from: {:file, "scripts/stig_scan.sh", "ssg_version=0.1.82"},
      note:
        "Added at Slice 130: the datastream (`ssg-rhel9-ds.xml`) and DISA STIG profile OpenSCAP evaluates the headless image against, the profile Iron Bank's pipeline uses for a UBI9 image. The release zip is checked against its published SHA-512, pinned beside the version in the script."
    }
  ]

  @core [
    %{name: "phoenix", pin: "~> 1.8.13", lock: "phoenix", note: ""},
    %{
      name: "phoenix_live_view",
      pin: "~> 1.2.0",
      lock: "phoenix_live_view",
      note: "1.2 line; earlier 1.2.x flagged vulnerable on hex, do not pin lower."
    },
    %{name: "phoenix_pubsub", pin: "~> 2.1", lock: "phoenix_pubsub", note: ""},
    %{name: "bandit", pin: "~> 1.5", lock: "bandit", note: "HTTP server."},
    %{name: "ecto_sql", pin: "~> 3.13", lock: "ecto_sql", note: ""},
    %{
      name: "ecto_sqlite3",
      pin: ">= 0.0.0",
      lock: "ecto_sqlite3",
      note: "Primary DB. FTS5 available."
    },
    %{
      name: "postgrex",
      pin: ">= 0.0.0 (optional)",
      lock: "postgrex",
      note:
        "Secondary DB driver, `optional: true` so the desktop build carries none of it; compiled in only under `TRINITY_DB=postgres`, which the CI job proves. Added at Slice 010. Was one row with pgvector; pgvector keeps its own row below."
    },
    %{
      name: "pgvector",
      pin: "~> 0.4.1",
      lock: "pgvector",
      note:
        "Vectors on the Postgres path: `memories.embedding_vector vector(384)` under an HNSW cosine index, searched by `Trinity.Memory.VectorStores.Pgvector` (Slice 032). The postgres job runs on the `pgvector/pgvector:pg17` image. Split from the postgrex row at Slice 010."
    },
    %{
      name: "oban",
      pin: "~> 2.24",
      lock: "oban",
      note:
        "Uses `Oban.Engines.Lite` on SQLite and `Oban.Engines.Basic` on Postgres (the adapter is compile time, ADR-0002, so the engine is too). ⚠️ Oban Pro Workflows/Smart engine are Postgres-only. Added at Slice 050 (2.24.1 measured on hex.pm 2026-09-22, Apache-2.0)."
    },
    %{
      name: "sbom",
      pin: "~> 0.11",
      lock: "sbom",
      note:
        "CycloneDX software bill of materials, generated by the gate from mix.lock (`mix sbom.cyclonedx`). Maintained by erlef, the Erlang Ecosystem Foundation; BSD-3-Clause, CC0-1.0, MIT and Apache-2.0; 0.11.0 measured on hex.pm 2026-09-23, released 2026-09-22. Dev and test only: it ships in no artifact, and the gate validates its output, so a defect in it fails the build rather than producing a quietly wrong bill. Added at Slice 002."
    },
    %{
      name: "luerl",
      pin: "~> 1.5",
      lock: "luerl",
      note:
        "Lua 5.3 implemented in Erlang, for the in-VM sandbox: a skill's script runs inside this node with no OS process, no file handle and no socket. Apache-2.0, **no dependencies of its own**; 1.5.1 measured on hex.pm 2026-09-24, released 2025-12-03. `:luerl_sandbox` is a module of this package and not a package of its own, which slice 110's SLICE.md assumed wrongly. Its `max_reductions` is polled with a 100 ms sleep between checks, so it cannot bound a tight loop below tens of millions of reductions; Trinity runs the interpreter under its own process with `max_heap_size` and a timeout instead, and reports reductions as a statistic (slice 110 NOTES F1). Added at Slice 110."
    },
    %{
      name: "stream_data",
      pin: "~> 1.4",
      lock: "stream_data",
      note:
        "Property-based testing: generated input for `test/property`. Apache-2.0; 1.4.0 measured on hex.pm 2026-09-24, released 2026-07-14. Test only, so it ships in no artifact. Elixir has no focused fuzzing library and property-based testing is what the OpenSSF gold criterion `dynamic_analysis` accepts in its place, which is why this is a dependency rather than a habit. Added at Slice 004."
    },
    %{
      name: "jose",
      pin: "~> 1.11",
      lock: "jose",
      note:
        "JOSE (JWK, JWS, JWKS) over OTP's crypto, for the MCP resource server's token validation and the personal profile's embedded authorization server. MIT; 1.11.12 measured on hex.pm 2026-09-22. Not joken, a layer over it this tree does not need. Added at Slice 062."
    },
    %{
      name: "oidcc",
      pin: "~> 3.9",
      lock: "oidcc",
      note:
        "OpenID Connect relying party for the web pages' login (`TrinityWeb.Auth.OIDC`): authorization code with PKCE S256, `state`, `nonce`, ID token validation. EEF Security WG, OpenID Certified; Apache-2.0. 3.9.0 measured on hex.pm 2026-10-08, released 2026-08-30; it fixes CVE-2026-75759 (GHSA-533g-4vf3-xwrj, high: an encrypted but unsigned ID token was accepted, affected >= 3.2.0-beta.1 and < 3.9.0), so the floor is 3.9 and a test asserts it. Brings `telemetry_registry` 0.3.2 (Apache-2.0). Added at Slice 136."
    },
    %{
      name: "oidcc_plug",
      pin: "~> 0.5.1",
      lock: "oidcc_plug",
      note:
        "Plugs over oidcc for the login's redirect and callback. Apache-2.0. 0.5.1 measured on hex.pm 2026-10-08, released 2026-08-04; 0.5.0 fixed CVE-2026-66884 (GHSA-fg66-w5gp-22cr, state check broken) and CVE-2026-66883 (GHSA-w5r8-m75h-98fc, user agent binding inert) and is itself retired on hex.pm (invalid igniter requirement), so the floor is 0.5.1 and a test asserts it. Ships no LiveView `on_mount`; `TrinityWeb.Auth` is that. Added at Slice 136."
    },
    %{
      name: "oban_web",
      pin: "~> 2.13",
      lock: "oban_web",
      note:
        "The Oban dashboard, a LiveView mounted at /oban (dev, and behind `config :trinity, :oban_web, true` elsewhere). Apache-2.0 on hex.pm since the 2.12 line (2.13.0 measured 2026-09-22); the plan of 2026-09-05 wrote it in when it was commercial. Added at Slice 050."
    },
    %{name: "req", pin: "~> 0.5", lock: "req", note: "HTTP client."},
    %{
      name: "req_llm",
      pin: "~> 1.22",
      lock: "req_llm",
      note:
        "Provider layer (streaming, tools, structured output, usage). ⚠️ The pin was `~> 1.10` against a recorded latest of 1.10.0; the real latest was twelve minors ahead. Check event shapes against the current version at Slice 011, not against this file's prose. Added at Slice 011."
    },
    %{
      name: "beam_mcp",
      pin: "~> 1.0.2",
      lock: "beam_mcp",
      note:
        "MCP server core, Apache-2.0, ADR-0007 decision 5 (owner decision 2026-09-08, recorded 2026-09-20). 0.9.0 on hex.pm (2026-09-22): the :server seam on both transports and the core server as a named behaviour, which slice 061's wrapper implements; standing before 1.0.0. Bumped 2026-10-08 to 0.10.1 (2026-09-26), a security patch: `mix hex.audit` refused 0.9.0 for EEF-CVE-2026-88257 (nested schema constraints advertised, not enforced) and EEF-CVE-2026-104634 (JSON booleans and null reached dispatch as strings); 0.10.0 changed copy and CI only, and the pin excluded it. Bumped 2026-12-29 to 1.0.2, a security patch: `mix hex.audit` refused 0.10.1 for EEF-CVE-2026-118892 (HTTP/2 request bodies of 1-byte DATA frames use memory far above the body cap, fixed in 1.0.1) and EEF-CVE-2026-129345 (unbounded size of argument-validation refusals, fixed in 1.0.2). One change a client sees: a tool result written as text is one line of JSON, not indented. Server side only: the client, MRTR and OAuth are Trinity's, above it. Added at Slice 059, bumped at 061. The earlier candidate list (anubis_mcp, fastest_mcp, gen_mcp) is history."
    },
    %{
      name: "jido",
      pin: "not used (ADR-0009, decided 2026-09-20)",
      lock: nil,
      note:
        "Measured at the Slice 012 checkpoint and not adopted: the agent runtime duplicates PubSub, Oban and the gateways and adds a second tool executor; the action shape is written in-tree at Slice 020 with `jsv` for its schemas. The row stays so the decision is visible where a reader would look for the package."
    },
    %{name: "jason", pin: "~> 1.2", lock: "jason", note: ""},
    %{
      name: "boundary",
      pin: "~> 0.10",
      lock: "boundary",
      note:
        "Compile-time module dependency enforcement. Measured at Slice 000: it compiles and enforces on Elixir 1.20.4 / OTP 28, and it reports violations as **warnings**, so it enforces only while `--warnings-as-errors` is on the compile step. ⚠️ No release since 2024-09-25."
    },
    %{
      name: "nimble_options",
      pin: "~> 1.1",
      lock: "nimble_options",
      note: "Config validation for behaviours."
    }
  ]

  @memory [
    %{
      name: "nx",
      pin: "~> 0.13.1",
      lock: "nx",
      note:
        "Tensors for the local embedder (Slice 032). The 0.13 line, not 1.0.0 (2026-09-10): bumblebee 0.7.1 accepts `~> 0.12 or ~> 0.13` and has no release for 1.0. Measured at Slice 032: docs/perf.md."
    },
    %{
      name: "exla",
      pin: "~> 0.13.1",
      lock: "exla",
      note:
        "The XLA backend the serving compiles to (Slice 032); precompiled for x86_64 and aarch64 Linux and macOS, none for Windows (not declared on a Windows host; the tier is off there). Declared `runtime: false` and carried by the release in `:load` mode, started on demand by `Trinity.Memory.Embedders.Bumblebee.exla/0`: its NIF does not load in Burrito's Linux ERTS (NOTES finding 2). The XLA shared library is 463 MB on disk: docs/perf.md. Pulls `xla` 0.10.0 and `fine`."
    },
    %{
      name: "bumblebee",
      pin: "~> 0.7.1",
      lock: "bumblebee",
      note:
        "`all-MiniLM-L6-v2` embeddings through `Trinity.Memory.Embedders.Bumblebee` (Slice 032); Whisper later. Pulls `axon` 0.8.1 and `tokenizers` 0.5.1 (a precompiled Rust NIF)."
    },
    %{
      name: "sqlite_vec",
      pin: "not used (decided at Slice 032, 2026-09-21)",
      lock: nil,
      note:
        "Vectors in SQLite. Its only release (0.1.0, 2024-11-19) requires `nx ~> 0.9` and cannot sit in a tree with nx 0.13; R11's trigger fired and the owner chose brute force in Elixir over the persona's semantic rows (`Trinity.Memory.VectorStores.Brute`, docs/02: fine to about 10^5) with pgvector on the Postgres path. The row stays so the decision is visible where a reader would look for the package."
    },
    %{
      name: "hnswlib",
      pin: "~> 0.1.10",
      lock: "hnswlib",
      note:
        "⚠️ Pre-1.0 (0.1.10, 2026-09-17, active). The scale option after brute force; not yet a dependency, the slice that measures brute force past 10^5 rows adds it."
    }
  ]

  @tools [
    %{
      name: "muontrap",
      pin: "~> 2.0",
      lock: "muontrap",
      note:
        "The shell tool's process wrapper (`Trinity.Tools.Shell.Run`, Slice 022): a C port, SIGTERM then SIGKILL, the child dies with the port. Read against 2.0.0 at Slice 022: `cmd/3` takes `:timeout` (SIGTERM at expiry, `:timeout` as the status), `:delay_to_sigkill`, `:cd`, `:env`, optional cgroup v2 limits. ⚠️ POSIX only: declared in mix.exs on a Unix host alone; the shell tool is unavailable on Windows (NOTES.md, the Windows decision)."
    },
    %{
      name: "floki",
      pin: "~> 0.38",
      lock: "floki",
      note:
        "HTML to text for `web_fetch` (Slice 022): script, style, nav, header, footer and aside dropped, the body's text taken."
    },
    %{
      name: "yaml_elixir",
      pin: "~> 2.12",
      lock: "yaml_elixir",
      note:
        "SKILL.md frontmatter (`Trinity.Skills.Parser`, Slice 040), over `yamerl` 0.10.0. Was in the lock as sobelow's dependency; declared at 040. Checked against hex.pm 2026-09-21: 2.12.2 (2026-05-30)."
    },
    %{
      name: "file_system",
      pin: "~> 1.1",
      lock: "file_system",
      note:
        "The skill roots' watcher (`Trinity.Skills.Registry`, Slice 040): inotify on Linux (needs the `inotifywait` executable; polls once a second without it), fsevents on macOS, the Windows backend there. Was in the lock as phoenix_live_reload's dependency; declared at 040. Checked against hex.pm 2026-09-21: 1.1.1 (2025-09-08)."
    },
    %{
      name: "luerl (+ sandbox)",
      pin: "latest",
      lock: nil,
      note: "Slice 110 only. Two packages, so no single lock key."
    },
    %{
      name: "burrito",
      pin: "~> 1.6",
      lock: "burrito",
      note:
        "⚠️ ERTS availability drives the OTP pin, and Slice 000 measured it: only the OTP 28 line is fetchable for macOS and Linux. Corrected 2026-09-05: this row previously read `~> 1.5 / 1.5.0 ✅`; that mark was not measured. Added at Slice 001."
    },
    %{
      name: "ex_tauri",
      pin: "~> 0.2",
      lock: "ex_tauri",
      note:
        "⚠️ Declares `otp_release: \"~> 27.0\"`, and Slice 000's probe refutes the reason it gives: OTP 28 macOS universal returns 200 and OTP 27 returns 404. Whether it runs on the pinned OTP is Slice 001's first measurement. ⚠️ 439 downloads all-time, so the ADR-0004 fallback matrix carries real weight."
    },
    %{
      name: "nostrum",
      pin: "~> 0.10",
      lock: "nostrum",
      note:
        "Discord. ⚠️ No release in roughly 18 months. R11's trigger already fires. Check intents and components against the current gateway before Slice 072."
    },
    %{
      name: "telegex",
      pin: "**not pinned**",
      lock: nil,
      note:
        "Telegram. ⚠️ The latest release on hex is a release candidate, roughly two years old, and this file's own rule forbids pinning an `-rc`. Alternative: ex_gram. Slice 071 decides with the measurement."
    },
    %{
      name: "phoenix_streamdown",
      pin: "not used (measured at Slice 013, 2026-09-20)",
      lock: nil,
      note:
        "Streaming markdown renderer for LiveView. Measured at Slice 013: 1.0.0-beta.4 (2026-05-03) was still the latest release with no stable behind it, and this file's own rule forbids a pre-release. It is 801 lines over `mdex`, whose own `streaming: true` option completes fragments; the rest is a rendering rule Slice 013 keeps anyway. The row stays so the decision is visible where a reader would look for the package."
    },
    %{
      name: "mdex",
      pin: "~> 0.13",
      lock: "mdex",
      note:
        "Markdown renderer for the chat (`TrinityWeb.Markdown`), streaming fragments completed by its `streaming: true` option, raw HTML omitted (`unsafe: false`) and the default sanitizer on top. Added at Slice 013 after the measurement in its NOTES.md: `earmark` 1.4.49 is retired on hex with an open XSS advisory (EEF-CVE-2026-48591), which the gate refuses. ⚠️ A Rust NIF (`mdex_native`): the first in the bundle. Measured at Slice 013 (NOTES finding 13): neither precompiled artifact loads in Burrito's musl ERTS on Linux, so the linux package builds it from source for musl with Zig as the linker (`rustler` below, `scripts/zig-cc-musl`, the three settings in config/config.exs); macOS and Windows load the precompiled artifact. The `--smoke` path prints whether it rendered, and the `package` workflow reads that line on every target."
    },
    %{
      name: "jsv",
      pin: "~> 0.23",
      lock: "jsv",
      note:
        "JSON Schema (2020-12) validation of tool arguments in `Trinity.Tools.Schema`, with `cast: false` so a malformed call is refused and never repaired (docs/07). Was transitive through req_llm; direct since Slice 020 because a module of ours calls it (ADR-0009: Trinity's own tool behaviour, jsv for its schemas)."
    },
    %{
      name: "jcs",
      pin: "~> 0.2",
      lock: "jcs",
      note:
        "RFC 8785 canonical JSON, under every approval fingerprint (`Trinity.Permissions.Fingerprint`, Slice 021) and, at 024, under the receipts' signed payload. Chosen at Slice 021: it matches the RFC's own example vector byte for byte on this OTP, and `test/trinity/permissions/fingerprint_test.exs` keeps that vector so a release that stops matching fails the gate. ⚠️ Pre-1.0, released 2025-03-31 with nothing since (R11's trigger). The alternative, `rfc8785` 1.0.0, refuses OTP 28 and waits on the OTP pin."
    },
    %{
      name: "rustler",
      pin: "~> 0.38",
      lock: "rustler",
      note:
        "Build time only (`runtime: false`): what `rustler_precompiled` needs to compile `mdex_native` from source when `MDEX_NATIVE_BUILD=1`, which the linux package sets (owner decision 2026-09-20, Slice 013 NOTES finding 14). Nothing in the tree calls it."
    }
  ]

  # Brought in by `mix phx.new` at Slice 000. They are direct dependencies of this project, so
  # they belong in the pin list: `mix versions.verify` reports any direct dep in mix.exs with no
  # row here, which is how this group was found rather than remembered.
  @scaffold [
    %{
      name: "phoenix_ecto",
      pin: "~> 4.5",
      lock: "phoenix_ecto",
      note: "Ecto integration for Phoenix. Scaffold."
    },
    %{name: "phoenix_html", pin: "~> 4.1", lock: "phoenix_html", note: "HTML helpers. Scaffold."},
    %{
      name: "phoenix_live_dashboard",
      pin: "~> 0.8.3",
      lock: "phoenix_live_dashboard",
      note: "Runtime dashboard. Slice 090 surfaces it."
    },
    %{
      name: "phoenix_live_reload",
      pin: "~> 1.2",
      lock: "phoenix_live_reload",
      note: "Dev only. Scaffold."
    },
    %{name: "esbuild", pin: "~> 0.10", lock: "esbuild", note: "JS bundling, dev only. Scaffold."},
    %{
      name: "tailwind",
      pin: "~> 0.5",
      lock: "tailwind",
      note: "CSS, dev only. Scaffold. Slice 013 decides the design language on top of it."
    },
    %{
      name: "heroicons",
      pin: "v2.2.0 (github, sparse)",
      lock: nil,
      note: "Icon set, fetched from git rather than hex, so it has no lock key. Scaffold."
    },
    %{
      name: "daisyui",
      pin: "v5.5.20 (github, sparse)",
      lock: nil,
      note:
        "Component classes, fetched from git rather than hex, so it has no lock key. Scaffold."
    },
    %{name: "gettext", pin: "~> 1.0", lock: "gettext", note: "Translations. Scaffold."},
    %{
      name: "dns_cluster",
      pin: "~> 0.2.0",
      lock: "dns_cluster",
      note: "Node discovery. Unused until a clustered deployment exists."
    },
    %{
      name: "telemetry_metrics",
      pin: "~> 1.0",
      lock: "telemetry_metrics",
      note: "Metric definitions. Slice 090 consumes them."
    },
    %{
      name: "telemetry_poller",
      pin: "~> 1.0",
      lock: "telemetry_poller",
      note: "VM measurements. Slice 090 consumes them."
    }
  ]

  @dev [
    %{
      name: "credo",
      pin: "~> 1.7",
      lock: "credo",
      note: "`--strict` in the gate; hosts the eval-family check."
    },
    %{name: "mox", pin: "~> 1.2", lock: "mox", note: "Mocks for every behaviour."},
    %{name: "mix_audit", pin: "~> 2.1", lock: "mix_audit", note: "`mix deps.audit`."},
    %{
      name: "sobelow",
      pin: "~> 0.15",
      lock: "sobelow",
      note:
        "Phoenix security lint. Blocking in the gate with a committed `--skip` list (M5). ⚠️ Its skip fingerprint embeds the file AND line, so an edit above a finding invalidates the skip; reasons live in `.sobelow-skips.reasons`."
    },
    %{name: "ex_doc", pin: "~> 0.38", lock: "ex_doc", note: "Docs."},
    %{name: "lazy_html", pin: "(transitive via LiveView test)", lock: "lazy_html", note: ""}
  ]

  @doc "Toolchain pins: the things `.tool-versions` fixes. Never hex packages."
  @spec toolchain() :: [row()]
  def toolchain, do: @toolchain

  @doc "Dependency pins that `mix.lock` must satisfy once the slice that adds them has run."
  @spec deps() :: [row()]
  def deps, do: @core ++ @scaffold ++ @memory ++ @tools ++ @dev

  @doc """
  Every table `VERSIONS.md` renders, in order.

  `:toolchain` rows are marked from `.tool-versions`; `:deps` rows are marked from `mix.lock`.
  """
  @spec tables() :: [table()]
  def tables do
    [
      %{
        title: "Toolchain: each row names its own pin file or command",
        kind: :toolchain,
        rows: @toolchain
      },
      %{title: "Core libraries", kind: :deps, rows: @core},
      %{title: "Phoenix scaffold, added at slice 000", kind: :deps, rows: @scaffold},
      %{title: "Memory and ML", kind: :deps, rows: @memory},
      %{title: "Tools, sandbox and desktop", kind: :deps, rows: @tools},
      %{title: "Dev and quality", kind: :deps, rows: @dev}
    ]
  end
end
