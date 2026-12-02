require "rails_helper"

# The "since last shot" clock ticks in the browser: grey, then green as the
# window opens, then amber as it closes - a tone cue for the announcer at each.
RSpec.describe "Shot clock on the range screen" do
  let(:user) { create(:user) }

  it "turns green as the window opens and amber as it closes, with a tone for each" do
    session = create(:practice_session, user:, status: "shooting", site_block_id: 822,
                                        site_block: { "id" => 822, "kind" => "air", "name" => "Rhythm series", "day_on" => "2026-12-02",
                                                      "instructions" => "One shot every 3 to 5 seconds." })
    card = create(:card, practice_session: session, number: 1)
    create(:shot, card:, number: 1, fired_at: 1.second.ago)
    allow(EngineRunner).to receive(:reconcile!)
    allow(EngineRunner).to receive(:snapshot).and_return(nil)

    visit new_session_path
    fill_in "Username", with: user.username
    fill_in "PIN", with: "1010"
    click_button "Sign in"
    visit practice_session_path(session)
    page.execute_script(<<~JS)
      window.tones = []
      window.addEventListener("announcer:tone", (e) => window.tones.push(e.detail.kind))
    JS

    # live, the plan block sits in the right column, so the target keeps the full height
    expect(page).to have_css("#range_side [data-plan-block]", text: "One shot every 3 to 5 seconds.")
    expect(page).to have_css("[data-controller='shot-clock'][data-state='early']")
    expect(page).to have_css("[data-controller='shot-clock'][data-state='window']", wait: 5)
    expect(page).to have_css("[data-controller='shot-clock'][data-state='late']", wait: 5)
    expect(page.evaluate_script("window.tones")).to eq [ "rhythm", "rhythm_late" ]
  end

  it "counts in any session, grey, and beeps at the seconds from Settings" do
    user.update!(shot_clock_beeps: "2,3,4")
    session = create(:practice_session, user:, status: "shooting")
    create(:shot, card: create(:card, practice_session: session, number: 1), number: 1, fired_at: 1.second.ago)
    allow(EngineRunner).to receive(:reconcile!)
    allow(EngineRunner).to receive(:snapshot).and_return(nil)

    visit new_session_path
    fill_in "Username", with: user.username
    fill_in "PIN", with: "1010"
    click_button "Sign in"
    visit practice_session_path(session)
    page.execute_script(<<~JS)
      window.tones = []
      window.addEventListener("announcer:tone", (e) => window.tones.push(e.detail.kind))
    JS

    expect(page).to have_css("[data-controller='shot-clock']", text: "since shot")
    expect(page).to have_css("[data-controller='shot-clock']", text: "0:04", wait: 5)
    expect(page.evaluate_script("window.tones").last(2)).to eq [ "rhythm", "rhythm_late" ]
    expect(page).to have_css("[data-controller='shot-clock'][data-state='early']")   # no pace: stays grey
  end
end
