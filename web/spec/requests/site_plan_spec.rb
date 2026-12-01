require "rails_helper"

# Running the air blocks of the plan on CompetitiveShooter.org (fl-shooters
# docs/plans/training-plans.md "The Spotter link"): today's blocks on Practice, a session
# started for one, its shots sent there when it ends, and "Count it as…" afterwards.
RSpec.describe "The training plan on CompetitiveShooter.org" do
  let(:user) { create(:user, cso_api_key: SitePlanHelpers::KEY) }
  let(:today) { Time.zone.today }
  let!(:sent) { stub_site_sessions(block: { "done" => true }) }

  before { sign_in(user) }

  def page = CGI.unescapeHTML(response.body)

  describe "Practice" do
    it "shows today's air blocks to start, what's in, the blank-paper one to tick there, and the day's other work" do
      white = air_block_json(id: 814, name: "Shoot the white", variant: "air_shoot_the_white", scored: false, shots: 10, series_size: 10)
      done = air_block_json(id: 815, name: "Easy lane", done: true, role: "extra", shots: 10, series_size: 10)
      stub_site_days([ site_day_json(today, blocks: [ air_block_json(recorded: { "shots" => 12 }), white, done ]) ])

      get practice_sessions_path
      expect(page).to include("from CompetitiveShooter.org", "5-shot groups", "12 of 20 shots in", "Twenty shots in 5-shot groups",
                                       "Start the session", "Easy lane", "✓ done", "Shoot it again",
                                       "Shoot the white</strong> is on blank paper", "Also today: Hold drills ✓",
                                       "Open the day on CompetitiveShooter.org")
      expect(page).to include(%(name="site_block" value="813"), %(name="site_block" value="815"))
      expect(page).not_to include(%(name="site_block" value="814"))
    end

    it "says so with no plan there, or the site out of reach, and shows nothing without a key" do
      stub_site_days(nil)
      get practice_sessions_path
      expect(page).to include("No plan under way", "Make one there")

      stub_site_days(error: "Couldn't reach CompetitiveShooter.org (SocketError). Check the connection and try again.")
      get practice_sessions_path
      expect(page).to include("Couldn't load your plan", "Couldn't reach")

      user.update!(cso_api_key: nil)
      get practice_sessions_path
      expect(page).not_to include("from CompetitiveShooter.org")
    end

    it "says a rest day is one" do
      stub_site_days([ site_day_json(today, kind: "rest", blocks: []) ])
      get practice_sessions_path
      expect(page).to include("Rest day")
    end
  end

  describe "starting a session for a block" do
    let(:started) { create(:practice_session, user:, started_at: Time.current) }
    let(:start) { { practice_session: { target: "pistol", per_card: "10", camera: "0", mic: "none", mode: "plan", group_of: "5" } } }

    before do
      stub_site_days([ site_day_json(today, blocks: [ air_block_json, air_block_json(id: 820, name: "Air match simulation", variant: "air_match_simulation", shots: 60, series_size: 10) ]) ])
      allow(CameraProbe).to receive(:run!)
      allow(RigCheck).to receive(:stop_for!)
      user.update!(last_camera: "0", last_mic: "none")
    end

    it "preloads the Start step with the block and links the session Start makes to it" do
      post setup_path, params: { site_block: 813 }
      expect(user.reload.setup_site_block["id"]).to eq(813)

      get setup_start_path
      expect(page).to include("From your training plan", "5-shot groups", "Week 2 · #{today.strftime("%a %b %-d")} · Hold",
                                       "20 shots", "2 cards of 10", "5-shot groups measured live", "Counts for your plan on CompetitiveShooter.org")

      expect(EngineRunner).to receive(:start!).with(hash_including(course: nil)).and_return(started)
      post practice_sessions_path, params: start
      expect(started.reload).to have_attributes(site_block_id: 813, group_of: 5, plan_week: nil)
      expect(started.site_found.name).to eq("5-shot groups")
      expect(user.reload.setup_site_block).to be_nil
    end

    it "runs the air match simulation as a match" do
      post setup_path, params: { site_block: 820 }
      expect(EngineRunner).to receive(:start!).with(hash_including(course: "match")).and_return(started)
      post practice_sessions_path, params: start
      expect(started.reload.site_block_id).to eq(820)
    end

    it "starts an ordinary session when something else is picked, and ignores a block it wasn't offered" do
      post setup_path, params: { site_block: 813 }
      allow(EngineRunner).to receive(:start!).and_return(started)
      post practice_sessions_path, params: { practice_session: start[:practice_session].merge(mode: "") }
      expect(started.reload.site_block_id).to be_nil

      post setup_path, params: { site_block: 999 }
      expect(user.reload.setup_site_block).to be_nil
      post setup_path
      expect(user.reload.setup_site_block).to be_nil
    end
  end

  describe "a session's page" do
    let(:block) { SitePlan::Block.from(air_block_json, day_on: today, day_url: "https://competitiveshooter.org/day", day_week: 2, day_theme: "Hold") }
    let(:session) { create(:practice_session, user:, status: "shooting", started_at: Time.current) }

    before do
      allow(EngineRunner).to receive(:reconcile!)   # no engine runs here: it would end the session
      session.update_columns(site_block_id: block.id, site_block: block.stored)
      create(:shot, card: create(:card, practice_session: session))
    end

    it "keeps the block's instructions in view, sends the shots when it ends and says how that went" do
      get practice_session_path(session)
      expect(page).to include("Twenty shots in 5-shot groups", "go to your plan on CompetitiveShooter.org when you finish")

      session.update!(status: "ended", ended_at: Time.current)
      expect(sent.size).to eq(1)

      get practice_session_path(session)
      expect(page).to include("Sent to your plan: 1 of 20 shots · 5-shot groups done ✓")
      expect(page).not_to include("Send again")
    end

    it "says why it wasn't sent, and sends again on request" do
      allow_any_instance_of(CompetitiveShooter).to receive(:send_session!).and_raise(CompetitiveShooter::Error, "CompetitiveShooter.org said: the plan is gone.")
      session.update!(status: "ended", ended_at: Time.current)

      get practice_session_path(session)
      expect(page).to include("Not sent to your plan: CompetitiveShooter.org said: the plan is gone.", "Send again")

      post site_send_practice_session_path(session)
      expect(flash[:alert]).to include("the plan is gone")

      stub_site_sessions
      post site_send_practice_session_path(session)
      expect(flash[:notice]).to eq("Sent to CompetitiveShooter.org.")
      expect(session.reload.site_send_error).to be_nil
    end
  end

  describe "Count it as…" do
    let(:session) { create(:practice_session, user:, status: "ended", started_at: Time.current, ended_at: Time.current) }

    before do
      stub_site_days([ site_day_json(today) ])
      create(:shot, card: create(:card, practice_session: session))
    end

    it "offers the day's air blocks for a finished session nobody linked, links it and sends its shots" do
      get practice_session_path(session)
      expect(page).to include("Not counted for your training plan", "Count it as 5-shot groups")

      patch site_link_practice_session_path(session), params: { block: 813 }
      expect(flash[:notice]).to eq("Counted for the plan: 5-shot groups.")
      expect(session.reload.site_block_id).to eq(813)
      expect(sent.size).to eq(1)

      get practice_session_path(session)
      expect(page).not_to include("Count it as")
    end

    it "won't link a block of another day, a match block to practice, or a session from before last week" do
      stub_site_days([ site_day_json(today, blocks: [ air_block_json(id: 820, variant: "air_match_simulation") ]) ])
      patch site_link_practice_session_path(session), params: { block: 820 }
      expect(flash[:alert]).to include("can't be counted")

      patch site_link_practice_session_path(session), params: { block: 813 }
      expect(flash[:alert]).to include("can't be counted")

      old = create(:practice_session, user:, status: "ended", started_at: 10.days.ago, ended_at: 10.days.ago)
      stub_site_days([ site_day_json(10.days.ago.to_date) ])
      get practice_session_path(old)
      expect(page).not_to include("Count it as")
      expect(session.reload.site_block_id).to be_nil
    end
  end

  it "leaves plan sessions out of the Journal's numbers, except a match simulation" do
    plain = create(:practice_session, user:, status: "ended", ended_at: Time.current)
    linked = create(:practice_session, user:, status: "ended", ended_at: Time.current)
    linked.update_columns(site_block_id: 813, site_block: SitePlan::Block.from(air_block_json, day_on: today, day_url: "u").stored)
    sim = create(:practice_session, user:, status: "ended", ended_at: Time.current)
    sim.update_columns(site_block_id: 820, site_block: SitePlan::Block.from(air_block_json(variant: "air_match_simulation"), day_on: today, day_url: "u").stored)

    expect([ plain, linked, sim ].map { SessionSummary.new(it.reload).counted? }).to eq([ true, false, true ])
  end
end
