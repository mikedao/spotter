require "rails_helper"

# Sessions shot for Spotter's earlier plan (training_plan.yml, taken out 2026-11-30) keep a
# copy of their block, so their history reads as it did with the yml gone.
RSpec.describe PracticeSession, "old plan block" do
  def copy(**extra) = { "name" => "Slow groups", "week" => 1, "day" => 1, "day_title" => "Routine and groups", "detail" => "5-shot groups.",
                        "shots" => 20, "per_card" => 10, "group" => 5, "course" => nil, "tags" => [ "Groups" ] }.merge(extra.transform_keys(&:to_s))

  it "reads the block from its copy, and its reference from the columns" do
    linked = build(:practice_session, plan_week: 1, plan_day: 1, plan_block: 2, plan_copy: copy)
    expect(linked.old_plan_block).to have_attributes(name: "Slow groups", week: 1, shots: 20, group: 5, tags: [ "Groups" ])
    expect(linked.plan_ref).to eq("1-1-2")
    expect(linked.group_of).to eq(5)
    expect(linked).to be_plan_session
    expect(linked).not_to be_plan_match_simulation
    expect(build(:practice_session).old_plan_block).to be_nil
    expect(build(:practice_session).plan_ref).to be_nil
  end

  it "counts a match simulation by its tags" do
    match = build(:practice_session, plan_week: 1, plan_day: 6, plan_block: 2, plan_copy: copy(tags: [ "Match simulation" ], group: nil))
    expect(match).to be_plan_match_simulation
    expect(match.group_of).to be_nil
  end

  it "snapshots every shooting block the yml had, for the migration that copied them" do
    blocks = JSON.parse(Rails.root.join("db/data/yml_plan_blocks.json").read)
    expect(blocks["1-1-2"]).to include("name" => "Slow groups", "group" => 5)
    expect(blocks.values).to all(include("name", "week", "day", "detail", "per_card", "tags"))
  end
end
