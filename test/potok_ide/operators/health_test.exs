defmodule PotokIde.Operators.HealthTest do
  use PotokIde.DataCase, async: true

  alias PotokIde.Operators.Health

  test "the snapshot reads every part, with this machine first" do
    health = Health.snapshot()

    assert [%{node: node, memory: %{total: total}, processes: processes} | _] = health.nodes
    assert node == node()
    assert total > 0 and processes > 0

    # Every machine says which version it runs, and on Fly which deployment.
    assert [%{version: version, deploy: deploy} | _] = health.nodes
    assert version == PotokIde.Version.vsn()
    assert deploy == nil or is_binary(deploy)

    assert %{by_queue: by_queue} = health.jobs
    assert is_list(by_queue)
    assert is_integer(health.process_lag)
    assert %{devices: _, by_platform: _, failed_today: _, failures: _} = health.push
    assert %{files: _, file_bytes: _, database_bytes: database_bytes} = health.storage
    assert database_bytes > 0
    assert %{so_far: _, projected: _, estimating?: _} = health.costs
    assert %{sent: _, failed: _, last_failure_at: _} = health.emails
  end

  test "emails are counted on the machine that sent them" do
    before = Health.node_info().emails

    Health.email_delivered(:sent)
    Health.email_delivered(:failed)

    now = Health.node_info().emails
    assert now.sent >= before.sent + 1
    assert now.failed >= before.failed + 1
    assert %DateTime{} = now.last_failure_at
  end
end
