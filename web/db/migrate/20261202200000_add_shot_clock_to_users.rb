# The range screen's "since last shot" clock, per shooter (2026-12-02): shown or
# hidden, and when it beeps - "plan" (the plan block's pace, e.g. 30 and 40 s in
# a Rhythm series; none otherwise), "none", or seconds such as "30,40".
class AddShotClockToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :shot_clock, :boolean, default: true, null: false
    add_column :users, :shot_clock_beeps, :string, default: "plan", null: false
  end
end
