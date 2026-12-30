# SPDX-FileCopyrightText: Sudo Apt Holdings LLC
# SPDX-License-Identifier: Apache-2.0
defmodule Trinity.TestSupport.AccessWriter do
  @moduledoc """
  Stops the access chain's writer between tests and waits until the registry has forgotten it. The
  registry drops a stopped process a moment after it is down, and a request in that moment would
  be handed the dead one.
  """

  alias Trinity.Receipts
  alias Trinity.Receipts.ChainWriter

  @spec stop() :: :ok
  def stop do
    scope = Receipts.access_scope()
    :ok = Receipts.stop_writer(scope)
    wait_until_forgotten(scope, 200)
  end

  defp wait_until_forgotten(_scope, 0),
    do: raise("the access chain's writer is still registered after it was stopped")

  defp wait_until_forgotten(scope, left) do
    if ChainWriter.whereis(scope) do
      Process.sleep(5)
      wait_until_forgotten(scope, left - 1)
    else
      :ok
    end
  end
end
