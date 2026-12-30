# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
defmodule ReleaseCompositionTest do
  @moduledoc """
  Slice 133, AC12. The Linux Burrito bundle carries no exla. The release's applications are
  computed in `mix.exs`, so this asserts on the function `releases/0` calls for the desktop
  release, for each target `package.yml` builds. The artifact's size and its
  `TRINITY_SMOKE_EXLA` line are the package run's half and are cited in the proof.
  """
  use ExUnit.Case, async: true

  test "the Linux bundle leaves exla out" do
    linux = Trinity.MixProject.desktop_release_applications("linux_x86_64")
    refute Keyword.has_key?(linux, :exla)
  end

  test "macOS and Windows bundles, and a build with no target, keep what the host declares" do
    for target <- ["macos_aarch64", "windows_x86_64", nil] do
      assert Trinity.MixProject.desktop_release_applications(target) == headless()
    end
  end

  test "the headless release still carries exla where the host declares it" do
    case :os.type() do
      {:win32, _} -> assert headless() == []
      _ -> assert headless()[:exla] == :load
    end
  end

  # ADR-0014: the desktop's runtime has no patched ssl or public_key, so the release builds its
  # own before it is assembled. What the built binary loads is `TRINITY_SMOKE_TLS`'s to say.
  test "the desktop release replaces ssl and public_key before it is assembled" do
    steps = Trinity.MixProject.project()[:releases][:desktop][:steps]

    assert [first, :assemble | _] = steps
    assert inspect(first) == "&Trinity.OtpOverlay.step/1"
  end

  # Burrito unpacks into a folder named for the application version and does not unpack over one,
  # so a release that changes what it ships has to move every one of these together.
  test "every file that states the application version agrees with mix.exs" do
    version = Trinity.MixProject.project()[:version]
    read = &(&1 |> File.read!() |> String.replace("\r\n", "\n"))
    in_package = ~r/^name = "trinity"\nversion = "([^"]+)"$/m

    stated = %{
      "src-tauri/tauri.conf.json" => Jason.decode!(read.("src-tauri/tauri.conf.json"))["version"],
      "src-tauri/Cargo.toml" => captured(in_package, read.("src-tauri/Cargo.toml")),
      "src-tauri/Cargo.lock" => captured(in_package, read.("src-tauri/Cargo.lock"))
    }

    assert stated == Map.new(stated, fn {file, _} -> {file, version} end)
  end

  defp captured(pattern, text), do: pattern |> Regex.run(text) |> List.last()

  defp headless, do: Trinity.MixProject.project()[:releases][:headless][:applications]
end
