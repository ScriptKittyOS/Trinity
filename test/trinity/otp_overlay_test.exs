# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
defmodule Trinity.OtpOverlayTest do
  @moduledoc """
  The refusals of the desktop release's OTP overlay (ADR-0014), and the probe the packaged
  binary is judged by.

  The overlay itself is built by `mix release desktop`, not here, so this suite runs on the
  host's own `ssl` and says nothing about what ships: that is `TRINITY_SMOKE_TLS`, which the
  `package` workflow reads from each packaged binary.
  """
  use ExUnit.Case, async: false

  alias Trinity.OtpOverlay

  @moduletag :tmp_dir

  defp release(tmp_dir, ssl, public_key, fields \\ []) do
    struct!(
      %Mix.Release{
        name: :desktop,
        version: "0.1.0",
        path: tmp_dir,
        version_path: Path.join(tmp_dir, "releases/0.1.0"),
        applications: %{
          ssl: [vsn: String.to_charlist(ssl), path: ~c"/nowhere"],
          public_key: [vsn: String.to_charlist(public_key), path: ~c"/nowhere"]
        },
        boot_scripts: %{},
        erts_source: ~c"/nowhere",
        erts_version: ~c"16.4",
        config_providers: [],
        options: [],
        overlays: [],
        steps: []
      },
      fields
    )
  end

  test "versions compare by number, part by part" do
    assert OtpOverlay.at_least?("11.6.0.10", "11.6.0.10")
    assert OtpOverlay.at_least?("11.7", "11.6.0.10")
    refute OtpOverlay.at_least?("11.6.0.9", "11.6.0.10")
    refute OtpOverlay.at_least?("11.6", "11.6.0.10")
  end

  test "a host that already has both versions is left alone, and needs no archive", %{
    tmp_dir: tmp_dir
  } do
    release = release(tmp_dir, "11.6.0.10", "1.21")
    stale = Path.join(tmp_dir, "lib/ssl-11.6.0.5")
    File.mkdir_p!(stale)

    assert OtpOverlay.step(release, archive: Path.join(tmp_dir, "absent")) == release
    refute File.exists?(stale), "an earlier build's ssl would be bundled beside the new one"
  end

  test "the bill of materials states the versions the desktop release ships" do
    ssl = %{
      "group" => "erlang.otp",
      "name" => "ssl",
      "version" => "11.6.0.5",
      "purl" => "pkg:otp/ssl@11.6.0.5?repository_url=x",
      "bom-ref" => "otp:component:ssl:otp:1"
    }

    shipped = Mix.Tasks.Trinity.Sbom.as_shipped(ssl)
    assert shipped["version"] == "11.6.0.10"
    assert shipped["purl"] == "pkg:otp/ssl@11.6.0.10?repository_url=x"
    assert shipped["bom-ref"] == ssl["bom-ref"]

    newer = %{ssl | "version" => "11.7"}
    assert Mix.Tasks.Trinity.Sbom.as_shipped(newer) == newer
  end

  test "a missing or altered source archive stops the build", %{tmp_dir: tmp_dir} do
    release = release(tmp_dir, "11.6.0.5", "1.20.3.4")
    opts = [build_dir: tmp_dir, otp_major: "28"]

    assert_raise Mix.Error, ~r/no source archive/, fn ->
      OtpOverlay.step(release, [archive: Path.join(tmp_dir, "absent")] ++ opts)
    end

    altered = Path.join(tmp_dir, "altered.tar.gz")
    File.write!(altered, "not the release's archive")

    assert_raise Mix.Error, ~r/has SHA-256/, fn ->
      OtpOverlay.step(release, [archive: altered] ++ opts)
    end
  end

  test "another OTP major, or a release without a runtime, stops the build", %{tmp_dir: tmp_dir} do
    assert_raise Mix.Error, ~r/OTP 29/, fn ->
      OtpOverlay.step(release(tmp_dir, "11.6.0.5", "1.20.3.4"), otp_major: "29")
    end

    assert_raise Mix.Error, ~r/does not include the runtime/, fn ->
      release = release(tmp_dir, "11.6.0.5", "1.20.3.4", erts_source: nil)
      OtpOverlay.step(release, otp_major: "28")
    end
  end

  test "Burrito's NIF moves to the folder the release loads, and code is never removed", %{
    tmp_dir: lib
  } do
    File.mkdir_p!(Path.join(lib, "public_key-1.20.3.8/ebin"))
    nif = "public_key-1.20.3.4/priv/lib/public_key.dll"
    File.mkdir_p!(Path.join(lib, Path.dirname(nif)))
    File.write!(Path.join(lib, nif), "nif")

    assert OtpOverlay.relocate_priv(lib, :public_key, "1.20.3.4", "1.20.3.8") == :ok
    assert File.read!(Path.join(lib, "public_key-1.20.3.8/priv/lib/public_key.dll")) == "nif"
    refute File.exists?(Path.join(lib, "public_key-1.20.3.4"))

    File.mkdir_p!(Path.join(lib, "public_key-1.20.3.4/ebin"))

    assert_raise Mix.Error, ~r/still holds code/, fn ->
      OtpOverlay.relocate_priv(lib, :public_key, "1.20.3.4", "1.20.3.8")
    end
  end

  # ssl 11.6.0.8 is the first OTP 28 version that refuses (CVE-2026-124286). The gate's OTP is
  # older and its container leg's may be, so the probe is shown answering both ways as they move.
  test "the probe says what the running ssl does with a server that sends no certificate" do
    answer = Trinity.TLS.refuses_certificateless_server()

    if OtpOverlay.at_least?(Trinity.TLS.ssl_version(), "11.6.0.8") do
      assert answer == :ok
    else
      assert answer == {:error, {:certificateless_server_accepted, 22}}
    end
  end
end
