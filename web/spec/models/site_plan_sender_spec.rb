require "rails_helper"

RSpec.describe SitePlanSender do
  let(:user) { create(:user, cso_api_key: SitePlanHelpers::KEY) }
  let(:block) { SitePlan::Block.from(air_block_json, day_on: Date.new(2026, 11, 11), day_url: "https://competitiveshooter.org/d") }
  let(:session) { create(:practice_session, user:, status: "ended", ended_at: Time.zone.parse("2026-11-11 16:00")) }
  let(:card) { create(:card, practice_session: session) }
  let!(:sent) { stub_site_results }

  before { session.update_columns(site_block_id: block.id, site_block: block.stored) }

  it "sends the shots as called, in firing order, y down, sighters and unscored captures left out" do
    late = create(:shot, card:, ring: 9, decimal_score: 9.4, x_mm: 3.0, y_mm: 4.0, fired_at: Time.zone.parse("2026-11-11 15:40"))
    create(:shot, card:, ring: 10, inner_ten: true, decimal_score: 10.6, x_mm: 0.5, y_mm: -0.2, fired_at: Time.zone.parse("2026-11-11 15:35"))
    create(:shot, card:, stage: "sighter", fired_at: Time.zone.parse("2026-11-11 15:32"))
    create(:shot, card:, status: "unscored", ring: nil, fired_at: Time.zone.parse("2026-11-11 15:33"))
    late.update_columns(call_ring: 8, call_decimal: 8.7)

    expect(described_class.new(session.reload).call).to be(true)

    expect(sent.size).to eq(1)
    expect(sent.first).to include(block_id: 813, session_id: session.engine_session_id)
    expect(sent.first[:shots]).to eq([
      { value: "X", at: "2026-11-11T20:35:00Z", decimal: 10.6, x_mm: 0.5, y_mm: 0.2 },
      { value: "8", at: "2026-11-11T20:40:00Z", decimal: 8.7, x_mm: 3.0, y_mm: -4.0 }
    ])
    expect(session.reload).to have_attributes(site_send_error: nil, site_sent_digest: be_present)
    expect(session.site_sent_result["recorded"]["shots"]).to eq(2)
  end

  it "counts a shot out of time as a 0" do
    create(:shot, card:, penalty: "late", ring: 10)
    described_class.new(session.reload).call
    expect(sent.first[:shots].first).to include(value: "0")
    expect(sent.first[:shots].first).not_to have_key(:decimal)
  end

  it "skips a send with nothing new, unless asked again, and sends nothing for a session with no shots" do
    described_class.new(session).call
    expect(sent).to be_empty

    create(:shot, card:)
    2.times { described_class.new(session.reload).call }
    expect(sent.size).to eq(1)

    described_class.new(session).call(force: true)
    expect(sent.size).to eq(2)
  end

  it "keeps what went wrong, and tries again next time" do
    create(:shot, card:)
    allow_any_instance_of(CompetitiveShooter).to receive(:send_result!).and_raise(CompetitiveShooter::Error, "Couldn't reach CompetitiveShooter.org (SocketError).")

    expect(described_class.new(session.reload).call).to be(false)
    expect(session.reload.site_send_error).to include("Couldn't reach")
    expect(session.site_sent_at).to be_nil
  end

  it "sends when a linked session ends, again after a call on review, and never for an unlinked one or while it runs" do
    live = create(:practice_session, user:, status: "shooting")
    live.update_columns(site_block_id: block.id, site_block: block.stored)
    shot = create(:shot, card: create(:card, practice_session: live))
    expect(sent).to be_empty

    live.update!(status: "ended", ended_at: Time.current)
    expect(sent.size).to eq(1)

    shot.reload.record_call!(ring: 8)
    expect(sent.size).to eq(2)
    expect(sent.last[:shots].first[:value]).to eq("8")

    unlinked = create(:practice_session, user:, status: "shooting")
    create(:shot, card: create(:card, practice_session: unlinked))
    unlinked.update!(status: "ended", ended_at: Time.current)
    expect(sent.size).to eq(2)
  end

  it "sends nothing while a session is deleted" do
    create(:shot, card:)
    session.destroy!
    expect(sent).to be_empty
  end
end
