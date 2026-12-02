require "rails_helper"
require "view_component/test_helpers"

# The range screen counts the seconds since the last shot in every live session
# (unless hidden in Settings); a plan block that sets the pace (the site's "Rhythm
# series": one shot every 30 to 40 seconds) colours it, and Settings says when it beeps.
RSpec.describe ShotClockComponent, type: :component do
  include ViewComponent::TestHelpers

  let(:user) { create(:user) }
  let(:rhythm) { "10-shot series, one shot every 30 to 40 seconds. Even gaps should mean even scores. Twenty shots." }
  let(:session) { create(:practice_session, user:, status: "shooting") }
  let(:card) { create(:card, practice_session: session, number: 1) }

  def link!(instructions)
    session.update_columns(site_block_id: 822, site_block: { "id" => 822, "kind" => "air", "name" => "Rhythm series",
                                                             "instructions" => instructions, "day_on" => "2026-12-02" })
  end

  def clock = page.find("[data-controller='shot-clock']")
  def render_latest = render_inline(LivePanelComponent.new(session: session.reload, section: :target))

  it "reads the pace from the plan block's instructions" do
    expect(session.rhythm).to be_nil
    link!(rhythm)
    expect(session.reload.rhythm).to eq(30...40)
    link!("Keep the sight picture two seconds after every break. Twenty shots.")
    expect(session.reload.rhythm).to be_nil
  end

  it "shows in every live session: plain without a pace, no beeps by default" do
    create(:shot, card:, number: 1, fired_at: 12.seconds.ago)
    render_latest
    expect(clock["data-shot-clock-age-ms-value"].to_i).to be_within(1500).of(12_000)
    expect(clock["data-shot-clock-from-value"]).to be_nil
    expect(JSON.parse(clock["data-shot-clock-beeps-value"])).to eq []
    expect(clock).to have_text("since shot")
  end

  it "takes the plan's window, and beeps at its ends by default" do
    create(:shot, card:, number: 1, fired_at: 12.seconds.ago)
    link!(rhythm)
    render_latest
    expect(clock["data-shot-clock-from-value"]).to eq "30"
    expect(clock["data-shot-clock-to-value"]).to eq "40"
    expect(JSON.parse(clock["data-shot-clock-beeps-value"])).to eq [ 30, 40 ]
    expect(clock).to have_text("30–40 s")
  end

  it "beeps when Settings say, in any session, or never; and hides when asked" do
    shot = create(:shot, card:, number: 1, fired_at: 12.seconds.ago)
    user.update!(shot_clock_beeps: "20,35,50")
    render_latest
    expect(JSON.parse(clock["data-shot-clock-beeps-value"])).to eq [ 20, 35, 50 ]

    link!(rhythm)
    user.update!(shot_clock_beeps: "none")
    render_latest
    expect(JSON.parse(clock["data-shot-clock-beeps-value"])).to eq []

    user.update!(shot_clock: false)
    expect(render_inline(described_class.new(session: session.reload, shot:)).to_html).to be_blank
  end

  it "stops while scoring is paused, and starts again from 0 at Resume" do
    shot = create(:shot, card:, number: 1, fired_at: 40.seconds.ago)
    session.update!(status: "paused")
    render_inline(described_class.new(session: session.reload, shot:))
    expect(clock["data-shot-clock-stopped-value"]).to eq "true"
    expect(clock).to have_text("–:––").and have_text("paused")

    session.update!(status: "resuming", scoring_resumed_at: 2.seconds.ago)
    render_inline(described_class.new(session: session.reload, shot:))
    expect(clock).to have_text("paused")   # until the engine has the card again

    session.update!(status: "ready")
    render_inline(described_class.new(session: session.reload, shot:))
    expect(clock["data-shot-clock-stopped-value"]).to be_nil
    expect(clock["data-shot-clock-age-ms-value"].to_i).to be_within(1500).of(2_000)

    later = create(:shot, card:, number: 2, fired_at: 1.second.ago)   # a shot after the resume counts as usual
    render_inline(described_class.new(session: session.reload, shot: later))
    expect(clock["data-shot-clock-age-ms-value"].to_i).to be_within(1500).of(1_000)
  end

  it "counts a shot plotted by hand from when it was placed, not from when it was fired" do
    shot = create(:shot, card:, number: 1, fired_at: 90.seconds.ago, pinpointed_at: 3.seconds.ago)
    render_inline(described_class.new(session: session.reload, shot:))
    expect(clock["data-shot-clock-age-ms-value"].to_i).to be_within(1500).of(3_000)
  end

  it "is not shown once the session is over" do
    shot = create(:shot, card:, number: 1, fired_at: 12.seconds.ago)
    session.update_columns(ended_at: Time.current)
    expect(render_inline(described_class.new(session: session.reload, shot:)).to_html).to be_blank
  end
end
