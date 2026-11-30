# The yml training plan comes out (fl-shooters docs/plans/training-plans.md "The Spotter link",
# decision 6): every plan now lives on CompetitiveShooter.org. The sessions shot for it stay,
# so each keeps a copy of its block (`plan_copy`, from db/data/yml_plan_blocks.json, a frozen
# snapshot of training_plan.yml's shooting blocks taken 2026-11-30, a range day made a match
# under "match:"). The day notes (plan_workouts.note) move into the diary of the first session
# shot that day, under "What I learned" (the shooter's choice); then the plan's own tables go.
class TakeOutTheYmlPlan < ActiveRecord::Migration[8.1]
  class Session < ActiveRecord::Base
    self.table_name = "practice_sessions"
  end

  def up
    add_column :practice_sessions, :plan_copy, :json

    blocks = JSON.parse(Rails.root.join("db/data/yml_plan_blocks.json").read)
    enrollments = select_rows("SELECT id, user_id, started_on, schedule, match_days FROM plan_enrollments").map do |id, user_id, started_on, schedule, match_days|
      { id:, user_id:, started_on: Date.parse(started_on.to_s), order: parse_list(schedule), match_days: parse_list(match_days) }
    end
    by_user = enrollments.index_by { it[:user_id] }

    Session.where.not(plan_block: nil).find_each do |session|
      day = "#{session.plan_week}-#{session.plan_day}"
      match = by_user[session.user_id]&.dig(:match_days)&.include?(day)
      copy = blocks["#{"match:" if match}#{day}-#{session.plan_block}"] || blocks["#{day}-#{session.plan_block}"]
      session.update_columns(plan_copy: copy) if copy
    end

    enrollments.each do |enrollment|
      order = enrollment[:order].presence || (1..12).flat_map { |w| (1..7).map { |d| "#{w}-#{d}" } }
      select_rows("SELECT week, day, note FROM plan_workouts WHERE plan_enrollment_id = #{enrollment[:id].to_i} AND note IS NOT NULL AND note != '' ORDER BY week, day").each do |week, day, note|
        session = Session.where(user_id: enrollment[:user_id], plan_week: week, plan_day: day).order(:started_at).first
        if !session && (index = order.index("#{week}-#{day}"))
          date = enrollment[:started_on] + index
          session = Session.where(user_id: enrollment[:user_id], started_at: date.in_time_zone.all_day).order(:started_at).first
        end
        unless session
          say "Week #{week} day #{day}'s note has no session to go to; it is dropped with the plan: #{note}"
          next
        end

        line = "From the training plan's note on week #{week}, day #{day}: #{note.strip}"
        session.update_columns(learned: [ session.learned.presence, line ].compact.join("\n\n"))
      end
    end

    drop_table :plan_workouts
    drop_table :plan_enrollments
    remove_column :users, :setup_plan_block
  end

  def down = raise(ActiveRecord::IrreversibleMigration)

  private
    def parse_list(value)
      list = value.is_a?(String) ? (JSON.parse(value) rescue nil) : value
      list.is_a?(Array) ? list.map(&:to_s) : []
    end
end
