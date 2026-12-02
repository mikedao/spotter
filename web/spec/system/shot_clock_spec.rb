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

  # Plotting a hole by hand isn't the shooter's time (2026-12-02): the clock stands
  # still and keeps quiet while the plot dialog is open, and carries on from there.
  it "holds while a hole is being plotted, and carries on when the dialog is closed" do
    user.update!(shot_clock_beeps: "3")
    session = create(:practice_session, user:, status: "shooting")
    card = create(:card, practice_session: session, number: 1)
    create(:shot, card:, number: 1, fired_at: 1.second.ago)
    capture = create(:shot, card:, number: nil, status: "unscored", unscored_reason: "no new hole on the card",
                            x_mm: nil, y_mm: nil, ring: nil, decimal_score: nil, fired_at: 0.5.seconds.ago)
    capture.after_image.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "after.png", content_type: "image/png")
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
    clock = "[data-controller='shot-clock']"

    click_link "Plot it →", match: :first
    expect(page).to have_css("dialog[open]")
    expect(page).to have_css("#{clock}[data-held]", text: "plotting")
    held = find("#{clock} [data-shot-clock-target='time']").text
    sleep 3.5   # past the 3 s beep, had it been counting
    expect(find("#{clock} [data-shot-clock-target='time']").text).to eq held
    expect(page.evaluate_script("window.tones")).to eq []

    within("dialog[open]") { find("button[aria-label='Close']").click }
    expect(page).to have_no_css("#{clock}[data-held]")
    expect(page).to have_css(clock, text: "since shot")
    expect(find("#{clock} [data-shot-clock-target='time']").text).to be <= "0:03"   # from where it stood, not +3.5 s
    expect(page).to have_css(clock, text: "0:03", wait: 4)
    expect(page.evaluate_script("window.tones")).to eq [ "rhythm" ]
  end
end
