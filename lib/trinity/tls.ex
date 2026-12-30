# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
defmodule Trinity.TLS do
  @moduledoc """
  Keeps every outbound TLS client off TLS 1.3 on an OTP that carries CVE-2026-89422
  (ADR-0014).

  The advisory (GHSA-rgxr-4g4w-j875): OTP's TLS 1.3 client completes a handshake without
  checking the server's certificate when the ServerHello carries a `pre_shared_key` the client
  never offered, so anyone on the path can impersonate a model provider or an MCP server. Its
  workaround is `{versions, ['tlsv1.2']}`, and it says no configuration keeps TLS 1.3 and
  mitigates the issue. The fix is in OTP 28.5.0.7. The container images build OTP from source
  (28.5.0.8 since slice 141); the desktop runs the ERTS Burrito downloads, which did not exist for 28.5.0.7 on Linux
  or macOS when this was written, so the desktop's runtime is 28.5.0.6 and nodes on it are clamped.

  ## The decision is the running runtime's

  `affected?/0` asks the `ssl` application that is loaded, which is the component the CVE is in
  and the one fact every runtime carries: an assembled release has no `OTP_VERSION` file
  (slice 130 NOTES, D-130-11). On OTP 28 the fix is `ssl` 11.6.0.6 (`otp_versions.table`,
  OTP-28.5.0.7). On a major this module has no fixed version for, it clamps. So the container on
  28.5.0.8 keeps TLS 1.3 and a node on 28.5.0.6 clamps. The packaged desktop release carries a
  newer `ssl` than its runtime's (`Trinity.OtpOverlay`), so it does not clamp.

  ## Three layers, because one is not enough

  `client_config/0` is what `config/runtime.exs` applies before any application starts:

    * the `ssl` application's `protocol_version`, which every client that passes no `versions`
      option inherits: `:httpc` (and so Bumblebee and Tokenizers), Postgrex, WebSockex, a bare
      `:ssl.connect/3`;
    * Req's default options, which send every Req request to `Trinity.TLS.Finch`, a Finch
      instance whose pool passes the clamp to Mint. Mint passes `versions` to `ssl` itself, read
      from `ssl:versions()`'s `available` list, which ignores the setting above, so for Req and
      Finch only the transport options work;
    * ReqLLM's Finch pool, which its streaming requests use, with the same transport options.

  `test/trinity/tls_clamp_test.exs` derives the clients from the release and checks each on the
  wire. A caller that needs transport options of its own (a private CA, say) takes them from
  `req_options/1`, which keeps the clamp; a caller that passes `connect_options` past it is
  refused by Req, which will not combine a named pool with connect options.
  """

  require Logger

  @clamp [:"tlsv1.2"]

  # The first `ssl` version with the fix, per OTP major (otp_versions.table: OTP-28.5.0.7 ships
  # ssl-11.6.0.6, OTP-28.5.0.6 ships ssl-11.6.0.5). The advisory also names 27.3.4.18 and 29.1.1;
  # their `ssl` versions are not read here, so those majors clamp.
  @fixed_ssl %{"28" => [11, 6, 0, 6]}

  @finch Trinity.TLS.Finch

  @doc "The `versions` every client is held to while `affected?/0`."
  @spec clamp() :: [:ssl.tls_version()]
  def clamp, do: @clamp

  @doc "The Finch instance Req's default options name while `affected?/0`."
  @spec finch() :: atom()
  def finch, do: @finch

  @doc """
  Whether the running `ssl` application carries CVE-2026-89422.
  The two-argument form takes the OTP major and the `ssl` version so every branch is testable.
  """
  @spec affected?() :: boolean()
  def affected?, do: affected?(System.otp_release(), ssl_version())

  @spec affected?(String.t(), String.t()) :: boolean()
  def affected?(otp_major, ssl_version) do
    with {:ok, fixed} <- Map.fetch(@fixed_ssl, otp_major),
         {:ok, running} <- parse(ssl_version) do
      running < fixed
    else
      _ -> true
    end
  end

  @doc "The loaded `ssl` application's version, as a string."
  @spec ssl_version() :: String.t()
  def ssl_version do
    _ = Application.load(:ssl)
    :ssl |> Application.spec(:vsn) |> to_string()
  end

  @doc "Mint transport options: the clamp while `affected?/0`, nothing otherwise."
  @spec transport_opts() :: keyword()
  def transport_opts, do: if(affected?(), do: [versions: @clamp], else: [])

  @doc """
  The application configuration `config/runtime.exs` applies, as `{app, key, value}`. Empty
  when the runtime is not affected, so a fixed runtime is configured exactly as before.
  """
  @spec client_config() :: [{atom(), atom(), term()}]
  def client_config, do: client_config(affected?())

  @spec client_config(boolean()) :: [{atom(), atom(), term()}]
  def client_config(false), do: []

  def client_config(true) do
    [
      {:ssl, :protocol_version, @clamp},
      {:req, :default_options, [finch: [name: @finch]]},
      {:req_llm, :finch, req_llm_finch()}
    ]
  end

  # ReqLLM's own pool configuration, read from ReqLLM so its sizes stay its own, with the
  # transport options added to every pool.
  defp req_llm_finch do
    config = ReqLLM.Application.get_finch_config()

    Keyword.update!(config, :pools, fn pools ->
      Map.new(pools, fn {key, pool} -> {key, with_clamp(pool)} end)
    end)
  end

  defp with_clamp(pool) do
    Keyword.update(pool, :conn_opts, [transport_opts: [versions: @clamp]], fn conn ->
      Keyword.update(
        conn,
        :transport_opts,
        [versions: @clamp],
        &Keyword.put(&1, :versions, @clamp)
      )
    end)
  end

  @doc """
  The child spec of `Trinity.TLS.Finch`: Req's own default pool options, plus the clamp while
  `affected?/0`. Started by `Trinity.Application` before anything that makes a request.
  """
  @spec finch_child_spec() :: Supervisor.child_spec()
  def finch_child_spec do
    pool = Req.Finch.pool_options(%{connect_options: [transport_opts: transport_opts()]})
    Finch.child_spec(name: @finch, pools: %{default: pool})
  end

  @doc """
  Req options for a caller that needs transport options of its own, such as `cacertfile`.
  The clamp is merged last so it cannot be overridden; `finch: nil` lifts the default pool, which
  Req will not combine with `connect_options`.
  """
  @spec req_options(keyword()) :: keyword()
  def req_options(transport_opts) do
    [
      finch: nil,
      connect_options: [transport_opts: Keyword.merge(transport_opts, transport_opts())]
    ]
  end

  @doc """
  Whether this runtime carries what the desktop release must: `ssl` and `public_key` at the
  versions `Trinity.OtpOverlay` ships, and a TLS 1.2 client that refuses a server sending no
  certificate (CVE-2026-124286). The second is asked of the running `ssl`, not of its version.
  """
  @spec release_check() :: {:ok, String.t()} | {:error, term()}
  def release_check do
    loaded =
      for {app, floor} <- Trinity.OtpOverlay.targets() do
        _ = Application.load(app)
        {app, to_string(Application.spec(app, :vsn)), floor}
      end

    old = for {app, vsn, floor} <- loaded, not Trinity.OtpOverlay.at_least?(vsn, floor), do: app

    with [] <- old,
         :ok <- refuses_certificateless_server() do
      {:ok, Enum.map_join(loaded, ",", fn {app, vsn, _} -> "#{app}-#{vsn}" end)}
    else
      {:error, reason} -> {:error, reason}
      apps -> {:error, {:outdated, for({app, vsn, _} <- loaded, app in apps, do: {app, vsn})}}
    end
  end

  @doc """
  Connects `ssl` to a loopback listener that answers with a ServerHello, an unsigned
  ServerKeyExchange and ServerHelloDone, and no Certificate. A client that is right sends an
  alert; an affected one sends its key exchange. No keys are held and nothing leaves the host.
  """
  @spec refuses_certificateless_server() :: :ok | {:error, term()}
  def refuses_certificateless_server do
    {:ok, _} = Application.ensure_all_started(:ssl)
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)

    client =
      Task.async(fn ->
        opts = [
          verify: :verify_peer,
          cacerts: [],
          server_name_indication: ~c"test.invalid",
          versions: @clamp,
          log_level: :none
        ]

        :ssl.connect({127, 0, 0, 1}, port, opts, 3_000)
      end)

    try do
      answer_without_certificate(listener, client)
    after
      :gen_tcp.close(listener)
      Task.shutdown(client, :brutal_kill)
    end
  end

  # Handshake record types: 2 ServerHello, 12 ServerKeyExchange, 14 ServerHelloDone. Record
  # types back: 21 alert, 22 handshake.
  defp answer_without_certificate(listener, client) do
    with {:ok, socket} <- :gen_tcp.accept(listener, 3_000),
         {:ok, <<22, _::16, length::16>>} <- :gen_tcp.recv(socket, 5, 3_000),
         {:ok, _client_hello} <- :gen_tcp.recv(socket, length, 3_000),
         :ok <- :gen_tcp.send(socket, certificateless_flight()),
         {:ok, <<type, _::32>>} <- :gen_tcp.recv(socket, 5, 3_000) do
      :gen_tcp.close(socket)

      case {type, Task.await(client)} do
        {21, {:error, _}} -> :ok
        {type, _} -> {:error, {:certificateless_server_accepted, type}}
      end
    else
      other -> {:error, {:probe_did_not_run, other}}
    end
  end

  defp certificateless_flight do
    {point, _} = :crypto.generate_key(:ecdh, :secp256r1)
    message = fn type, body -> <<type, byte_size(body)::24, body::binary>> end
    # ECDHE-RSA-AES128-GCM-SHA256, with the renegotiation_info extension.
    hello = <<3, 3, :crypto.strong_rand_bytes(32)::binary, 0, 0xC0, 0x2F, 0, 5::16>>

    flight =
      message.(2, hello <> <<0xFF01::16, 1::16, 0>>) <>
        message.(12, <<3, 23::16, byte_size(point), point::binary>>) <>
        message.(14, "")

    <<22, 3, 3, byte_size(flight)::16, flight::binary>>
  end

  @doc "Logs, once at boot, which way the decision went and why."
  @spec log_decision() :: :ok
  def log_decision do
    if affected?() do
      Logger.notice(
        "TLS clients held to TLS 1.2: ssl #{ssl_version()} on OTP #{System.otp_release()} " <>
          "carries CVE-2026-89422 (ADR-0014)"
      )
    end

    :ok
  end

  defp parse(version) do
    parts = String.split(version, ".")

    if parts != [] and Enum.all?(parts, &(&1 =~ ~r/^\d+$/)),
      do: {:ok, Enum.map(parts, &String.to_integer/1)},
      else: :error
  end
end
