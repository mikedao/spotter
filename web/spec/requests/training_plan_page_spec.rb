require "rails_helper"

# The menu's "Training plan" (2026-11-30): plans live on CompetitiveShooter.org, so the page
# shows today's air pistol work from there, or says where plans are made and how to connect.
RSpec.describe "The Training plan page", type: :request do
  let(:user) { create(:user) }

  before { sign_in(user) }

  def page = CGI.unescapeHTML(response.body)

  it "says where plans live and how to connect, without a key" do
    get training_plan_path
    expect(page).to include("Training plans live on CompetitiveShooter.org", "https://competitiveshooter.org/training",
                            "Read your training plan and send air scores", settings_path)
    expect(page).not_to include("Spotter's earlier plan")
  end

  it "shows today's blocks and the way to the whole plan, with a key" do
    user.update!(cso_api_key: SitePlanHelpers::KEY)
    stub_site_days
    get training_plan_path
    expect(page).to include("5-shot groups", "Start the session", "Your whole plan on CompetitiveShooter.org")
  end

  it "says so when no plan is under way there" do
    user.update!(cso_api_key: SitePlanHelpers::KEY)
    stub_site_days(nil)
    get training_plan_path
    expect(page).to include("No plan under way", "Make one there")
    expect(page).not_to include("Your whole plan")
  end

  it "points to the Journal when there are sessions from the earlier plan" do
    create(:practice_session, user:, plan_week: 1, plan_day: 1, plan_block: 2, plan_copy: { "name" => "Slow groups" })
    get training_plan_path
    expect(page).to include("Spotter's earlier plan", journal_path)
  end

  it "shows an old plan session's block from its copy, with no link to a day page" do
    session = create(:practice_session, user:, ended_at: Time.current, status: "ended", plan_week: 1, plan_day: 1, plan_block: 2,
                                        plan_copy: { "name" => "Slow groups", "week" => 1, "day" => 1, "detail" => "Same routine every shot.",
                                                     "shots" => 20, "per_card" => 10, "group" => 5, "tags" => [ "Groups" ] })
    allow(EngineRunner).to receive(:reconcile!)
    get practice_session_path(session)
    expect(page).to include("Slow groups", "Week 1 · Day 1", "Same routine every shot.", "Spotter's earlier training plan")
    expect(page).not_to include("/plan/1/1")
  end
end
