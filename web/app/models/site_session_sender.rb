# Sends a finished session to CompetitiveShooter.org whole (fl-shooters docs/plans/spotter-sessions.md):
# a session shot for a plan block by itself (its shots go into the block there too), any other
# once the shooter pressed "Send to the site" (`site_wanted`). After that it is kept in step: when
# the session ends, after every call saved on review, after a Continue. The site replaces the
# session on each send, so sending again is harmless; a send with nothing changed since the last
# good one is skipped. Runs on a thread (this app has no job worker), so the range screen never
# waits on the site; inline in tests.
#
# The site keeps the session on a private page and shares it from there (its share_url): Spotter
# no longer draws or posts pictures. When the shooter deletes it there, the site answers 410 and
# nothing is sent again until "Send again" (restore). Deleting the session here deletes it there.
#
#   SiteSessionSender.later(session)                    # from the callbacks
#   SiteSessionSender.new(session).call(force: true)    # "Send to the site" / "Send again"
#   SiteSessionSender.delete_later(session)             # the session is being deleted here
class SiteSessionSender
  cattr_accessor :inline, default: Rails.env.test?

  def self.later(session)
    return unless sendable?(session)

    run { PracticeSession.find_by(id: session.id)&.then { new(it).call } }
  end

  # Not while it runs, not once deleted (its shots' callbacks run after the session is gone), not
  # once the site said it was deleted there, and only a plan session or one the shooter sent.
  def self.sendable?(session, restore: false)
    (session.site_linked? || session.site_wanted?) && !session.live? && session.user.cso_connected? &&
      (restore || session.site_deleted_at.nil?) && PracticeSession.exists?(session.id)
  end

  # Gone from Spotter: gone from the site too, if it was ever sent. Failures are let go.
  def self.delete_later(session)
    return unless session.site_url.present? && session.user.cso_connected?

    key, id = session.user.cso_api_key, session.engine_session_id
    run { CompetitiveShooter.new(key).delete_session!(id) rescue CompetitiveShooter::Error }
  end

  def self.run(&work)
    if inline then work.call
    else Thread.new { Rails.application.executor.wrap(&work) }
    end
  end

  def initialize(session) = @session = session

  # Answers true once sent (or nothing new to send), false with the reason kept on the session.
  # `force` sends even when nothing changed; it also brings back a session deleted on the site.
  def call(force: false)
    return false unless self.class.sendable?(session, restore: force)

    body = payload
    # Nothing scored yet, or only sighters: the site refuses a send without a record shot.
    return true if body[:cards].none? { |card| card[:shots].any? { !it[:sighter] } }

    digest = Digest::SHA256.hexdigest(body.except(:restore).to_json)
    return true if !force && digest == session.site_sent_digest && session.site_send_error.nil?

    result = CompetitiveShooter.new(session.user.cso_api_key).send_session!(**body)
    session.update_columns(site_sent_at: Time.current, site_sent_digest: digest, site_sent_result: result, site_send_error: nil,
                           site_url: result["url"], site_share_url: result["share_url"], site_deleted_at: nil)
    SitePlan.expire(session.user) if session.site_linked?
    true
  rescue CompetitiveShooter::Gone
    session.update_columns(site_deleted_at: Time.current, site_send_error: nil, site_sent_digest: nil)
    false
  rescue CompetitiveShooter::Error => e
    session.update_columns(site_send_error: e.message)
    false
  end

  # The session as the site's POST /api/v1/air_sessions takes it: each card's scored shots in the
  # order fired (unscored captures left out), as the shooter called them (Shot#final_*), positions
  # in mm from the centre with y flipped to DOWN (Spotter's y is up). A shot out of time is a "0",
  # flagged, at its place. Sighters go too since 2026-12-02, flagged `sighter: true` in their place
  # (a coach reads the first shot of a session and of each card); the site counts them toward
  # nothing scored, and needs that site version first, since an older one would score them.
  def payload
    info = session.course_info
    cards = session.cards.sort_by(&:number).map { |card| card.scored_shots.sort_by(&:fired_at) }
    {
      session_id: session.engine_session_id.to_s, target: session.target, name: info&.name || "Practice",
      started_at: session.started_at.utc.iso8601, shooting_seconds: session.shooting_seconds.round,
      whole_rings: session.whole_rings?, series_size: info&.series_size || SessionSummary::SERIES, group_of: session.group_of,
      exercises: session.exercises.map(&:name), gun: session.gun&.name, pellet: session.pellet&.name, lot: session.pellet&.lot.presence,
      rounds_fired: session.cards.sum { it.scored_shots.size }, block_id: session.site_block_id,
      restore: session.site_deleted_at.present? || nil,
      cards: cards.reject(&:empty?).map { |shots| { shots: shots.map { shot_json(it, course: info.present?) } } }
    }.compact
  end

  private
    attr_reader :session

    def shot_json(shot, course:)
      json = if shot.penalized? then { value: "0", penalized: true }
      else
        { value: shot.final_ring.to_i == 10 && shot.final_inner_ten? ? "X" : shot.final_ring.to_i.to_s,
          decimal: shot.final_decimal&.to_f&.round(1) }
      end
      json[:at] = shot.fired_at.utc.iso8601(3)   # to the millisecond: the site times the gaps between shots
      if shot.final_x_mm && shot.final_y_mm
        json[:x_mm] = shot.final_x_mm.round(2)
        json[:y_mm] = (-shot.final_y_mm).round(2)
      end
      if shot.sighter? then json[:sighter] = true
      elsif course && shot.series then json[:series] = shot.series
      end
      json.compact
    end
end
