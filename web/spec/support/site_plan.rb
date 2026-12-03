# Stands in for CompetitiveShooter.org's training plan and sessions API (SitePlan, SiteSessionSender):
# the days it answers, and every session sent to it.
module SitePlanHelpers
  KEY = "csk_#{'a' * 32}".freeze

  def air_block_json(id: 813, **extra)
    { "id" => id, "kind" => "air", "role" => "main", "name" => "5-shot groups", "minutes" => 20, "done" => false,
      "variant" => "air_groups", "theme" => "hold", "scored" => true,
      "instructions" => "Twenty shots in 5-shot groups. Judge the size of each group and where it sits, not the score.",
      "shots" => 20, "series_size" => 5, "series" => 4,
      "recorded" => { "source" => nil, "shots" => 0, "total" => 0, "x" => 0 } }.merge(extra.transform_keys(&:to_s))
  end

  def site_day_json(date = Time.zone.today, blocks: [ air_block_json ], **extra)
    { "date" => date.iso8601, "week" => 2, "kind" => "training", "theme" => "hold", "theme_name" => "Hold", "done" => false,
      "today" => date == Time.zone.today, "url" => "https://competitiveshooter.org/training/plans/Xb3kQ9/days/#{date.iso8601}",
      "blocks" => [ { "id" => 800, "kind" => "dry", "role" => "warmup", "name" => "Hold drills", "minutes" => 10, "done" => true }, *blocks ] }
      .merge(extra.transform_keys(&:to_s))
  end

  # The site answers `days` (or raises `error`) for any range asked.
  def stub_site_days(days = [ site_day_json ], error: nil)
    plan = { "id" => "Xb3kQ9", "starts_on" => "2026-12-01", "ends_on" => "2027-02-27", "url" => "https://competitiveshooter.org/training" }
    allow_any_instance_of(CompetitiveShooter).to receive(:training_days) do |_, from:, to:|
      raise CompetitiveShooter::Error, error if error

      { "plan" => days ? plan : nil, "days" => Array(days).select { Date.iso8601(it["date"]).between?(from, to) } }
    end
  end

  # Every send_session! lands in the returned list (its body); the site answers where the session
  # lives, with `block` merged into the block's part when one was named, or raises `error` (a message,
  # or an exception such as CompetitiveShooter::Gone.new("…")).
  def stub_site_sessions(block: { "done" => false, "day_done" => false }, error: nil)
    sent = []
    allow_any_instance_of(CompetitiveShooter).to receive(:send_session!) do |_, **body|
      raise(error.is_a?(Exception) ? error : CompetitiveShooter::Error.new(error)) if error

      sent << body
      answer = { "id" => "Ab3kQ9xz", "url" => "https://competitiveshooter.org/air_sessions/Ab3kQ9xz",
                 "share_url" => "https://competitiveshooter.org/air_sessions/Ab3kQ9xz/share", "shots" => body[:cards].sum { |c| c[:shots].count { !it[:sighter] } } }
      if body[:block_id]
        answer["block"] = { "id" => body[:block_id], "recorded" => { "source" => "spotter", "shots" => answer["shots"] } }.merge(block)
      end
      answer
    end
    sent
  end

  # Every delete_session! lands in the returned list (the session id).
  def stub_site_deletes
    deleted = []
    allow_any_instance_of(CompetitiveShooter).to receive(:delete_session!) { |_, id| deleted << id; true }
    deleted
  end
end

RSpec.configure { it.include SitePlanHelpers }
