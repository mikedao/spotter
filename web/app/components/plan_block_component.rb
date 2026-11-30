# What Spotter's old plan (training_plan.yml, taken out 2026-11-30) set for a session shot for
# one of its blocks: the copy kept on the session (PracticeSession#old_plan_block), so its page
# reads as it did. Sessions for the plan on CompetitiveShooter.org have SitePlanBlockComponent.
class PlanBlockComponent < ApplicationComponent
  def initialize(session:) = (@session, @block = session, session.old_plan_block)

  def render? = @block.present?

  private
    attr_reader :block

    def group_of = @session.group_of   # as chosen at Start, which may differ from the block
end
