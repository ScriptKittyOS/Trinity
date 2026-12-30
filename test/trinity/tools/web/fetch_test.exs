# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
defmodule Trinity.Tools.Web.FetchTest do
  @moduledoc "Slice 022 AC5: web_fetch against a local Plug (no socket), and the search fake (AC6's fake half)."
  use ExUnit.Case, async: false

  alias Trinity.Tools.Context
  alias Trinity.Tools.Web.{Fetch, Search}

  # A documentation-free public address: the fake resolver's answer for ordinary names.
  @public {93, 184, 216, 34}
  @public6 {0x2606, 0x4700, 0x4700, 0, 0, 0, 0, 0x1111}

  @names %{
    "example.test" => [@public],
    "example.com" => [@public],
    "other.test" => [@public],
    "dual.test" => [@public6, @public],
    "docs.internal" => [@public],
    "private.test" => [{10, 0, 0, 5}],
    "mixed.test" => [@public, {127, 0, 0, 1}],
    "mixed6.test" => [@public, {0xFD00, 0, 0, 0, 0, 0, 0, 1}],
    "empty.test" => [],
    "localhost" => [{127, 0, 0, 1}]
  }

  @doc false
  def resolve(host) do
    case Map.fetch(@names, host) do
      {:ok, ips} -> {:ok, ips}
      :error -> {:error, :nxdomain}
    end
  end

  setup do
    previous = Application.get_env(:trinity, :web, [])

    Application.put_env(
      :trinity,
      :web,
      previous
      |> Keyword.put(:req_options, plug: Trinity.FakeWeb)
      |> Keyword.put(:resolver, &__MODULE__.resolve/1)
    )

    on_exit(fn -> Application.put_env(:trinity, :web, previous) end)
    {:ok, ctx: %Context{}}
  end

  test "extracts the main text without chrome, keeps the title, and answers an untrusted part", %{
    ctx: ctx
  } do
    assert {:ok, r} = Fetch.execute(%{"url" => "http://example.test/page"}, ctx)
    assert r.content =~ "Main heading" and r.content =~ "First paragraph"

    refute r.content =~ "Sidebar" or r.content =~ "Footer noise" or r.content =~ "alert(1)" or
             r.content =~ "Home About"

    assert r.meta["title"] == "The Page Title"

    assert [
             %{
               taint: :untrusted,
               origin: "tool:web_fetch",
               source_ref: "http://example.test/page",
               digest: d
             }
           ] = r.parts

    assert String.length(d) == 64

    assert r.content =~ Trinity.FakeWeb.injected(),
           "the instruction is data in the part, not dropped"
  end

  test "caps the body at 1 MB and says so; plain text comes raw; a redirect is followed", %{
    ctx: ctx
  } do
    assert {:ok, big} = Fetch.execute(%{"url" => "http://example.test/big"}, ctx)
    assert byte_size(big.content) == 1_048_576
    assert big.meta["capped_at_bytes"] == 1_048_576 and big.meta["bytes"] == 2 * 1_048_576
    assert {:ok, text} = Fetch.execute(%{"url" => "http://example.test/text"}, ctx)
    assert text.content == "plain text body"
    assert {:ok, redirected} = Fetch.execute(%{"url" => "http://example.test/redirect"}, ctx)
    assert redirected.meta["title"] == "The Page Title"
  end

  test "a binary content type and an HTTP error are descriptive errors; a bad URL is refused", %{
    ctx: ctx
  } do
    assert {:error, {:content_type, msg}} =
             Fetch.execute(%{"url" => "http://example.test/bin"}, ctx)

    assert msg =~ "image/png"
    assert {:error, {:http, msg}} = Fetch.execute(%{"url" => "http://example.test/500"}, ctx)
    assert msg =~ "500"
    assert {:error, {:url, _}} = Fetch.execute(%{"url" => "ftp://example.test/x"}, ctx)
  end

  test "a non-public host escalates to :ask; a public one does not", %{ctx: ctx} do
    for url <- [
          "http://localhost/x",
          "http://127.0.0.1/x",
          "http://10.0.0.5/",
          "http://169.254.169.254/latest",
          "http://[::1]/",
          "http://box.local/"
        ] do
      assert Fetch.escalate(%{"url" => url}, ctx) == :ask, url
    end

    assert Fetch.escalate(%{"url" => "https://example.com/"}, ctx) == nil
    assert Fetch.escalate(%{"url" => "http://93.184.216.34/"}, ctx) == nil
    assert Fetch.escalate(%{"url" => "not a url"}, ctx) == :ask
  end

  test "AC6 (fake): web_search returns structured results as one untrusted part", %{ctx: ctx} do
    assert {:ok, r} = Search.execute(%{"query" => "elixir otp", "count" => 2}, ctx)
    assert r.meta["results"] == 2 and r.meta["provider"] =~ "Fake"
    assert r.content =~ "1. Result 1 for elixir otp" and r.content =~ "https://example.com/"
    refute r.content =~ "3. Result 3"
    assert [%{taint: :untrusted, source_ref: "search:elixir otp"}] = r.parts
  end

  defmodule Capture do
    @moduledoc "A Req adapter that answers 200 and sends the caller what it would have sent with."
    def run(req) do
      [name: finch, pool_tag: tag] = req.options.finch
      pool = Finch.Pool.new(URI.to_string(req.url), tag: tag)
      {_, _, _, _, config} = Finch.Pool.Manager.get_pool_supervisor(finch, pool)
      send(self(), {:sent, req, finch, pool, config.conn_opts})
      headers = %{"content-type" => ["text/plain"]}
      {req, %Req.Response{status: 200, headers: headers, body: "ok"}}
    end
  end

  # A plug that reports each request it is sent, and redirects as the query says.
  defp spy(test) do
    fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      host = conn |> Plug.Conn.get_req_header("host") |> List.first() || conn.host
      send(test, {:request, conn.host, host, conn.request_path})

      case {conn.request_path, conn.query_params} do
        {"/to", %{"u" => to}} ->
          conn |> Plug.Conn.put_resp_header("location", to) |> Plug.Conn.send_resp(302, "")

        {"/loop", _} ->
          conn |> Plug.Conn.put_resp_header("location", "/loop") |> Plug.Conn.send_resp(302, "")

        _ ->
          conn
          |> Plug.Conn.put_resp_content_type("text/plain")
          |> Plug.Conn.send_resp(200, "reached")
      end
    end
  end

  defp put_web(key, value) do
    web = Application.get_env(:trinity, :web, [])
    Application.put_env(:trinity, :web, Keyword.put(web, key, value))
  end

  defp redirect(from, to), do: from <> "/to?u=" <> URI.encode_www_form(to)

  # What the runner does for an allowed call: escalate, then execute, in one process.
  defp run(url, ctx) do
    tier = Fetch.escalate(%{"url" => url}, ctx)
    {tier, Fetch.execute(%{"url" => url}, ctx)}
  end

  describe "addresses that are not public escalate to :ask" do
    @non_public ~w(
      0.0.0.0 0.1.2.3 10.0.0.1 100.64.0.1 100.127.255.254 127.0.0.1 127.0.0.2 127.1 2130706433
      0177.0.0.1 169.254.169.254 172.16.0.1 172.31.255.1 192.0.0.8 192.0.2.1 192.168.1.1
      198.18.0.1 198.51.100.7 203.0.113.9 224.0.0.1 239.255.255.250 240.0.0.1 255.255.255.255
      [::] [::1] [0:0:0:0:0:0:0:1] [fe80::1] [fe81::1] [febf::1] [fc00::1] [fc01::1]
      [fd12:3456::1] [fec0::1] [ff02::1] [2001:db8::1] [3fff::1] [2001:2::1] [100::1]
      [::ffff:127.0.0.1] [::ffff:7f00:1] [::ffff:10.0.0.1] [::10.0.0.1] [64:ff9b::7f00:1]
      [64:ff9b:1::1] [2002:7f00:1::1] [2002:a00:1::]
    )

    for host <- @non_public do
      test "the address #{host}", %{ctx: ctx} do
        assert Fetch.escalate(%{"url" => "http://#{unquote(host)}/"}, ctx) == :ask
      end
    end

    @names_non_public ~w(
      localhost LOCALHOST Localhost localhost. LocalHost. ip6-localhost ip6-loopback
      localhost.localdomain app.localhost printer.LOCAL db.internal. docs.internal
      private.test mixed.test mixed6.test empty.test nowhere.test
      %6c%6fcalhost localhost%00.example.com ｌｏｃａｌｈｏｓｔ ①②⑦.0.0.1 127。0。0。1
    )

    for host <- @names_non_public do
      test "the name #{host}", %{ctx: ctx} do
        assert Fetch.escalate(%{"url" => "http://#{unquote(host)}/"}, ctx) == :ask
      end
    end

    test "a resolver that fails or times out is not public", %{ctx: ctx} do
      put_web(:resolver, fn _ -> {:error, :timeout} end)
      assert Fetch.escalate(%{"url" => "http://example.com/"}, ctx) == :ask
    end

    for host <-
          ~w(93.184.216.34 1.1.1.1 100.63.255.255 100.128.0.1 172.32.0.1 [2606:4700:4700::1111]
             [::ffff:93.184.216.34] [64:ff9b::5db8:d822] [2002:5db8:d822::1] example.com
             EXAMPLE.com. dual.test) do
      test "control: #{host} is public", %{ctx: ctx} do
        assert Fetch.escalate(%{"url" => "https://#{unquote(host)}/"}, ctx) == nil
      end
    end

    test "a host that is not a name or an address is refused, approved or not", %{ctx: ctx} do
      put_web(:req_options, plug: spy(self()))

      for host <- ["ｌｏｃａｌｈｏｓｔ", "%6c%6fcalhost", "localhost%00.example.com"] do
        assert {:ask, {:error, {:url, _}}} = run("http://#{host}/", ctx)
      end

      refute_received {:request, _, _, _}
    end
  end

  describe "execute connects only to what was judged" do
    setup %{ctx: ctx} do
      put_web(:req_options, plug: spy(self()))
      {:ok, ctx: ctx}
    end

    test "a public name is connected to by its judged address, with its own Host header", %{
      ctx: ctx
    } do
      assert {nil, {:ok, r}} = run("http://example.test:8080/a", ctx)
      assert_received {:request, "93.184.216.34", "example.test:8080", "/a"}
      assert r.meta["url"] == "http://example.test:8080/a"
    end

    test "over https the name stays in SNI and the certificate check, under the TLS clamp", %{
      ctx: ctx
    } do
      put_web(:req_options, adapter: __MODULE__.Capture)

      assert {:ok, _} = Fetch.execute(%{"url" => "https://example.test/a"}, ctx)
      assert_received {:sent, req, Trinity.TLS.Finch, pool, conn_opts}
      assert req.url.host == "93.184.216.34"
      assert conn_opts[:hostname] == "example.test"

      for {key, value} <- Trinity.TLS.transport_opts() do
        assert conn_opts[:transport_opts][key] == value
      end

      # The registry can still name a pool in the moment after it stopped; what matters is that it did.
      case Finch.find_pool(Trinity.TLS.Finch, pool) do
        :error -> :ok
        {:ok, pid} -> refute Process.alive?(pid), "no pool is left behind"
      end
    end

    test "a name that resolves to a private address is refused when nothing approved it", %{
      ctx: ctx
    } do
      for host <- ["private.test", "mixed.test", "mixed6.test"] do
        assert {:error, {:fetch, message}} = Fetch.execute(%{"url" => "http://#{host}/"}, ctx)
        assert message =~ host
      end

      refute_received {:request, _, _, _}
    end

    test "a name that was public when judged and private afterwards is refused", %{ctx: ctx} do
      put_web(:resolver, fn _ ->
        case Process.get(:answers, 0) do
          0 ->
            Process.put(:answers, 1)
            {:ok, [@public]}

          _ ->
            {:ok, [{127, 0, 0, 1}]}
        end
      end)

      assert {nil, {:error, {:fetch, _}}} = run("http://rebind.test/", ctx)
      refute_received {:request, _, _, _}
    end

    test "a sensitive or off-list host asks before anything is looked up", %{ctx: ctx} do
      put_web(:resolver, fn host -> flunk("looked up #{host}") end)
      saved = for k <- ["TRINITY_PROFILE", "TRINITY_REGULATED_EGRESS"], do: {k, System.get_env(k)}
      System.put_env("TRINITY_PROFILE", "regulated")
      System.put_env("TRINITY_REGULATED_EGRESS", "listed.test")

      on_exit(fn ->
        for {k, v} <- saved do
          if v, do: System.put_env(k, v), else: System.delete_env(k)
        end
      end)

      assert Fetch.escalate(%{"url" => "http://secret.off-list.test/"}, ctx) == :ask
    end

    test "credentials a configuration sets stay with the host asked for", %{ctx: ctx} do
      test = self()
      spy = spy(test)

      put_web(:req_options,
        headers: [{"authorization", "Bearer t"}, {"cookie", "c=1"}],
        plug: fn conn ->
          sent = for name <- ["authorization", "cookie"], do: Plug.Conn.get_req_header(conn, name)
          send(test, {:auth, List.to_tuple(sent)})
          spy.(conn)
        end
      )

      # The first request carries them. The one a redirect leads to does so only at the same scheme,
      # host and port.
      kept = [
        {"https://example.test", "/x"},
        {"https://example.test", "https://EXAMPLE.test:443/x"},
        {"http://example.test:8080", "http://example.test:8080/x"}
      ]

      dropped = [
        {"http://example.test", "http://other.test/x"},
        {"https://example.test", "http://example.test/x"},
        {"https://example.test:8443", "http://example.test:8443/x"},
        {"http://example.test", "https://example.test/x"},
        {"https://example.test", "https://example.test:8443/x"}
      ]

      for {cases, second} <- [{kept, {["Bearer t"], ["c=1"]}}, {dropped, {[], []}}],
          {from, to} <- cases do
        assert {nil, {:ok, _}} = run(redirect(from, to), ctx)
        assert_received {:auth, {["Bearer t"], ["c=1"]}}
        assert_received {:auth, got}
        assert got == second, "#{from} to #{to} sent #{inspect(got)}"
      end
    end

    test "control: an approved localhost or private fetch still works", %{ctx: ctx} do
      assert {:ask, {:ok, _}} = run("http://localhost:4000/a", ctx)
      assert {:ask, {:ok, _}} = run("http://127.0.0.1:4000/b", ctx)
      assert {:ask, {:ok, _}} = run("http://[::1]:4000/c", ctx)
      assert {:ask, {:ok, _}} = run("http://private.test/d", ctx)
      assert_received {:request, "10.0.0.5", "private.test", "/d"}
    end
  end

  describe "over a real TLS connection" do
    # The name asked for resolves to the loopback address the server listens on.
    setup do
      put_web(:resolver, fn _ -> {:ok, [{127, 0, 0, 1}]} end)
    end

    test "SNI carries the name, and a certificate for the name is accepted", %{ctx: ctx} do
      {port, _} = tls_server(dNSName: ~c"example.test")

      assert {:ask, {:ok, r}} = run("https://example.test:#{port}/a", ctx)
      assert r.content == "reached"
      assert_received {:sni, ~c"example.test"}
    end

    test "a certificate for the address and another name is refused", %{ctx: ctx} do
      {port, trust} = tls_server(dNSName: ~c"other.test", iPAddress: <<127, 0, 0, 1>>)

      assert {:ask, {:error, {:fetch, message}}} = run("https://example.test:#{port}/a", ctx)
      assert message =~ "hostname_check_failed"
      assert_received {:sni, ~c"example.test"}

      # Control: the same certificate passes when it is the address that is checked.
      assert {:ok, socket} =
               :ssl.connect({127, 0, 0, 1}, port, [verify: :verify_peer] ++ trust, 5_000)

      :ssl.close(socket)
    end

    # Listens on loopback with a certificate for `names`, trusted by the fetches of this test, and
    # reports the name each handshake asks for.
    defp tls_server(names) do
      test = self()
      key = [key: {:namedCurve, :secp256r1}, digest: :sha256]
      san = {:Extension, {2, 5, 29, 17}, false, names}
      chain = %{root: key, intermediates: [], peer: key ++ [extensions: [san]]}

      %{server_config: server, client_config: client} =
        :public_key.pkix_test_data(%{
          server_chain: chain,
          client_chain: %{root: key, intermediates: [], peer: key}
        })

      sni = fn name ->
        send(test, {:sni, name})
        []
      end

      options = [ip: {127, 0, 0, 1}, active: false, mode: :binary, reuseaddr: true, sni_fun: sni]
      {:ok, listener} = :ssl.listen(0, options ++ Keyword.take(server, [:cert, :key]))
      {:ok, {_, port}} = :ssl.sockname(listener)
      start_supervised!({Task, fn -> serve(listener) end})

      trust = Keyword.take(client, [:cacerts])
      put_web(:req_options, connect_options: [transport_opts: trust])
      {port, trust}
    end

    defp serve(listener) do
      with {:ok, socket} <- :ssl.transport_accept(listener),
           {:ok, socket} <- :ssl.handshake(socket, 5_000),
           {:ok, _request} <- :ssl.recv(socket, 0, 5_000) do
        :ssl.send(
          socket,
          "HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ncontent-length: 7\r\n" <>
            "connection: close\r\n\r\nreached"
        )

        :ssl.close(socket)
      end

      serve(listener)
    end
  end

  describe "redirects are followed one judged hop at a time" do
    setup %{ctx: ctx} do
      put_web(:req_options, plug: spy(self()))
      {:ok, ctx: ctx}
    end

    test "control: absolute, relative and cross-host public redirects work", %{ctx: ctx} do
      second = redirect("http://other.test", "page")
      assert {nil, {:ok, r}} = run(redirect("http://example.test", second), ctx)
      assert r.content == "reached"
      assert_received {:request, _, "other.test", "/page"}
    end

    test "to loopback, a private address or a private name is refused, naming the host", %{
      ctx: ctx
    } do
      for {to, host} <- [
            {"http://127.0.0.1/x", "127.0.0.1"},
            {"//127.1/x", "127.1"},
            {"http://[::1]/x", "::1"},
            {"http://[::ffff:7f00:1]/x", "::ffff:7f00:1"},
            {"http://ip6-localhost/x", "ip6-localhost"},
            {"http://private.test/x", "private.test"},
            {"http://mixed.test/x", "mixed.test"}
          ] do
        assert {nil, {:error, {:fetch, message}}} =
                 run(redirect("http://example.test", to), ctx)

        assert message =~ host and message =~ "web_fetch"
        assert_received {:request, _, "example.test", "/to"}
        refute_received {:request, _, _, _}
      end
    end

    test "a chain is judged at every hop", %{ctx: ctx} do
      third = redirect("http://other.test", "http://169.254.169.254/latest")
      chain = redirect("http://example.test", redirect("http://example.com", third))
      assert {nil, {:error, {:fetch, message}}} = run(chain, ctx)
      assert message =~ "169.254.169.254"
      for _ <- 1..3, do: assert_received({:request, _, _, "/to"})
      refute_received {:request, _, _, _}
    end

    test "to a scheme other than http and https is refused", %{ctx: ctx} do
      for to <- ["file:///etc/hostname", "gopher://example.test/", "ftp://example.test/"] do
        assert {nil, {:error, {:fetch, _}}} = run(redirect("http://example.test", to), ctx)
      end
    end

    test "stops after five", %{ctx: ctx} do
      assert {nil, {:error, {:fetch, message}}} = run("http://example.test/loop", ctx)
      assert message =~ "too many redirects"
      for _ <- 1..6, do: assert_received({:request, _, _, "/loop"})
      refute_received {:request, _, _, _}
    end

    test "an approved non-public fetch follows its own host and port only", %{ctx: ctx} do
      from = "http://localhost:4000"
      assert {:ask, {:ok, _}} = run(redirect(from, "/page"), ctx)
      assert {:ask, {:ok, _}} = run(redirect(from, from <> "/page"), ctx)

      for to <- ["http://localhost:4001/x", "http://127.0.0.1:4000/x", "http://example.test/x"] do
        assert {:ask, {:error, {:fetch, _}}} = run(redirect(from, to), ctx)
      end
    end
  end

  describe "regulated egress is checked at every hop" do
    setup %{ctx: ctx} do
      put_web(:req_options, plug: spy(self()))
      saved = for k <- ["TRINITY_PROFILE", "TRINITY_REGULATED_EGRESS"], do: {k, System.get_env(k)}
      System.put_env("TRINITY_PROFILE", "regulated")
      System.put_env("TRINITY_REGULATED_EGRESS", "example.test")

      on_exit(fn ->
        for {k, v} <- saved do
          if v, do: System.put_env(k, v), else: System.delete_env(k)
        end
      end)

      {:ok, ctx: ctx}
    end

    test "a redirect off the list is refused", %{ctx: ctx} do
      assert {nil, {:error, {:fetch, message}}} =
               run(redirect("http://example.test", "http://other.test/x"), ctx)

      assert message =~ "other.test"
      assert_received {:request, _, "example.test", "/to"}
      refute_received {:request, _, _, _}
    end

    test "a host off the list is refused when nothing approved it", %{ctx: ctx} do
      assert {:error, {:fetch, _}} = Fetch.execute(%{"url" => "http://other.test/x"}, ctx)
      refute_received {:request, _, _, _}
    end

    test "control: approved, it is fetched, and a listed host needs no approval", %{ctx: ctx} do
      assert {:ask, {:ok, _}} = run("http://other.test/x", ctx)
      assert {nil, {:ok, _}} = run("http://example.test/x", ctx)
    end
  end
end
