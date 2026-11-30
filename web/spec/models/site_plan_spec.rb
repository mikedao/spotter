require "rails_helper"

RSpec.describe SitePlan do
  let(:user) { create(:user, cso_api_key: SitePlanHelpers::KEY) }
  let(:today) { Time.zone.today }

  it "reads today's day from the site, air blocks in full, the blank-paper one apart" do
    white = air_block_json(id: 814, name: "Shoot the white", variant: "air_shoot_the_white", scored: false, shots: 10, series_size: 10, series: 1)
    stub_site_days([ site_day_json(today, blocks: [ air_block_json, white ]) ])
    plan = described_class.new(user)

    expect(plan).to be_live
    day = plan.today
    expect(day).to have_attributes(on: today, week: 2, theme_name: "Hold", done: false)
    expect(day.blocks.map(&:name)).to eq([ "Hold drills", "5-shot groups", "Shoot the white" ])
    expect(day.runnable.map(&:id)).to eq([ 813 ])
    expect(day.unscored_air.map(&:name)).to eq([ "Shoot the white" ])

    block = day.runnable.first
    expect(block).to have_attributes(shots: 20, per_card: 10, group: 5, course: nil, day_on: today)
    expect(SitePlan::Block.from_stored(block.stored)).to eq(block)
  end

  it "runs the air match simulation as a match, and a 10-shot series as one per card" do
    sim = air_block_json(variant: "air_match_simulation", shots: 60, series_size: 10, series: 6)
    stub_site_days([ site_day_json(today, blocks: [ sim ]) ])

    expect(described_class.new(user).today.runnable.first).to have_attributes(course: "match", group: nil, per_card: 10, match_simulation?: true)
  end

  it "reads the week through today in one call, and asks for an older day on its own" do
    stub_site_days([ site_day_json(today - 3), site_day_json(today - 10) ])
    plan = described_class.new(user)

    expect(plan.day(today - 3).on).to eq(today - 3)
    expect(plan.today).to be_nil
    expect(plan.day(today - 10).on).to eq(today - 10)
  end

  it "has nothing without a key, without a plan, or with the site out of reach, and says why" do
    expect(described_class.new(create(:user)).today).to be_nil

    stub_site_days(nil)
    expect(described_class.new(user)).not_to be_live

    stub_site_days(error: "Couldn't reach CompetitiveShooter.org (SocketError).")
    plan = described_class.new(user)
    expect(plan.today).to be_nil
    expect(plan.error).to include("Couldn't reach")
  end
end
