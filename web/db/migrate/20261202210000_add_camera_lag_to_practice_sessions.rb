# How far behind the card the engine's camera pictures are, while it is more than
# a second (the engine's `camera_lag` event): a warning on the live target. Null =
# keeping up (2026-12-02: the Studio on Wi-Fi, the Pi's frames 2-4 s late).
class AddCameraLagToPracticeSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :practice_sessions, :camera_lag_s, :float
  end
end
