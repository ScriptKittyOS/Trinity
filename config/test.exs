# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
# Slice 020: the test tools, and the toolset the core ones belong to. AC1's one config line
# is the `modules:` entry; a tool module in test/support plus this line is the whole change.
config :trinity, :tools,
  modules: [
    Trinity.TestTools.Echo,
    Trinity.TestTools.Sleep,
    Trinity.TestTools.Crash,
    Trinity.TestTools.Big,
    Trinity.TestTools.WriteNote,
    # Slice 022: the core tools beside the test ones (this key replaces config.exs's list).
    Trinity.Tools.FS.Read,
    Trinity.Tools.FS.Write,
    Trinity.Tools.FS.Edit,
    Trinity.Tools.FS.List,
    Trinity.Tools.FS.Glob,
    Trinity.Tools.FS.Grep,
    Trinity.Tools.Web.Fetch,
    Trinity.Tools.Web.Search,
    # Slice 031: full-text search over past messages.
    Trinity.Tools.SessionSearch,
    # Slice 032: hybrid recall.
    Trinity.Tools.Recall,
    # Slice 040: the skills' progressive disclosure.
    Trinity.Skills.Tools.List,
    Trinity.Skills.Tools.View,
    Trinity.Skills.Tools.File,
    # Slice 041: proposals and learning, staged for approval.
    Trinity.Skills.Tools.Manage,
    Trinity.Skills.Tools.Learn,
    # Slice 030: the always-on memory tiers.
    Trinity.Tools.Memory,
    Trinity.Tools.Shell.Run,
    # Slice 080: delegation to a child session.
    Trinity.Tools.Delegate,
    # Slice 110: a Lua script in the in-VM sandbox.
    Trinity.Sandbox.Tool
  ],
  toolsets: %{
    core: ["echo", "sleep", "crash", "big", "write_note"],
    fs: ["fs_read", "fs_write", "fs_edit", "fs_list", "fs_glob", "fs_grep"],
    web: ["web_fetch", "web_search"],
    shell: ["shell"],
    # Slice 080: delegation is its own toolset, so a persona can be given subagents without
    # being given a shell, and vice versa.
    subagents: ["delegate"],
    # Slice 031: search over past conversations.
    memory: ["session_search", "recall", "memory"],
    # Slice 040: the skill tools.
    skills: ["skills_list", "skill_view", "skill_file", "skill_manage", "learn"]
  },
  timeout_ms: 2_000

# Slice 022: the web search provider in tests is the fake; the tests' roots are set per test.
config :trinity, :web,
  search_provider: Trinity.Tools.Web.SearchProvider.Fake,
  resolver: {Trinity.FakeWeb, :resolve}

# Slice 021: requests expire fast enough for AC6 to watch, and a session grant lasts an hour.
config :trinity, :permissions, expiry_ms: 1_000, session_grant_ms: 3_600_000

# Slice 012: sessions hibernate and stop quickly in tests so AC8 is observable in seconds.
config :trinity, :sessions, idle_hibernate_ms: 200, idle_stop_ms: 60_000

# Slice 011: the registry in tests is the scripted fake plus a Mox mock; the live tests set
# their own entries from the environment at runtime.
config :trinity, :llm,
  default_model: "fake:chat",
  providers: %{fake: Trinity.LLM.Providers.Fake, mock: Trinity.LLM.ProviderMock},
  retry: [attempts: 3, base_ms: 1],
  models: [
    %{
      id: "fake:chat",
      provider: :fake,
      model: "chat",
      caps: [:stream, :tools, :json],
      price: %{input: 1.0, output: 2.0},
      # A small window so a long fake conversation crosses the thresholds. The number is a balance
      # and both sides of it are measured, because the first version of this comment was written
      # when it was not.
      #
      # **Below** it: the tool definitions are in every request and cannot be compacted away. That
      # comment said "the fourteen tools' schemas alone are about 1,140 estimated tokens"; there are
      # now 24 tools at 3,516 tokens, and at a 6,000 window (soft 4,200) the baseline request had
      # reached 4,228. Every session was therefore over the soft threshold before anyone said
      # anything, so an ordinary two-turn test spent a scripted model response on a compaction and
      # failed somewhere unrelated. Registering one tool at slice 110 is what crossed it.
      #
      # **Above** it: `Trinity.Memory.CompactionTest` needs a 200-turn conversation to exceed the
      # soft threshold, and its naive prompt measures 9,298 tokens, so the soft threshold has to
      # stay below that.
      #
      # 10,000 puts soft at 7,000: the tool surface is half of it rather than 84%, there is room for
      # a conversation, and 9,298 still crosses it. Re-measure both numbers before changing this,
      # rather than adjusting it until the suite goes green.
      context_tokens: 10_000
    },
    %{
      id: "fake:embed",
      provider: :fake,
      model: "embed",
      caps: [:embed, {:embed_dim, 8}],
      price: %{input: 0.5, output: 0.0}
    },
    %{
      id: "mock:chat",
      provider: :mock,
      model: "chat",
      caps: [:stream, :tools],
      price: %{input: 0.0, output: 0.0}
    }
  ]

