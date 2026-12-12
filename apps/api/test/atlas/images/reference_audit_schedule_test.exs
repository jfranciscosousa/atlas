defmodule Atlas.Images.ReferenceAuditScheduleTest do
  use ExUnit.Case, async: true

  alias Atlas.Images.ReferenceAudit

  test "the job runs weekly on the maintenance queue" do
    config = Application.fetch_env!(:atlas, Oban)
    assert {"0 3 * * 0", ReferenceAudit} in config[:cron][:crontab]
    assert config[:queues][:maintenance] == 2
    assert ReferenceAudit.new(%{}).changes.queue == "maintenance"
  end
end
