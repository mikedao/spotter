# The menu's "Training plan": plans are made and kept on CompetitiveShooter.org, and Spotter
# runs their air pistol work (fl-shooters docs/plans/training-plans.md "The Spotter link").
# With a key, today's work from the plan (SitePlanTodayComponent) and the way to the whole
# plan there; without one, where plans live and how to connect.
class TrainingPlansController < ApplicationController
  def show
    @plan = SitePlan.new(Current.user)
    @earlier = Current.user.practice_sessions.where.not(plan_week: nil).exists?   # shot for Spotter's own plan, before
  end
end