# Slice 010: the data-dir lock takes a temporary directory in tests, so a test run never
# contends with a running Trinity on the same machine, and two test runs at once do contend,
# which is the property under test.
config :trinity, Trinity.DataDir.Lock,
  dir:
    Path.join(System.tmp_dir!(), "trinity-test-lock-#{System.get_env("MIX_TEST_PARTITION", "0")}")

# Slice 010: the pool has one connection (config/config.exs), so the sandbox hands every test
# the same connection and concurrent writers in a test queue on it exactly as they do in
# production. Tests that touch the Repo are not `async: true` for that reason.
if System.get_env("TRINITY_DB") == "postgres" do
  config :trinity, Trinity.Repo,
    url: System.get_env("DATABASE_URL") || raise("TRINITY_DB=postgres needs DATABASE_URL"),
    pool_size: 10,
    pool: Ecto.Adapters.SQL.Sandbox,
    # Slice 032: pgvector's `vector` type.
    types: Trinity.Repo.PostgrexTypes,
    # Slice 032: the sandbox shares one connection with every process a test starts, and
    # DBConnection sheds load (refuses checkouts) when the queue stays over `queue_target`
    # for `queue_interval`. The 100-session and 20-writer tests queue that hard on the
    # postgres job's runner, more so once each turn also runs the retriever (runs 35610164189
    # and 35610171809); a queue that is long on purpose should wait, not shed.
    queue_target: 5_000,
    queue_interval: 30_000

  # Slice 024: the receipts Repo shares the Postgres database (its own migrations table).
  config :trinity, Trinity.Repo.Receipts,
    url: System.get_env("DATABASE_URL"),
    pool_size: 10,
    pool: Ecto.Adapters.SQL.Sandbox,
    queue_target: 5_000,
    queue_interval: 30_000
else
  # Slice 050: two connections, not one. At boot the sandbox is still in auto mode and the
  # first long-lived process to query holds a connection until it exits; Oban verifies its
  # migration at start through a raw checkout (`unboxed_run`) and waited 90 s on the one
  # connection (run of 2026-09-22). Every test still shares its owner's single connection
  # with every process it starts (shared mode), so 010's "writers queue on one connection"
  # holds within a test; the second serves the boot-time check alone.
  # `busy_timeout` raised above the shipped 5 s (config/config.exs), for the same reason the
  # Postgres branch above raises `queue_target`: a writer queued behind another on purpose should
  # wait, not fail. DBConnection's queue settings govern checkouts; SQLite's own lock contention
  # is governed by this. Five seconds is right for a desktop application and short for a suite
  # that deliberately runs fifty concurrent conversations (slice 070 AC7) on a loaded shared
  # runner, where it produced an intermittent `Database busy` that never appeared locally, in a
  # different test each time - the signature of contention rather than of a defect in whichever
  # test lost. The shipped value is unchanged and is still guarded by
  # test/trinity/repo_config_test.exs, which reads it from the file rather than from this
  # override.
  #
  # Measured afterwards and recorded here rather than left implied: raising this did **not** stop
  # the intermittent failure (run 35889922107 failed on the very commit that raised it, while the
  # pull-request run on the same commit passed). SQLite returns SQLITE_BUSY immediately, without
  # consulting the busy handler, when a connection holding a read transaction tries to upgrade to
  # a write while another connection holds the write lock, because waiting there could deadlock.
  # No timeout affects that path. The raise is kept because it does help ordinary lock waiting,
  # but it is not the fix for what is recorded as R26 in docs/06-risk-register.md.
  #
  # And the line below does not reach a sandboxed test at all, which is worth knowing before
  # trusting it. `Ecto.Adapters.SQL.Sandbox.post_checkout/3` begins each test's transaction with
  # `handle_begin([mode: :transaction] ++ opts, ...)`, and `Exqlite.Connection` resolves the mode
  # as `Keyword.get(options, :mode, state.default_transaction_mode)`, so the explicit option wins
  # over this setting and `:transaction` is a plain DEFERRED `BEGIN`. Every sandboxed test is
  # therefore a DEFERRED transaction, and one that reads before it writes is on R26's unguarded
  # upgrade path with no timeout able to help. `default_transaction_mode` below still governs the
  # transactions the application itself opens, which is why it stays.
  # `test/trinity/repo/sandbox_transaction_mode_test.exs` asserts both dependency lines so this
  # paragraph fails rather than rots.
  config :trinity, Trinity.Repo,
    database: Path.expand("../trinity_test.db", __DIR__),
    pool: Ecto.Adapters.SQL.Sandbox,
    pool_size: 2,
    queue_target: 5_000,
    queue_interval: 30_000,
    busy_timeout: 30_000,
    # Slice 005, closing R26. A DEFERRED transaction takes no lock at BEGIN and starts as a reader;
    # at its first write it tries to upgrade, and if another connection has written since, SQLite
    # returns SQLITE_BUSY **without invoking the busy handler**, because blocking there risks
    # deadlock. `busy_timeout` above cannot reach that path, which is why raising it from 5 s to
    # 30 s changed nothing. IMMEDIATE takes the write lock at BEGIN, where the handler is allowed to
    # wait. `test/trinity/repo/sqlite_transaction_mode_test.exs` drives both sequences and asserts
    # the difference rather than describing it.
    default_transaction_mode: :immediate

  config :trinity, Trinity.Repo.Receipts,
    database: Path.expand("../trinity_test_receipts.db", __DIR__),
    pool: Ecto.Adapters.SQL.Sandbox,
    queue_target: 5_000,
    queue_interval: 30_000,
    busy_timeout: 30_000,
    default_transaction_mode: :immediate
