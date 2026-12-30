# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
defmodule Trinity.OtpOverlay do
  @moduledoc """
  Ships patched `ssl` and `public_key` applications in the desktop release (ADR-0014).

  The desktop's OTP is the newest Burrito can fetch a runtime for, and Burrito replaces only the
  runtime's binaries and NIFs: the `.beam` files of a release come from the OTP of the machine that
  builds it. So `step/1`, a release step before `:assemble`, builds the two applications from the
  OTP source archive named here, with the host's compiler, and points the release at them: library
  folder, `.app` version, `.rel` and boot scripts all follow from that one change. The archive is
  held to its SHA-256, and anything wrong with it stops the build; nothing falls back to the
  host's applications.

  A host whose `ssl` and `public_key` are already at these versions or newer is left as it is, so
  the step stops doing anything when the desktop pin moves.

  The ASN.1 modules of `public_key` are compiled from the generated sources the archive carries,
  not generated again: the host's `asn1` compiler is older than the one that made them, and its
  output lacks the CVE-2026-65634 bound on object identifier decoding.

  `execute/1` is the Burrito step that follows its ERTS replacement: on Windows `public_key` has a
  NIF, which Burrito copies to the folder name of the runtime it downloaded.
  """

  @behaviour Burrito.Builder.Step

  Module.register_attribute(__MODULE__, :sobelow_skip, persist: true)

  @compile {:no_warn_undefined, [:compile, :httpc, :public_key, :erl_tar]}

  @release "28.5.0.11"
  # From the release's SHA256.txt.
  @sha256 "8a16d1cc815be6c3ae327cfafb56bc84b309334867df2cf477e6778dd215d717"
  @url "https://github.com/erlang/otp/releases/download/OTP-#{@release}/otp_src_#{@release}.tar.gz"
  @otp_major "28"
  # public_key first: ssl is compiled against its headers.
  @targets [public_key: "1.20.3.8", ssl: "11.6.0.10"]

  @doc "The applications this module ships, and the version of each."
  @spec targets() :: [{atom(), String.t()}]
  def targets, do: @targets

  @doc "Whether dotted version `version` is `floor` or later."
  @spec at_least?(String.t() | charlist(), String.t()) :: boolean()
  def at_least?(version, floor), do: parts(version) >= parts(floor)

  @doc """
  The release step. Options, for tests: `:archive` (a local copy of the source archive, else
  `TRINITY_OTP_SOURCE`, else downloaded), `:build_dir` and `:otp_major`.
  """
  @spec step(Mix.Release.t(), keyword()) :: Mix.Release.t()
  def step(%Mix.Release{} = release, opts \\ []) do
    outdated =
      for {app, target} <- @targets, not at_least?(vsn(release, app), target), do: {app, target}

    release = if outdated == [], do: release, else: overlay(release, outdated, opts)
    drop_stale(release)

    info(
      if outdated == [],
        do: "the host's ssl and public_key are current; nothing replaced",
        else: "shipping #{describe(release)} from OTP-#{@release}"
    )

    release
  end

  @impl Burrito.Builder.Step
  def execute(%Burrito.Builder.Context{} = context) do
    for {app, old, new} <- Keyword.get(context.mix_release.options, :otp_overlay, []) do
      relocate_priv(Path.join(context.work_dir, "lib"), app, old, new)
    end

    context
  end

  @doc """
  Moves what Burrito copied into `lib/<app>-<old>/priv` to the folder the release loads, and
  removes the old folder. An old folder holding code is refused.
  """
  # sobelow_skip reason: Traversal.FileModule: the paths are Burrito's work directory joined with
  # the applications and versions this build chose.
  @sobelow_skip ["Traversal.FileModule"]
  @spec relocate_priv(Path.t(), atom(), String.t(), String.t()) :: :ok
  def relocate_priv(lib, app, old, new) do
    old_dir = Path.join(lib, "#{app}-#{old}")
    new_dir = Path.join(lib, "#{app}-#{new}")

    if not File.dir?(Path.join(new_dir, "ebin")), do: fail("#{new_dir} has no ebin")
    if File.dir?(Path.join(old_dir, "ebin")), do: fail("#{old_dir} still holds code")

    if File.dir?(Path.join(old_dir, "priv")) do
      File.cp_r!(Path.join(old_dir, "priv"), Path.join(new_dir, "priv"))
    end

    File.rm_rf!(old_dir)
    :ok
  end

  defp overlay(release, outdated, opts) do
    major = Keyword.get_lazy(opts, :otp_major, &System.otp_release/0)

    cond do
      major != @otp_major ->
        fail("OTP #{major} has no patched applications here; these are for OTP #{@otp_major}")

      release.erts_source == nil ->
        fail("the release does not include the runtime, so it would carry no ssl of its own")

      true ->
        :ok
    end

    build_dir =
      Keyword.get_lazy(opts, :build_dir, fn ->
        Path.join(Mix.Project.build_path(), "otp_overlay")
      end)

    archive = archive(opts, build_dir)
    verify!(archive)
    built = build!(release, archive, Path.join(build_dir, "build"), outdated)

    applications =
      Enum.reduce(built, release.applications, fn {app, dir, properties}, apps ->
        Map.update!(apps, app, fn old ->
          Keyword.merge(old, [path: String.to_charlist(dir)] ++ properties)
        end)
      end)

    replaced =
      for {app, _, properties} <- built,
          do: {app, vsn(release, app), to_string(properties[:vsn])}

    release = %{release | applications: applications}
    check_runtime_dependencies!(release, Enum.map(built, &elem(&1, 0)))
    %{release | options: Keyword.put(release.options, :otp_overlay, replaced)}
  end

  defp vsn(release, app) do
    case release.applications do
      %{^app => properties} -> to_string(properties[:vsn])
      _ -> fail("the release has no #{app} application")
    end
  end

  defp describe(release),
    do: Enum.map_join(@targets, " and ", fn {app, _} -> "#{app} #{vsn(release, app)}" end)

  # A release directory is assembled over, not emptied, so an earlier build's copy would be
  # bundled beside the new one.
  # sobelow_skip reason: Traversal.FileModule: the release's own lib directory and two constant
  # application names.
  @sobelow_skip ["Traversal.FileModule"]
  defp drop_stale(release) do
    for {app, _} <- @targets,
        dir <- Path.wildcard(Path.join([release.path, "lib", "#{app}-*"])),
        Path.basename(dir) != "#{app}-#{vsn(release, app)}" do
      File.rm_rf!(dir)
    end
  end

  # sobelow_skip reason: Traversal.FileModule: the build directory, or a path the person building
  # the release names.
  @sobelow_skip ["Traversal.FileModule"]
  defp archive(opts, build_dir) do
    case Keyword.get(opts, :archive) || System.get_env("TRINITY_OTP_SOURCE") do
      nil ->
        path = Path.join(build_dir, "otp_src_#{@release}.tar.gz")
        if not File.exists?(path), do: download!(path)
        path

      path ->
        if not File.regular?(path), do: fail("no source archive at #{path}")
        path
    end
  end

  # The build host's `ssl` may be the unpatched one, so what arrives is trusted for its digest
  # and nothing else.
  # sobelow_skip reason: Traversal.FileModule: a constant file name under the build directory.
  @sobelow_skip ["Traversal.FileModule"]
  defp download!(path) do
    info("downloading #{@url}")
    for app <- [:inets, :ssl, :public_key], do: Mix.ensure_application!(app)
    {:ok, _} = Application.ensure_all_started(:inets)
    {:ok, _} = Application.ensure_all_started(:ssl)
    File.mkdir_p!(Path.dirname(path))
    part = path <> ".part"
    File.rm(part)

    ssl = [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      versions: [:"tlsv1.2"],
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    case :httpc.request(:get, {String.to_charlist(@url), []}, [ssl: ssl],
           stream: String.to_charlist(part)
         ) do
      {:ok, :saved_to_file} -> File.rename!(part, path)
      other -> fail("could not download #{@url}: #{inspect(other, limit: 8)}")
    end
  end

  # sobelow_skip reason: Traversal.FileModule: reads the archive chosen above.
  @sobelow_skip ["Traversal.FileModule"]
  defp verify!(archive) do
    digest =
      archive
      |> File.stream!(1_048_576)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()
      |> Base.encode16(case: :lower)

    if digest != @sha256,
      do: fail("#{archive} has SHA-256 #{digest}, not #{@sha256}; delete it and build again")
  end

  # Extracted and compiled afresh on every build, so only the digest is trusted between builds.
  # sobelow_skip reason: Traversal.FileModule: under the build directory; the archive's digest is
  # verified before a byte of it is unpacked.
  @sobelow_skip ["Traversal.FileModule"]
  defp build!(release, archive, work, outdated) do
    Mix.ensure_application!(:compiler)
    File.rm_rf!(work)
    File.mkdir_p!(work)
    extract!(archive, work, Keyword.keys(outdated))
    sources = Path.join([work, "otp_src_#{@release}", "lib"])

    for {app, target} <- outdated do
      source = Path.join(sources, "#{app}")
      out = Path.join([work, "lib", "#{app}-#{target}"])
      check_source_version!(source, app, target)
      compile!(app, target, source, Path.join(out, "ebin"), sources)
      properties = write_app!(app, target, source, Path.join(out, "ebin"))

      for header <- Path.wildcard(Path.join(source, "include/*.hrl")) do
        File.mkdir_p!(Path.join(out, "include"))
        File.cp!(header, Path.join([out, "include", Path.basename(header)]))
      end

      # Windows only: public_key's NIF, whose C source is the same in both versions.
      priv = Path.join(to_string(release.applications[app][:path]), "priv")
      if File.dir?(priv), do: File.cp_r!(priv, Path.join(out, "priv"))

      {app, out, properties}
    end
  end

  defp extract!(archive, work, apps) do
    pattern =
      ~r"^otp_src_#{Regex.escape(@release)}/lib/(#{Enum.join(apps, "|")})/(vsn\.mk|include/[^/]+\.hrl|src/[^/]+\.(erl|hrl|app\.src|appup\.src))$"

    archive = String.to_charlist(archive)
    {:ok, names} = :erl_tar.table(archive, [:compressed])
    wanted = Enum.filter(names, &Regex.match?(pattern, to_string(&1)))

    :ok =
      :erl_tar.extract(archive, [:compressed, {:cwd, String.to_charlist(work)}, {:files, wanted}])
  end

  # sobelow_skip reason: Traversal.FileModule: a constant file in the unpacked source.
  @sobelow_skip ["Traversal.FileModule"]
  defp check_source_version!(source, app, target) do
    name = String.upcase("#{app}_vsn")

    if not (File.read!(Path.join(source, "vsn.mk")) =~
              ~r/^#{name} = #{Regex.escape(target)}\s*$/m),
       do: fail("the source archive's #{app} is not #{target}")
  end

  # The flags of OTP's own Makefiles for the two applications.
  # sobelow_skip reason: Traversal.FileModule: under the build directory.
  @sobelow_skip ["Traversal.FileModule"]
  defp compile!(app, target, source, ebin, sources) do
    File.mkdir_p!(ebin)

    includes =
      for dir <- [
            Path.join(source, "include"),
            Path.join(source, "src"),
            # So that include_lib("public_key/...") reads the headers of the new version.
            sources,
            # Kernel's private headers, from the runtime the release runs on.
            Path.join(to_string(:code.lib_dir(:kernel)), "src")
          ],
          do: {:i, String.to_charlist(dir)}

    specific =
      case app do
        :ssl ->
          [{:d, :VSN, String.to_charlist(target)}]

        :public_key ->
          [
            {:parse_transform, :sys_pre_attributes},
            {:attribute, :insert, :app_vsn, ~c"public_key-#{target}"}
          ]
      end

    options =
      [:debug_info, :deterministic, :return_errors, {:outdir, String.to_charlist(ebin)}] ++
        includes ++ specific

    for file <- Path.wildcard(Path.join(source, "src/*.erl")) do
      case :compile.file(String.to_charlist(file), options) do
        {:ok, _} -> :ok
        {:ok, _, _} -> :ok
        other -> fail("#{file} did not compile: #{inspect(other)}")
      end
    end
  end

  # Writes the .app (and .appup) as OTP's build does and returns the application's properties.
  # sobelow_skip reason: Traversal.FileModule: under the build directory.
  @sobelow_skip ["Traversal.FileModule"]
  defp write_app!(app, target, source, ebin) do
    for name <- ["#{app}.app", "#{app}.appup"] do
      text = File.read!(Path.join([source, "src", name <> ".src"]))
      File.write!(Path.join(ebin, name), String.replace(text, "%VSN%", target))
    end

    {:ok, [{:application, ^app, properties}]} =
      :file.consult(String.to_charlist(Path.join(ebin, "#{app}.app")))

    listed = properties[:modules] |> Enum.map(&Atom.to_string/1) |> Enum.sort()

    compiled =
      Path.join(ebin, "*.beam")
      |> Path.wildcard()
      |> Enum.map(&Path.basename(&1, ".beam"))
      |> Enum.sort()

    if listed != compiled,
      do:
        fail(
          "#{app}: modules listed and compiled differ: #{inspect({listed -- compiled, compiled -- listed})}"
        )

    properties
  end

  # "name-version" entries of each replaced application, against what the release holds.
  defp check_runtime_dependencies!(release, apps) do
    for app <- apps, entry <- release.applications[app][:runtime_dependencies] || [] do
      [name, floor] = entry |> to_string() |> String.split("-", parts: 2)
      have = held_version(release, name)

      if have && not at_least?(have, floor),
        do: fail("#{app} needs #{name} #{floor} and the release has #{have}")
    end
  end

  defp held_version(release, "erts"), do: to_string(release.erts_version)

  defp held_version(release, name) do
    Enum.find_value(release.applications, fn {app, properties} ->
      to_string(app) == name && properties[:vsn]
    end)
  end

  defp parts(version),
    do: version |> to_string() |> String.split(".") |> Enum.map(&String.to_integer/1)

  defp info(message), do: Mix.shell().info("otp overlay: " <> message)

  @spec fail(String.t()) :: no_return()
  defp fail(message), do: Mix.raise("otp overlay: " <> message)
end
