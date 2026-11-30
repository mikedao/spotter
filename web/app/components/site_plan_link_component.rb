# A finished session NOT linked to a plan block, shot on a day of the plan on
# CompetitiveShooter.org: offers that day's air blocks Spotter can shoot, so a session that
# should have counted can be counted after the fact ("Count it as…"; fl-shooters
# docs/plans/training-plans.md "The Spotter link", decision 5: the session's own day only).
# A match simulation block takes a match; every other block a practice session.
class SitePlanLinkComponent < ApplicationComponent
  def initialize(session:) = @session = session

  def render?
    !@session.live? && !@session.site_linked? && @session.plan_week.nil? && @session.user.cso_connected? && blocks.any?
  end

  private
    # Only a session from the last week (the one read SitePlan caches), so an old session's page
    # never calls the site.
    def day
      on = @session.started_at.in_time_zone.to_date
      return if on < Time.zone.today - SitePlan::LOOK_BACK

      @day ||= SitePlan.new(@session.user).day(on)
    end

    def blocks
      @blocks ||= day ? day.runnable.select { it.course.to_s == @session.course.to_s } : []
    end
end