end

# We don't run a server during test. If one is required,
# you can enable the server option below.
# Slice 001 line 5. The endpoint serves in :test, on an ephemeral loopback port.
#
# `server: false` was the generator's default and it is right for controller tests, which go
# through the plug pipeline without a socket. It is wrong for the one thing this slice has to
# establish: `Trinity.Smoke` asks the endpoint which port it actually bound, and against a
# non-serving endpoint that question returns `{:error, :no_server_found}`: a red at an
# earlier fault than the claim, which under docs/03's rules of evidence demonstrates nothing.
#
# `port: 0` is the same ephemeral bind the packaged binary uses, so the test exercises the
# real path rather than a fixed 4002 that a second run or a stray process can take. Nothing
# here reaches the network: `Trinity.NetworkGuard` blocks outbound connections and a loopback
# listen is not one.
config :trinity, TrinityWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 0],
  secret_key_base: "PAlioLgquSvnIrD4YjwqUt4LEP1x1E5d56Z7KY/QhgmyRUFR9ynpk3oz/hITAYwN",
  server: true

# Slice 136: the suite binds the loopback, so the web pages run in `:none` unless a test says
# otherwise (those tests are synchronous and put their own `:web_auth`). `www.example.com` is the
# Host `Phoenix.ConnTest.build_conn/0` sends; it is the suite's configured host for the Host
# allow-list, as `PHX_HOST` is a deployment's. The OIDC tests run their issuer on a loopback
# port over plain HTTP, which oidcc refuses unless told; nothing outside this file tells it.
config :trinity, :web_auth,
  extra_hosts: ["www.example.com"],
  allow_unsafe_http: true,
  idle_timeout_ms: 1_800_000,
  absolute_timeout_ms: 43_200_000,
  token_rate_window_ms: 2_000

# Slice 090: the LiveDashboard routes are compiled in the test environment too. They are
# `compile_env`-gated and were dev-only, which meant the custom sessions page had no test and no
# way to be screenshotted without running a dev server against a dev database. A route that exists
# only in the environment nothing tests is a route that breaks quietly.
config :trinity, dev_routes: true

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Slice 024: the receipt signing key and registry for the suite live under the project's
# ignored tmp/, never in the data directory of the machine running the tests.
# Slice 026: the forwarder's timer is off in the suite. A background drain racing an assertion
# about queue depth is a flaky test about nothing; `Trinity.Receipts.Forwarder.drain/0` is called
# explicitly where a test wants a pass to happen.
config :trinity, :receipts,
  keys_dir: Path.expand("../tmp/test_keys", __DIR__),
  forward_interval_ms: 0

