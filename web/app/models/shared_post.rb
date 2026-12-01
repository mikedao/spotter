# A post Spotter made on CompetitiveShooter.org's feed before the site took sharing over
# (2026-11-30, fl-shooters docs/plans/spotter-sessions.md, decision 3). Nothing makes or shows them
# now; the rows stay as a record, and go with their user.
class SharedPost < ApplicationRecord
  belongs_to :user
end
