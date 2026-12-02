# One run of the engine's hands-free scorer (`phase1.py shot --auto`). Created by
# the first event the engine sends; cards and shots arrive live after that.
class PracticeSession < ApplicationRecord
  belongs_to :user
  belongs_to :gun, optional: true        # what was shot: optional, pre-selected (GearChoice)
  belongs_to :pellet, optional: true
  has_many :session_exercises, dependent: :destroy   # the diary's exercise tags
  has_many :exercises, through: :session_exercises
  has_secure_token :run_token   # the engine's events must present it (Api::EventsController)
  has_many :cards, -> { order(:number) }, dependent: :destroy, inverse_of: :practice_session
  has_many :shots, through: :cards

  # What the range screen's status line says; set from the engine's events.
  # "stopping" = Stop was pressed; the engine makes its final check, then ends.
  # "paused" = "Pause scoring" (changing cards: nothing is scored); "resuming" =
  # Resume pressed, the engine is finding the card again.
  STATUSES = %w[ starting ready card_off new_card shooting paused resuming stopping ended ].freeze

  validates :engine_session_id, presence: true, uniqueness: true
  validates :target, inclusion: { in: TargetSpec::SPECS.keys }
  validates :status, inclusion: { in: STATUSES }
  validates :course, inclusion: { in: Course::ALL.keys }, allow_nil: true
  validates :group_of, inclusion: { in: [ 0, 5, 10 ] }, allow_nil: true   # 0 = one group per card
  validates :gun_adjustments, :problems, :fixes, :learned, length: { maximum: 4000 }
  validate :gear_is_the_users_own

  scope :newest_first, -> { order(started_at: :desc) }

  # Deleting a session takes its cards, shots, their pictures and the engine's
  # log with it. Never while its engine runs: stop it first.
  before_destroy :refuse_while_live, prepend: true   # before the cards go
  # Shot for a plan block on CompetitiveShooter.org, or sent there by the shooter: it goes there
  # (again) when it ends and after a Continue. SiteSessionSender skips a send with nothing new.
  after_update_commit -> { SiteSessionSender.later(self) }, if: -> { saved_change_to_ended_at? && ended_at.present? }
  # Deleted here: deleted on CompetitiveShooter.org too, if it was sent there.
  after_destroy_commit -> { SiteSessionSender.delete_later(self) }
  after_destroy_commit :remove_engine_log

  def target_spec = TargetSpec.fetch(target)
  def live? = ended_at.nil?

  # Continue: a finished PRACTICE session from today can be picked up again -
  # stop, improve something, carry on in one session (the shooter, 2026-11-12).
  # Not a match or final: their clock, sighting and series can't resume.
  def continuable? = !live? && course.blank? && started_at.in_time_zone.to_date == Time.zone.today

  # Time actually shooting: start to end, less the breaks a Continue bridged.
  def shooting_seconds = ((ended_at || Time.current) - started_at - break_seconds.to_i).clamp(0, nil)
  def current_card = cards.last

  # The card the next shot belongs to: the latest, or a first one.
  def card_for_new_shot(at:)
    current_card || cards.create!(number: 1, started_at: at)
  end

  def start_new_card!(at:)
    cards.create!(number: (cards.maximum(:number) || 0) + 1, started_at: at)
  end

  # A status from the engine - except that once Stop is pressed the screen keeps
  # saying so (a shot found by the final check must not read "ready") until the
  # engine's session_ended.
  def show_status!(value)
    update!(status: value) unless status == "stopping"
  end

  def course_info = Course.for(self)
  # How this session is scored, so totals and averages say what the rules count:
  # whole rings for pistol (qualification), decimals for rifle and finals.
  def whole_rings? = course_info ? course_info.whole_rings?(target) : target == "pistol"
  def gear_label = [ gun&.name, pellet&.label ].compact.join(" · ").presence   # "LP10 · RWS R10 Match · 4.49 mm"

  # The block of Spotter's old plan (training_plan.yml, taken out 2026-11-30) this session was
  # shot for, from the copy kept on it (OldPlanBlock), so its history reads as it did. Nil for
  # a day linked as a whole (before blocks had sessions) and for every session since.
  OldPlanBlock = Data.define(:name, :week, :day, :day_title, :detail, :shots, :per_card, :group, :course, :tags) do
    def self.from_stored(hash) = new(**members.to_h { [ it, hash[it.to_s] ] }.merge(tags: Array(hash["tags"])))
    def match_simulation? = tags.include?(MATCH_SIMULATION)
  end
  def old_plan_block = (OldPlanBlock.from_stored(plan_copy) if plan_copy.is_a?(Hash))

  # Shots per group when the card is measured in runs (5-shot groups without
  # changing the card), or nil for one group per card. Chosen at Start (column;
  # 0 = whole card on purpose); older sessions from a plan block take the block's.
  def group_of
    chosen = self[:group_of]
    return chosen if chosen&.positive?
    return nil if chosen&.zero?

    old_plan_block&.group || site_found&.group
  end
  # A plan block shot as a match simulation (the old plan's tagged "Match simulation", the
  # site's air match simulation) - the only plan sessions the journal's numbers count.
  MATCH_SIMULATION = "Match simulation"
  def plan_match_simulation? = old_plan_block&.match_simulation? || site_found&.match_simulation? || false
  # Shot for a block of a plan: the site's, or the old one's.
  def plan_session? = plan_week.present? || site_linked?

  def plan_ref = ([ plan_week, plan_day, plan_block ].compact.join("-") if plan_week)

  # The CompetitiveShooter.org plan block it was shot for (SitePlan::Block), from the copy kept
  # when it was linked, so the page reads the same with the site out of reach.
  def site_found = (SitePlan::Block.from_stored(site_block) if site_block_id)
  def site_linked? = site_block_id.present?

  # A plan block that sets the pace ("one shot every 30 to 40 seconds", the site's
  # Rhythm series): the seconds between shots as a range, for the range screen's
  # "since last shot" clock (ShotClockComponent), else nil. Read from the block's
  # instructions - the site sends no field for it.
  RHYTHM = /every\s+(\d+)\s*(?:to|-|–)\s*(\d+)\s*s(?:econds?|ecs?)?\b/i
  def rhythm
    m = site_found&.instructions.to_s.match(RHYTHM)
    return unless m

    lo, hi = m[1].to_i, m[2].to_i
    lo...hi if lo.positive? && hi > lo
  end

  def link_to_site_block!(block)
    update!(site_block_id: block.id, site_block: block.stored, site_sent_digest: nil, site_send_error: nil)
  end

  def title = [ course_info&.name, target_spec.name, started_at.strftime("%b %-d, %H:%M") ].compact.join(" · ")

  private
    def gear_is_the_users_own
      errors.add(:gun, "isn't one of yours") if gun && gun.user_id != user_id
      errors.add(:pellet, "isn't one of yours") if pellet && pellet.user_id != user_id
      errors.add(:gun, "is #{gun.kind_name.downcase.sub('air ', 'an air ')}, not for this target") if gun && gun.kind != target
    end

    def refuse_while_live
      return unless live?

      errors.add(:base, "Stop the session before deleting it")
      throw :abort
    end

    def remove_engine_log
      path = engine_log.presence && Pathname(engine_log)
      path.delete if path&.file? && path.dirname == Rails.root.join("log", "engine")
    end
end
