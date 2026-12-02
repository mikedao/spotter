# What the plan on CompetitiveShooter.org set for this session (the block it was started for or
# counted as, from the copy kept on the session): its instructions always in view, like
# PlanBlockComponent, and how sending the shots there went, with "Send again"
# (fl-shooters docs/plans/training-plans.md "The Spotter link", decision 7; sent whole since
# 2026-11-30 through SiteSessionSender, fl-shooters docs/plans/spotter-sessions.md).
class SitePlanBlockComponent < ApplicationComponent
  # compact: in the live range screen's right column (2026-12-02, the shooter: the
  # whole target on the left) - the name and instructions in small type, the rest
  # under "more".
  def initialize(session:, compact: false) = (@session, @block, @compact = session, session.site_found, compact)

  def render? = @block.present?

  private
    attr_reader :session, :block

    # The block's part of the site's answer (POST /api/v1/air_sessions), or why the block couldn't take it.
    def sent = session.site_sent_result&.dig("block") || {}
    def block_error = session.site_sent_result&.dig("block_error")
    def sent_shots = sent.dig("recorded", "shots").to_i

    # [ words, tone ] for the line under the instructions.
    def status
      if session.live? then [ "Your shots go to your plan on CompetitiveShooter.org when you finish.", :quiet ]
      elsif session.site_deleted_at then [ "You deleted this session on CompetitiveShooter.org, so it isn't counted for your plan.", :bad ]
      elsif session.site_send_error then [ "Not sent to your plan: #{session.site_send_error}", :bad ]
      elsif block_error.present? then [ "Not counted for your plan: #{block_error}", :bad ]
      elsif session.site_sent_at
        done = sent["done"] ? " · #{block.name} done ✓" : ""
        [ "Sent to your plan: #{sent_shots} of #{block.shots} shots#{done}.", :good ]
      elsif !session.user.cso_connected? then [ "Add your CompetitiveShooter.org key in Settings to send these shots to your plan.", :bad ]
      else [ "Not sent to your plan yet.", :quiet ]
      end
    end

    def send_again? = !session.live? && session.user.cso_connected? && (session.site_send_error || session.site_deleted_at || !session.site_sent_at)

    def tone_class(tone)
      { good: "text-green-800 dark:text-green-300", bad: "text-red-800 dark:text-red-300", quiet: "text-gray-600 dark:text-gray-300" }.fetch(tone)
    end
end
