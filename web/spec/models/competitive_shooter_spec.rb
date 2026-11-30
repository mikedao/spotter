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

  it "posts the pictures as multipart files on the member's key, via Spotter" do
    answer(201, { id: "abc", url: "https://competitiveshooter.org/posts/abc" })
    result = described_class.new(key).post!(body: "Good day", topics: [ "international-issf-pistol" ], images: [ [ "a.jpg", "\xFF\xD8jpeg".b ] ])
    expect(result["url"]).to eq("https://competitiveshooter.org/posts/abc")

    req = sent.first
    expect(req.path).to eq("/api/v1/posts")
    expect(req["Authorization"]).to eq("Bearer #{key}")
    expect(req.content_type).to eq("multipart/form-data")
    body = req.body_stream ? req.body_stream.read : req.body
    body = req.instance_variable_get(:@body_data).inspect if body.nil?
    expect(body).to include("Spotter", "Good day", "topics[]", "images[]", "a.jpg")
  end

  it "says what went wrong, in words" do
    { 401 => /API key/, 403 => /terms/, 429 => /10 posts an hour/ }.each do |code, message|
      answer(code, { errors: [ "x" ] })
      expect { described_class.new(key).post!(body: "", topics: [], images: []) }.to raise_error(CompetitiveShooter::Error, message)
    end
    answer(422, { errors: [ "Images can't be more than 4" ] })
    expect { described_class.new(key).post!(body: "", topics: [], images: []) }.to raise_error(CompetitiveShooter::Error, /more than 4/)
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

    it "sends a session's shots to a block as JSON" do
      answer(200, { block_id: 813, done: true })
      result = described_class.new(key).send_result!(block_id: 813, session_id: "s-41", shots: [ { value: "X", y_mm: 0.4 } ])

      expect(result["done"]).to be(true)
      req = sent.first
      expect(req.path).to eq("/api/v1/training/blocks/813/result")
      expect(req["Content-Type"]).to eq("application/json")
      expect(JSON.parse(req.body)).to eq("session_id" => "s-41", "shots" => [ { "value" => "X", "y_mm" => 0.4 } ])
    end

    it "says what went wrong, in words, telling a key without the training box from an account that can't" do
      { 401 => /API key/, 404 => /isn't in your plan/, 429 => /in an hour/,
        422 => /That day hasn't come yet/ }.each do |code, message|
        answer(code, { error: "That day hasn't come yet." })
        expect { described_class.new(key).send_result!(block_id: 1, session_id: "s", shots: []) }.to raise_error(CompetitiveShooter::Error, message)
      end
      answer(403, { error: "This key isn't allowed to read your training plan and send air scores. Make a key with “…” ticked at …" })
      expect { described_class.new(key).training_days(from: Date.current, to: Date.current) }.to raise_error(CompetitiveShooter::Error, /both boxes ticked/)
      answer(403, { error: "The terms have been updated." })
      expect { described_class.new(key).training_days(from: Date.current, to: Date.current) }.to raise_error(CompetitiveShooter::Error, /terms/)
    end
  end

  it "reports a network failure as an error, not a crash" do
    allow(Net::HTTP).to receive(:start).and_raise(SocketError)
    expect { described_class.new(key).post!(body: "", topics: [], images: []) }.to raise_error(CompetitiveShooter::Error, /reach/)
  end
end
