require "rails_helper"

RSpec.describe CompetitiveShooter do
  let(:key) { "csk_#{'a' * 32}" }
  let(:sent) { [] }

  # Net::HTTP.start yields a connection; this one keeps the request and answers `response`.
  def answer(code, body)
    response = Net::HTTPResponse::CODE_TO_OBJ.fetch(code.to_s).new("1.1", code.to_s, "")
    allow(response).to receive(:body).and_return(body.to_json)
    http = double("http")
    allow(http).to receive(:request) { |req| sent << req; response }
    allow(Net::HTTP).to receive(:start).and_yield(http)
  end

  it "needs a key" do
    expect { described_class.new(nil) }.to raise_error(CompetitiveShooter::Error, /Settings/)
  end

  describe "the training plan" do
    it "reads the days for a range, on the member's key" do
      answer(200, { plan: { id: "Xb3kQ9" }, days: [] })
      result = described_class.new(key).training_days(from: Date.new(2026, 12, 1), to: Date.new(2026, 12, 7))

      expect(result["plan"]["id"]).to eq("Xb3kQ9")
      req = sent.first
      expect(req).to be_a(Net::HTTP::Get)
      expect(req.path).to eq("/api/v1/training/days?from=2026-12-01&to=2026-12-07")
      expect(req["Authorization"]).to eq("Bearer #{key}")
    end

    it "sends a session whole as JSON, and deletes one by Spotter's id" do
      answer(201, { id: "Ab3", url: "https://competitiveshooter.org/air_sessions/Ab3", share_url: "https://competitiveshooter.org/air_sessions/Ab3/share" })
      result = described_class.new(key).send_session!(session_id: "s-41", target: "pistol", cards: [ { shots: [ { value: "X", y_mm: 0.4 } ] } ])

      expect(result["share_url"]).to end_with("/air_sessions/Ab3/share")
      req = sent.first
      expect(req.path).to eq("/api/v1/air_sessions")
      expect(req["Content-Type"]).to eq("application/json")
      expect(JSON.parse(req.body)).to eq("session_id" => "s-41", "target" => "pistol", "cards" => [ { "shots" => [ { "value" => "X", "y_mm" => 0.4 } ] } ])

      answer(204, {})
      expect(described_class.new(key).delete_session!("s 41")).to be(true)
      expect(sent.last).to be_a(Net::HTTP::Delete)
      expect(sent.last.path).to eq("/api/v1/air_sessions/s%2041")
      answer(404, { error: "Not found." })
      expect(described_class.new(key).delete_session!("s-41")).to be(true)
    end

    it "tells a session deleted on the site apart" do
      answer(410, { error: "You deleted this session on the site." })
      expect { described_class.new(key).send_session!(session_id: "s") }.to raise_error(CompetitiveShooter::Gone, /deleted this session/)
    end

    it "says what went wrong, in words, telling a key without the training box from an account that can't" do
      { 401 => /API key/, 404 => /doesn't have that/, 429 => /in an hour/,
        422 => /A session needs at least one shot/ }.each do |code, message|
        answer(code, { error: "A session needs at least one shot." })
        expect { described_class.new(key).send_session!(session_id: "s") }.to raise_error(CompetitiveShooter::Error, message)
      end
      answer(403, { error: "This key isn't allowed to read your training plan and send air scores. Make a key with “…” ticked at …" })
      expect { described_class.new(key).training_days(from: Date.current, to: Date.current) }.to raise_error(CompetitiveShooter::Error, /Read your training plan and send air scores/)
      answer(403, { error: "The terms have been updated." })
      expect { described_class.new(key).training_days(from: Date.current, to: Date.current) }.to raise_error(CompetitiveShooter::Error, /terms/)
    end
  end

  it "reports a network failure as an error, not a crash" do
    allow(Net::HTTP).to receive(:start).and_raise(SocketError)
    expect { described_class.new(key).training_days(from: Date.current, to: Date.current) }.to raise_error(CompetitiveShooter::Error, /reach/)
  end
end
