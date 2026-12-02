require "rails_helper"

RSpec.describe "Shot clock settings" do
  let(:user) { create(:user) }

  before { sign_in(user) }

  it "shows, hides, and sets when it beeps" do
    get settings_path
    expect(response.body).to include("Show the shot clock", "pace", "No beeps")

    patch shot_clock_setting_path, params: { user: { shot_clock: "0", beeps_mode: "custom", beeps_at: "40, 30 s, 30" } }
    expect(user.reload).to have_attributes(shot_clock: false, shot_clock_beeps: "30,40")
    get settings_path
    expect(response.body).to include('value="30, 40"')

    patch shot_clock_setting_path, params: { user: { shot_clock: "1", beeps_mode: "none", beeps_at: "" } }
    expect(user.reload).to have_attributes(shot_clock: true, shot_clock_beeps: "none")

    patch shot_clock_setting_path, params: { user: { shot_clock: "1", beeps_mode: "custom", beeps_at: "" } }
    expect(user.reload.shot_clock_beeps).to eq "none"   # nothing typed: no beeps

    patch shot_clock_setting_path, params: { user: { shot_clock: "1", beeps_mode: "plan" } }
    expect(user.reload.shot_clock_beeps).to eq "plan"
  end

  it "refuses beeps it can't play" do
    patch shot_clock_setting_path, params: { user: { shot_clock: "1", beeps_mode: "custom", beeps_at: "900" } }
    expect(flash[:alert]).to include("1 to 600 seconds")
    patch shot_clock_setting_path, params: { user: { shot_clock: "1", beeps_mode: "custom", beeps_at: "1 2 3 4 5 6 7" } }
    expect(flash[:alert]).to include("up to 6")
    expect(user.reload.shot_clock_beeps).to eq "plan"
  end
end
