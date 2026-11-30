# Every training plan lives on CompetitiveShooter.org, and Spotter runs its air blocks
# (fl-shooters docs/plans/training-plans.md "The Spotter link"). A session started for one
# keeps the site's block id and a copy of what the block said (so its page reads the same
# when the site is out of reach or the plan has moved on), and how sending its shots went.
class AddSitePlanLinks < ActiveRecord::Migration[8.1]
  def change
    change_table :practice_sessions, bulk: true do |t|
      t.integer :site_block_id
      t.json :site_block
      t.datetime :site_sent_at
      t.string :site_sent_digest
      t.json :site_sent_result
      t.string :site_send_error
    end
    add_index :practice_sessions, :site_block_id
    # The block picked on Practice, held for the Start step (as setup_plan_block is).
    add_column :users, :setup_site_block, :json
  end
end
