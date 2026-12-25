defmodule Atlas.Images.ReferenceAuditScheduleTest do
  use ExUnit.Case, async: true

  alias Atlas.Images.ReferenceAudit

  test "the job is scheduled on a queue that runs" do
    config = Application.fetch_env!(:atlas, Oban)
    assert List.keymember?(config[:cron][:crontab], ReferenceAudit, 1)
    assert ReferenceAudit.new(%{}).changes.queue == "maintenance"
    assert config[:queues][:maintenance]
  end
end