# Slice 135: the secrets directory for the suite, under the project's ignored tmp/ and per test
# partition, never the machine's own. A test that needs the release layout sets
# TRINITY_SECRETS_DIR, which wins over this.
config :trinity,
  secrets_dir:
    Path.expand("../tmp/test_secrets-#{System.get_env("MIX_TEST_PARTITION", "0")}", __DIR__)

# Slice 135: the boot migration moves secrets out of a data directory, and is off for the suite; the boot-node test turns it on in a child with its own data directory.
config :trinity, Trinity.Secrets.Migration, enabled: false

# The suite's data directory (`Trinity.Paths.data_dir/0`: file backups, and whatever else a test
# writes there) is under the project's ignored tmp/, never the machine's own. XDG_DATA_HOME moves
# it on Linux and APPDATA on Windows; on macOS it follows HOME, which is left alone. A VM the
# suite spawns inherits the marker, so the data directory its caller gave it stands.
if System.get_env("TRINITY_TEST_DATA_HOME") == nil do
  data_home =
    Path.expand("../tmp/test_data-#{System.get_env("MIX_TEST_PARTITION", "0")}", __DIR__)

  System.put_env(
    Map.new(["TRINITY_TEST_DATA_HOME", "XDG_DATA_HOME", "APPDATA"], &{&1, data_home})
  )
end

# Slice 032: the suite embeds with the deterministic fake; nothing leaves the machine and no
# model is needed.
config :trinity, :memory, embedder: :fake, observer: false

# Slice 040: the suite's skill roots are fixtures; the user root is a directory a test may
# point elsewhere with `Application.put_env` and a rescan.
config :trinity, :skills,
  bundled_dir: Path.expand("../test/support/fixtures/skills/bundled", __DIR__),
  user_dir: Path.expand("../test/support/fixtures/skills/user", __DIR__),
  # Slice 041: staged changes go under a scratch pending root; a test that promotes points
  # user_dir at a temporary directory first.
  pending_dir: Path.join(System.tmp_dir!(), "trinity-test-pending-skills"),
  watch: true,
  # The shipped poll is every second (lib/trinity/skills/registry.ex) and it compares mtimes at
  # one-second resolution, so its worst case is about two seconds, which is the whole of slice
  # 040 AC3's bound. With no margin, the test asserting that bound failed intermittently on a
  # loaded runner while the watcher was behaving exactly as designed. A shorter interval here
  # leaves the mechanism under test, the fs_poll backend over mtimes, and takes the runner's
  # scheduler out of the measurement. The shipped default is unchanged.
  # One backend everywhere, so slice 040 AC3 measures the same mechanism on every machine. The
  # gate's runners have no `inotifywait` and already take this path; a developer box takes the
  # native one, and takes it badly when the machine is at its inotify instance ceiling, where the
  # watch is never established and no edit ever arrives.
  poll: true,
  poll_interval_ms: 100,
  index_tokens: 338

# Slice 060: no MCP client boots from rows in the suite (each test starts the clients it
# needs); a short backoff so the reconnect test runs in seconds.
config :trinity, :mcp_boot, false
config :trinity, :mcp_client, backoff_ms: 50, max_backoff_ms: 400, connect_timeout: 5_000

# Slice 050: Oban runs nothing on its own in the suite; each test drives its jobs.
config :trinity, Oban, testing: :manual
# Slice 050: the dashboard route is mounted in the suite so its mount is a test.
config :trinity, :oban_web, true

# Slice 004: how many generated cases each property runs. The default of 100 is what the gate runs
# on every commit, because the gate has to stay fast enough that nobody is tempted to skip it. A
# property is only worth as much as the space it covered, so before trusting one, run it wider:
#
#     TRINITY_PROPERTY_RUNS=20000 mix test test/property --timeout 900000
#
# The `--timeout` is not optional at that width: ExUnit's per-test limit is 60 s and a property is
# one test however many cases it runs, so a wide run without it fails with TimeoutError, which
# looks exactly like a property violation in the summary and is not one. Measured: 20,000 runs of
# the validator properties take about 356 s.
#
# ExUnit prints the seed on every run and `stream_data` shrinks a failure to a minimal case, so a
# counter-example found at 20,000 runs is reproducible with that seed at any width.
config :stream_data,
  max_runs: String.to_integer(System.get_env("TRINITY_PROPERTY_RUNS") || "100")

# Slice 100: the suite runs on no desktop shell, and its settings file lives under the project's
# ignored tmp/, never in the data directory of the machine running the tests.
config :trinity, :desktop, impl: Trinity.Desktop.Noop
config :trinity, Trinity.Settings, path: Path.expand("../tmp/test_settings.json", __DIR__)
