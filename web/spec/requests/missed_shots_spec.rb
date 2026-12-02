require "rails_helper"

# "Missed shot" on the live range screen: the scorer missed a hole, so instead of
# clapping, the shooter asks the engine to look now (POST /missed to its live
# view). The plot dialog waits for the answer: the engine's score, or a capture to
# plot - and a plotted shot is told to the engine (POST /plotted).
RSpec.describe "Missed shot" do
  let(:user) { create(:user) }
  let(:engine) { TCPServer.new("127.0.0.1", 0) }
  let(:log) do
    Rails.root.join("tmp/missed-shot-engine.log").tap do
      it.write("  report a missed shot: POST /missed\n  plotted shots: POST /plotted\n")
    end
  end
  let(:session) do
    create(:practice_session, user:, status: "shooting", stream_port: engine.addr[1], run_token: "tok-7", engine_log: log.to_s)
  end
  let!(:card) { create(:card, practice_session: session, number: 1) }

  before do
    sign_in(user)
    allow(EngineRunner).to receive(:reconcile!)   # no real engine behind it
  end

  after do
    engine.close
    FileUtils.rm_f(log)
  end

  def engine_receives
    Thread.new do
      client = engine.accept
      head = +""
      head << client.gets until head.end_with?("\r\n\r\n")
      body = client.read(head[/Content-Length: (\d+)/i, 1].to_i)
      client.write("HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
      client.close
      { head:, body: JSON.parse(body) }
    end
  end

  def frame = { "Turbo-Frame" => "plot" }

  def reported_capture
    create(:shot, card:, number: nil, status: "unscored", trigger: "reported", fired_at: Time.current,
                  unscored_reason: "the scorer missed it (you reported it)",
                  x_mm: nil, y_mm: nil, ring: nil, decimal_score: nil).tap do |s|
      s.after_image.attach(io: StringIO.new("PNG"), filename: "after.png", content_type: "image/png")
      s.before_image.attach(io: StringIO.new("PNG"), filename: "before.png", content_type: "image/png")
    end
  end

  it "is a button on the live range screen that opens in the plot dialog" do
    get practice_session_path(session)
    expect(response.body).to include("Missed shot", practice_session_missed_shot_path(session), 'data-turbo-frame="plot"')
  end

  it "asks the engine to look, then waits in the dialog for its answer" do
    received = engine_receives
    post practice_session_missed_shot_path(session), headers: frame
    got = received.value
    expect(got[:head]).to start_with("POST /missed").and include("X-Spotter-Token: tok-7")
    expect(response.body).to include('<turbo-frame id="plot"', "Looking at the card", 'data-controller="frame-poll"')

    since = response.body[/since=([\d.]+)/, 1]
    get practice_session_missed_shot_path(session, since:), headers: frame
    expect(response.body).to include("Looking at the card")   # nothing back yet: ask again
  end

  it "opens the capture to plot when the engine couldn't find the hole" do
    since = 1.second.ago.to_f
    shot = reported_capture
    get practice_session_missed_shot_path(session, since:), headers: frame
    expect(response.body).to include("tap the hole the scorer missed", pinpoint_shot_path(shot))
  end

  it "shows the engine's score when it found the hole once asked" do
    since = 1.second.ago.to_f
    create(:shot, card:, number: 3, trigger: "reported", decimal_score: 9.3, ring: 9, x_mm: 5.0, y_mm: 1.0)
    get practice_session_missed_shot_path(session, since:), headers: frame
    expect(response.body).to include("Found it", "Scored 9.3", "data-plot-done")
  end

  it "says so when the engine doesn't answer in time" do
    get practice_session_missed_shot_path(session, since: 30.seconds.ago.to_f), headers: frame
    expect(response.body).to include("didn&#39;t answer in time")
  end

  it "doesn't ask while scoring is paused" do
    session.update!(status: "paused")
    expect(EngineRunner).not_to receive(:post_to_engine)
    post practice_session_missed_shot_path(session), headers: frame
    expect(response.body).to include("Scoring is paused")
  end

  it "says so to an engine too old to know it" do
    log.write("  forget deleted shots: POST /forget\n")
    expect(EngineRunner).not_to receive(:post_to_engine)
    post practice_session_missed_shot_path(session), headers: frame
    expect(response.body).to include("stop and start the session again")
  end

  it "is not offered once the session is over" do
    session.update!(status: "ended", ended_at: Time.current)
    get practice_session_path(session)
    expect(response.body).not_to include(practice_session_missed_shot_path(session))
  end

  it "tells the engine about the shot once plotted, as the shooter's own call" do
    shot = reported_capture
    received = engine_receives
    ENV["SPOTTER_PYTHON"] = file_fixture("fake_pinpoint.sh").expand_path.to_s
    post pinpoint_shot_path(shot), params: { px: "912.5", py: "405.0" }, headers: frame
    got = received.value
    expect(got[:head]).to start_with("POST /plotted")
    expect(got[:body]["shots"]).to eq([ { "x_mm" => -9.0, "y_mm" => 3.0, "at" => shot.reload.fired_at.to_f,
                                          "on_card" => true, "match" => false } ])
    expect(shot).to have_attributes(status: "scored", trigger: "reported", call_ring: 9)
    expect(shot).to be_called
  ensure
    ENV.delete("SPOTTER_PYTHON")
  end
end
