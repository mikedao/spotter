require "rails_helper"
require "view_component/test_helpers"

# A plan block that sets the pace (the site's "Rhythm series": one shot every 30
# to 40 seconds): the range screen counts the seconds since the last shot.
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

  it "reads the pace from the plan block's instructions" do
    expect(session.rhythm).to be_nil
    link!(rhythm)
    expect(session.reload.rhythm).to eq(30...40)
    link!("Keep the sight picture two seconds after every break. Twenty shots.")
    expect(session.reload.rhythm).to be_nil
  end

  it "shows the shot's age and the window on the range screen, only for a paced block" do
    shot = create(:shot, card:, number: 1, fired_at: 12.seconds.ago)
    expect(render_inline(LivePanelComponent.new(session:, section: :latest)).css("[data-controller='shot-clock']")).to be_empty

    link!(rhythm)
    render_inline(LivePanelComponent.new(session: session.reload, section: :latest))
    clock = page.find("[data-controller='shot-clock']")
    expect(clock["data-shot-clock-age-ms-value"].to_i).to be_within(1500).of(12_000)
    expect(clock["data-shot-clock-from-value"]).to eq "30"
    expect(clock["data-shot-clock-to-value"]).to eq "40"
    expect(clock).to have_text("since shot · 30–40 s")

    session.update_columns(ended_at: Time.current)
    expect(render_inline(described_class.new(session: session.reload, shot:)).to_html).to be_blank
  end
end
