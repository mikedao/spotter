require "rails_helper"

# A session on CompetitiveShooter.org (fl-shooters docs/plans/spotter-sessions.md): sent on request,
# kept in step after, shared there (the site draws and posts the pictures), deleted from either side.
RSpec.describe "Sessions on CompetitiveShooter.org" do
  let(:user) { create(:user, cso_api_key: SitePlanHelpers::KEY) }
  let(:session) { create(:practice_session, user:, status: "ended", started_at: Time.current, ended_at: Time.current) }
  let!(:sent) { stub_site_sessions }

  before do
    sign_in(user)
    allow(EngineRunner).to receive(:reconcile!)
    create(:shot, card: create(:card, practice_session: session))
  end

  def page = CGI.unescapeHTML(response.body)

  it "isn't sent until asked, then is there, with a link to it" do
    get practice_session_path(session)
    expect(page).to include("Not on CompetitiveShooter.org", "Send to the site", "Share on CompetitiveShooter.org")
    expect(sent).to be_empty

    post site_send_practice_session_path(session)
    expect(flash[:notice]).to eq("Sent to CompetitiveShooter.org.")
    expect(sent.size).to eq(1)
    expect(session.reload.site_wanted).to be(true)

    get practice_session_path(session)
    expect(page).to include("On CompetitiveShooter.org ✓", "https://competitiveshooter.org/air_sessions/Ab3kQ9xz")
    expect(page).not_to include("Send to the site")
  end

  it "shares by sending it (only when changed) and opening its share page on the site" do
    post site_share_practice_session_path(session)
    expect(response).to redirect_to("https://competitiveshooter.org/air_sessions/Ab3kQ9xz/share")
    post site_share_practice_session_path(session)
    expect(response).to redirect_to("https://competitiveshooter.org/air_sessions/Ab3kQ9xz/share")
    expect(sent.size).to eq(1)
  end

  it "says when it was deleted on the site, and sends it back only when asked" do
    allow_any_instance_of(CompetitiveShooter).to receive(:send_session!).and_raise(CompetitiveShooter::Gone, "You deleted this session on the site.")
    post site_share_practice_session_path(session)
    expect(flash[:alert]).to include("You deleted this session on CompetitiveShooter.org")

    get practice_session_path(session)
    expect(page).to include("You deleted this session on CompetitiveShooter.org", "Send again")
    expect(page).not_to include("Share on CompetitiveShooter.org")

    sent = stub_site_sessions
    post site_send_practice_session_path(session)
    expect(sent.sole[:restore]).to be(true)
    expect(session.reload.site_deleted_at).to be_nil
  end

  it "has no Journal tick-to-share any more" do
    get journal_path
    expect(page).not_to include("Share selected")
  end
end
