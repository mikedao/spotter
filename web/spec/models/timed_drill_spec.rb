require "rails_helper"

RSpec.describe TimedDrill do
  let(:user) { create(:user) }
  let(:attrs) { { user:, strings: 4, shots: 5, string_seconds: 20, rest_seconds: 30, strings_done: 4, performed_at: Time.current } }

  it "clamps the settings from a page's params and falls back to the defaults" do
    expect(described_class.settings({})).to eq(strings: 4, string_seconds: 20, shots: 5, rest_seconds: 30)
    expect(described_class.settings(strings: "99", string_seconds: "1", shots: "x", rest_seconds: "45"))
      .to eq(strings: 16, string_seconds: 5, shots: 5, rest_seconds: 45)
  end

  it "needs at least one string, and no more than the drill has" do
    expect(described_class.new(**attrs, strings_done: 0)).not_to be_valid
    expect(described_class.new(**attrs, strings_done: 5)).not_to be_valid
    expect(described_class.new(**attrs, strings_done: 2)).to be_valid
  end

  it "summarises itself" do
    expect(described_class.new(**attrs, strings_done: 3).summary).to eq("3 of 4 strings of 5 in 20 s")
  end
end
