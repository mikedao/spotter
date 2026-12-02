require "rails_helper"

# The range screen's layout in a real browser, live (camera in the right column)
# and after the session (the shot list moves up beside the target).
RSpec.describe "Range screen layout" do
  let(:user) { create(:user) }
  # The phone/tablet examples emulate a device on the shared browser: undo it, or
  # the next example runs on a phone.
  after { page.driver.browser.page.command("Emulation.clearDeviceMetricsOverride") }

  def shoot_a_card(session)
    card = create(:card, practice_session: session)
    [ [ 8, 8.5, -14, 12 ], [ 7, 7.6, -6, 24 ], [ 9, 9.4, 4, 9 ], [ 10, 10.3, 1, -2 ], [ 8, 8.8, 15, -10 ] ].each do |ring, dec, x, y|
      create(:shot, card:, ring:, decimal_score: dec, x_mm: x, y_mm: y)
    end
    create(:shot, card:, ring: 7, decimal_score: 7.9, x_mm: -20, y_mm: 18, line_call: true)
    create(:shot, card:, ring: 9, decimal_score: 9.2, x_mm: 6, y_mm: 8)
  end

  def sign_in_and_visit(session)
    allow(EngineRunner).to receive(:reconcile!)
    visit new_session_path
    fill_in "Username", with: user.username
    fill_in "PIN", with: "1010"
    click_button "Sign in"
    visit practice_session_path(session)
  end

  it "fits the match clock, the latest shot and the whole camera on a laptop screen" do
    session = create(:practice_session, user:, course: "match", status: "shooting",
                                        course_state: { "phase" => "window", "label" => "Sighting", "stage" => "sighting",
                                                        "skippable" => true, "ends_at" => 14.minutes.from_now.iso8601 })
    shoot_a_card(session)
    allow(EngineRunner).to receive(:snapshot).and_return(nil)
    allow(EngineRunner).to receive(:understands_pause?).and_return(true)   # the widest header: Pause, Re-find, Stop
    sign_in_and_visit(session)
    page.current_window.resize_to(1322, 729)

    expect(page).to have_button("Start match")
    expect(page).to have_button("⏸ Pause")   # its label, laptop-wide (a phone shows only ⏸)
    bottom = page.evaluate_script("document.querySelector(\"[aria-label='Camera']\").getBoundingClientRect().bottom")
    expect(bottom).to be <= 729
    page.save_screenshot(Rails.root.join("tmp/screenshots/range_match_laptop.png")) if ENV["SCREENSHOTS"]
  end

  # 2026-11-19, the shooter on the iPad in a match: the header's buttons were
  # staggered over two rows and jumped as the status changed. Now one toolbar row,
  # every button in the same place whatever the engine is doing.
  [ [ 1322, 729 ], [ 1180, 820 ], [ 1024, 768 ] ].each do |w, h|
    it "keeps the header's buttons on one row, in place as the status changes (#{w}x#{h})" do
      session = create(:practice_session, user:, course: "match", status: "shooting", mic: CameraProbe::BROWSER_MIC,
                                          course_state: { "phase" => "window", "label" => "Match", "stage" => "match",
                                                          "ends_at" => 58.minutes.from_now.iso8601 })
      shoot_a_card(session)
      allow(EngineRunner).to receive_messages(snapshot: nil, understands_pause?: true)
      sign_in_and_visit(session)
      page.current_window.resize_to(w, h)

      boxes = lambda do
        page.evaluate_script(<<~JS)
          [...document.querySelectorAll("[role=toolbar] button")].map(b => { const r = b.getBoundingClientRect(); return [ Math.round(r.left), Math.round(r.top), Math.round(r.width) ] })
        JS
      end
      positions = %w[ shooting new_card paused resuming card_off stopping ].map do |status|
        session.update!(status:)
        visit practice_session_path(session)
        expect(page).to have_css("#session_status", text: SessionStatusComponent::LOOK[status].first.first(10))
        boxes.()
      end
      expect(positions.first.size).to eq 6                         # Pause, Re-find, Stop, Mic, Chatty, Sound
      tops = positions.flatten(1).map(&:second)
      expect(tops.max - tops.min).to be <= 1                       # one row, every time (a form's rounding: 1 px)
      expect(positions.map { |row| row.map { [ it[0], it[2] ] } }.uniq.size).to eq 1   # never moved or resized
      expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= w
    end
  end

  def right_column = find("#range_side")

  it "sums up the whole session once it is over: every shot, the result, every card" do
    session = create(:practice_session, user:, status: "ended", ended_at: Time.current)
    shoot_a_card(session)
    shoot_a_card(session)
    sign_in_and_visit(session)

    expect(page).to have_text("All 14 shots")
    within("#session_result") do
      expect(page).to have_text("Session result")
      expect(page).to have_text("116")   # whole rings over both cards
    end
    expect(right_column).to have_css("a[href*='/cards/']", count: 2)   # each card, to its own page
    expect(page).to have_no_css("#live_list")
    expect(page).to have_no_css("[aria-label='Camera']")
    page.save_screenshot(Rails.root.join("tmp/screenshots/range_ended.png")) if ENV["SCREENSHOTS"]
  end

  it "keeps the latest shot and the camera at the top while live" do
    session = create(:practice_session, user:, status: "shooting")
    shoot_a_card(session)
    allow(EngineRunner).to receive(:snapshot).and_return(nil)
    sign_in_and_visit(session)
    page.current_window.resize_to(1280, 800)   # a laptop: landscape (the default window is square, which reads as upright)
    visit practice_session_path(session)

    expect(right_column).to have_css("[aria-label='Camera']")
    within("ol[aria-label='Shots on this card']") do
      expect(page).to have_css("a.ring-amber-500", count: 1, text: "9")   # the latest, amber as on the target
      expect(page).to have_css("a.border-red-500", text: "7")             # flagged, red as on the target
    end
    expect(right_column).to have_css("#live_list")
    page.save_screenshot(Rails.root.join("tmp/screenshots/range_live.png")) if ENV["SCREENSHOTS"]

    # Scrolled down to the end of the shot list, the target is still in view beside it.
    page.execute_script("document.getElementById('live_list').scrollIntoView(false)")
    top = -> { page.evaluate_script("document.getElementById('live_target').getBoundingClientRect().top") }
    20.times { break if top.() >= 0; sleep 0.05 }   # let the scroll and the sticky layout settle
    expect(top.()).to be >= 0   # its top edge on screen, not scrolled away
    page.save_screenshot(Rails.root.join("tmp/screenshots/range_live_scrolled.png")) if ENV["SCREENSHOTS"]
  end

  # A phone held sideways (the short: variant): the target down the left, the
  # whole window's height, staying put while the column beside it scrolls; and
  # never wider than the screen (the header's buttons used to push it out).
  [ [ 844, 390 ], [ 667, 375 ] ].each do |w, h|
    it "puts the target beside everything else on a phone held sideways (#{w}x#{h})" do
      session = create(:practice_session, user:, status: "shooting")
      shoot_a_card(session)
      allow(EngineRunner).to receive_messages(snapshot: nil, understands_pause?: true)
      sign_in_and_visit(session)
      page.current_window.resize_to(w, h)
      page.driver.browser.page.command("Emulation.setDeviceMetricsOverride", width: w, height: h, deviceScaleFactor: 1, mobile: true)
      visit practice_session_path(session)

      expect(page).to have_css("#live_list")
      box = -> { page.evaluate_script("(() => { const t = document.getElementById('live_target').getBoundingClientRect(), s = document.getElementById('range_side').getBoundingClientRect(); return { top: t.top, bottom: t.bottom, right: t.right, side: s.left, scroll: document.documentElement.scrollWidth } })()") }
      b = box.()
      expect(b["scroll"]).to be <= w
      expect(b["side"]).to be > b["right"]            # beside it, not below
      expect(b["bottom"]).to be <= h                    # the whole target in view
      expect(b["bottom"] - b["top"]).to be >= 0.75 * h  # and it fills the height
      page.execute_script("document.getElementById('live_list').scrollIntoView(false)")
      20.times { break if box.()["top"] >= 0; sleep 0.05 }
      expect(box.()["top"]).to be >= 0                  # still in view, scrolled down
      page.save_screenshot(Rails.root.join("tmp/screenshots/range_phone_#{w}x#{h}.png")) if ENV["SCREENSHOTS"]
    end
  end

  # Upright (portrait): never wider than the screen, and the latest shot on the
  # first screen under the target. A 13" iPad upright is 1024 px wide but tall: by
  # width alone it got the laptop layout, its side column squeezed to nothing.
  [ [ 1024, 1366 ], [ 768, 1024 ], [ 390, 844 ] ].each do |w, h|
    it "stacks the target and the panels on a screen held upright (#{w}x#{h})" do
      session = create(:practice_session, user:, status: "shooting")
      shoot_a_card(session)
      allow(EngineRunner).to receive_messages(snapshot: nil, understands_pause?: true)
      sign_in_and_visit(session)
      page.current_window.resize_to(w, h)
      page.driver.browser.page.command("Emulation.setDeviceMetricsOverride", width: w, height: h, deviceScaleFactor: 1, mobile: true)
      visit practice_session_path(session)

      expect(page).to have_css("#live_list")
      b = page.evaluate_script("(() => { const t = document.getElementById('live_target').getBoundingClientRect(), l = document.getElementById('live_latest').getBoundingClientRect(); return { target: t.bottom, top: l.top, bottom: l.bottom, width: l.width, scroll: document.documentElement.scrollWidth } })()")
      expect(b["scroll"]).to be <= w
      expect(b["top"]).to be > b["target"]               # under the target
      expect(b["width"]).to be > 300                      # a real column, not squeezed
      expect(b["bottom"]).to be <= h if w >= 768          # a tablet: on the first screen
      page.save_screenshot(Rails.root.join("tmp/screenshots/range_upright_#{w}x#{h}.png")) if ENV["SCREENSHOTS"]
    end
  end
end
