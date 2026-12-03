require "rails_helper"

# Sending a session to CompetitiveShooter.org whole (fl-shooters docs/plans/spotter-sessions.md).
RSpec.describe SiteSessionSender do
  let(:user) { create(:user, cso_api_key: SitePlanHelpers::KEY) }
  let(:block) { SitePlan::Block.from(air_block_json, day_on: Date.new(2026, 11, 11), day_url: "https://competitiveshooter.org/d") }
  let(:session) { create(:practice_session, user:, status: "ended", ended_at: Time.zone.parse("2026-11-11 16:00")) }
  let(:card) { create(:card, practice_session: session) }
  let!(:sent) { stub_site_sessions }

  def linked! = session.update_columns(site_block_id: block.id, site_block: block.stored)

  it "sends the session whole: each card's shots as called, in firing order, y down, sighters flagged in their place, unscored captures left out" do
    linked!
    gun = create(:gun, user:, name: "FWB")
    pellet = create(:pellet, user:, name: "RWS Meisterkugeln", lot: "1234")
    session.update!(gun:, pellet:)
    late = create(:shot, card:, ring: 9, decimal_score: 9.4, x_mm: 3.0, y_mm: 4.0, fired_at: Time.zone.parse("2026-11-11 15:40"))
    create(:shot, card:, ring: 10, inner_ten: true, decimal_score: 10.6, x_mm: 0.5, y_mm: -0.2, fired_at: Time.zone.parse("2026-11-11 15:35:00.347"))
    create(:shot, card:, stage: "sighter", ring: 9, decimal_score: 9.2, x_mm: -6.0, y_mm: 7.5, series: 1, fired_at: Time.zone.parse("2026-11-11 15:32"))
    create(:shot, card:, status: "unscored", ring: nil, fired_at: Time.zone.parse("2026-11-11 15:33"))
    create(:shot, card: create(:card, practice_session: session), ring: 8, decimal_score: 8.1, x_mm: -9.0, y_mm: 9.0, fired_at: Time.zone.parse("2026-11-11 15:45"))
    late.update_columns(call_ring: 8, call_decimal: 8.7)

    expect(described_class.new(session.reload).call).to be(true)

    body = sent.sole
    expect(body).to include(session_id: session.engine_session_id, target: "pistol", name: "Practice", started_at: "2026-11-11T20:30:00Z",
                            whole_rings: true, series_size: 10, gun: "FWB", pellet: "RWS Meisterkugeln", lot: "1234", rounds_fired: 4, block_id: 813)
    expect(body).not_to have_key(:restore)
    expect(body[:cards]).to eq([
      { shots: [ { value: "9", decimal: 9.2, at: "2026-11-11T20:32:00.000Z", x_mm: -6.0, y_mm: -7.5, sighter: true },
                 { value: "X", decimal: 10.6, at: "2026-11-11T20:35:00.347Z", x_mm: 0.5, y_mm: 0.2 },
                 { value: "8", decimal: 8.7, at: "2026-11-11T20:40:00.000Z", x_mm: 3.0, y_mm: -4.0 } ] },
      { shots: [ { value: "8", decimal: 8.1, at: "2026-11-11T20:45:00.000Z", x_mm: -9.0, y_mm: -9.0 } ] }
    ])
    expect(session.reload).to have_attributes(site_send_error: nil, site_sent_digest: be_present,
                                              site_url: "https://competitiveshooter.org/air_sessions/Ab3kQ9xz",
                                              site_share_url: "https://competitiveshooter.org/air_sessions/Ab3kQ9xz/share")
    expect(session.site_sent_result.dig("block", "recorded", "shots")).to eq(3)
  end

  it "flags a shot out of time as a 0 at its place, and numbers a match's series" do
    session.update_columns(course: "match", site_wanted: true)
    create(:shot, card:, penalty: "late", ring: 10, x_mm: 1.0, y_mm: 1.0, series: 2)
    described_class.new(session.reload).call
    expect(sent.sole[:cards].first[:shots].first).to eq(value: "0", penalized: true, at: card.shots.first.fired_at.utc.iso8601(3), x_mm: 1.0, y_mm: -1.0, series: 2)
    expect(sent.sole[:name]).to eq("Match")
  end

  it "skips a send with nothing new, unless asked again, and sends nothing for a session with no shots or only sighters" do
    linked!
    described_class.new(session).call
    expect(sent).to be_empty

    create(:shot, card:, stage: "sighter")
    expect(described_class.new(session.reload).call).to be(true)
    expect(sent).to be_empty

    create(:shot, card:)
    2.times { described_class.new(session.reload).call }
    expect(sent.size).to eq(1)

    described_class.new(session).call(force: true)
    expect(sent.size).to eq(2)
  end

  it "keeps what went wrong, and tries again next time" do
    linked!
    create(:shot, card:)
    allow_any_instance_of(CompetitiveShooter).to receive(:send_session!).and_raise(CompetitiveShooter::Error, "Couldn't reach CompetitiveShooter.org (SocketError).")

    expect(described_class.new(session.reload).call).to be(false)
    expect(session.reload.site_send_error).to include("Couldn't reach")
    expect(session.site_sent_at).to be_nil
  end

  it "sends a plan session when it ends and after a call on review; any other only once the shooter sent it; never while it runs" do
    live = create(:practice_session, user:, status: "shooting")
    live.update_columns(site_block_id: block.id, site_block: block.stored)
    shot = create(:shot, card: create(:card, practice_session: live))
    expect(sent).to be_empty

    live.update!(status: "ended", ended_at: Time.current)
    expect(sent.size).to eq(1)

    shot.reload.record_call!(ring: 8)
    expect(sent.size).to eq(2)
    expect(sent.last[:cards].first[:shots].first[:value]).to eq("8")

    other = create(:practice_session, user:, status: "shooting")
    other_shot = create(:shot, card: create(:card, practice_session: other))
    other.update!(status: "ended", ended_at: Time.current)
    expect(sent.size).to eq(2)

    other.update_columns(site_wanted: true)
    other_shot.reload.record_call!(ring: 7)
    expect(sent.size).to eq(3)
    expect(sent.last).not_to have_key(:block_id)
  end

  it "stops once the site says the shooter deleted it there, until sent again on purpose" do
    session.update_columns(site_wanted: true)
    create(:shot, card:)
    allow_any_instance_of(CompetitiveShooter).to receive(:send_session!).and_raise(CompetitiveShooter::Gone, "You deleted this session on the site.")

    expect(described_class.new(session.reload).call).to be(false)
    expect(session.reload.site_deleted_at).to be_present
    expect(session.site_send_error).to be_nil

    sent = stub_site_sessions
    described_class.later(session)
    expect(sent).to be_empty

    described_class.new(session).call(force: true)
    expect(sent.sole[:restore]).to be(true)
    expect(session.reload.site_deleted_at).to be_nil
  end

  it "deletes the session on the site when it is deleted here, if it was ever sent" do
    deleted = stub_site_deletes
    create(:shot, card:)
    session.destroy!
    expect(deleted).to be_empty
    expect(sent).to be_empty

    sent_one = create(:practice_session, user:, status: "ended", ended_at: Time.current, site_url: "https://competitiveshooter.org/air_sessions/x")
    sent_one.destroy!
    expect(deleted).to eq([ sent_one.engine_session_id ])
  end
end
