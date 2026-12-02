# When a match or final's first MATCH window opened (sighting over), as the engine's
# range officer reported it. A shot plotted by hand is a sighter before it and a
# match shot from it - the engine's own rule (course.Runner.classify). The session's
# course_state keeps only the latest call, so this moment would otherwise be lost.
class AddMatchFromToPracticeSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :practice_sessions, :match_from, :datetime
  end
end
