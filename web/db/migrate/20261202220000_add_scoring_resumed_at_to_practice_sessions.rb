# When "Resume" was last pressed: the "since last shot" clock counts from it when it
# is later than the card's latest shot (a pause - changing cards - breaks the rhythm,
# so the clock starts again at 0:00; the shooter, 2026-12-02).
class AddScoringResumedAtToPracticeSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :practice_sessions, :scoring_resumed_at, :datetime
  end
end
