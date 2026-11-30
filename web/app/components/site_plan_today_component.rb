# Today on the training plan from CompetitiveShooter.org (SitePlan), at the top of Practice:
# the day's air blocks, each with "Start the session" (the setup wizard, preloaded with it), what
# is already in, the blank-paper block to tick there, and the way to the day on the site, where
# everything else in the day is done. Says so when the site has no plan or is out of reach.
class SitePlanTodayComponent < ApplicationComponent
  def initialize(plan:) = @plan = plan

  def render? = plan.connected?

  private
    attr_reader :plan

    def day = @day ||= plan.today
    def others = day.blocks.reject(&:air?)
    def pending? = day&.runnable&.any? { !it.done }

    def facts(block)
      [ "#{block.shots} shots", (block.group ? "#{block.group}-shot groups" : "#{block.series_size}-shot series"),
        ("about #{block.minutes} min" if block.minutes.to_i.positive?), ("extra" if block.extra?) ].compact.join(" · ")
    end

    def progress(block)
      return "✓ done" if block.done
      "#{block.shots_in} of #{block.shots} shots in" if block.shots_in.positive?
    end
end
