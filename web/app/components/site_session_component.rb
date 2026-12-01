# Where the session stands on CompetitiveShooter.org (fl-shooters docs/plans/spotter-sessions.md),
# on the session page's Export card: sent there (a link to its page), not sent, refused, or deleted
# there; "Send to the site" / "Send again"; and Share, which sends it if needed and opens the
# site's share page (the site draws and posts the pictures now). A plan session is sent by itself;
# any other once the shooter sends it, kept in step after that.
class SiteSessionComponent < ApplicationComponent
  def initialize(session:) = @session = session

  def render? = !session.live?

  private
    attr_reader :session

    def connected? = session.user.cso_connected?
    def deleted? = session.site_deleted_at.present?
    def on_site? = session.site_url.present? && !deleted?
    def block_error = session.site_sent_result&.dig("block_error")

    # [ words, tone ]
    def status
      if !connected? then [ "Add your CompetitiveShooter.org key in Settings to send and share sessions.", :quiet ]
      elsif deleted? then [ "You deleted this session on CompetitiveShooter.org, so it isn't sent there any more.", :quiet ]
      elsif session.site_send_error then [ "Not sent to CompetitiveShooter.org: #{session.site_send_error}", :bad ]
      elsif on_site? then [ "On CompetitiveShooter.org ✓", :good ]
      else [ "Not on CompetitiveShooter.org. Send it to keep it there, private to you, and share it from there.", :quiet ]
      end
    end

    # Offered unless it's there as it stands.
    def send? = deleted? || session.site_send_error.present? || !on_site?
    def send_label = deleted? || session.site_send_error ? "Send again" : "Send to the site"
    def shareable? = connected? && !deleted?

    def tone_class(tone)
      { good: "text-green-800 dark:text-green-300", bad: "text-red-800 dark:text-red-300", quiet: "text-gray-600 dark:text-gray-300" }.fetch(tone)
    end
end
