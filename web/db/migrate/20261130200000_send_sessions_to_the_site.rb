# Sessions go to CompetitiveShooter.org whole, and the site draws and posts the share pictures
# (fl-shooters docs/plans/spotter-sessions.md, decisions 1, 3 and 7). A session keeps where it
# lives there (`site_url`, `site_share_url`), whether the shooter asked to send one not shot for
# the plan (`site_wanted`), and when the site said it was deleted there (`site_deleted_at`: no
# automatic sends after that). Spotter's own posting is retired, but its record of posts
# (`shared_posts`) and `users.share_colors` are left in place: nothing reads them now.
class SendSessionsToTheSite < ActiveRecord::Migration[8.1]
  def change
    add_column :practice_sessions, :site_wanted, :boolean, default: false, null: false
    add_column :practice_sessions, :site_url, :string
    add_column :practice_sessions, :site_share_url, :string
    add_column :practice_sessions, :site_deleted_at, :datetime
  end
end
