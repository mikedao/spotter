# Sends a finished session's shots into the CompetitiveShooter.org plan block it was shot
# for (fl-shooters docs/plans/training-plans.md "The Spotter link", decision 7): when the
# session ends, after every call saved on review, after a Continue. The site replaces this
# session's shots on each send, so sending again is harmless; a send whose shots haven't
# changed since the last good one is skipped. Runs on a thread (this app has no job worker),
# so the range screen never waits on the site; inline in tests.
#
#   SitePlanSender.later(session)        # from the callbacks
#   SitePlanSender.new(session).call     # "Send again" (force: true)
class SitePlanSender
  cattr_accessor :inline, default: Rails.env.test?

  def self.later(session)
    return unless sendable?(session)

    if inline then new(session).call
    else
      id = session.id
      Thread.new { Rails.application.executor.wrap { PracticeSession.find_by(id:)&.then { new(it).call } } }
    end
  end

  # Not while it runs, and not once deleted (its shots' callbacks run after the session is gone).
  def self.sendable?(session)
    session.site_block_id.present? && !session.live? && session.user.cso_connected? && PracticeSession.exists?(session.id)
  end

  def initialize(session) = @session = session

  # Answers true once sent (or nothing new to send), false with the reason kept on the session.
  def call(force: false)
    return false unless self.class.sendable?(session)

    shots = payload
    return true if shots.empty?   # nothing scored yet: the site refuses an empty send

    digest = Digest::SHA256.hexdigest(shots.to_json)
    return true if !force && digest == session.site_sent_digest && session.site_send_error.nil?

    result = CompetitiveShooter.new(session.user.cso_api_key)
                               .send_result!(block_id: session.site_block_id, session_id: session.engine_session_id, shots:)
    session.update_columns(site_sent_at: Time.current, site_sent_digest: digest, site_sent_result: result, site_send_error: nil)
    SitePlan.expire(session.user)
    true
  rescue CompetitiveShooter::Error => e
    session.update_columns(site_send_error: e.message)
    false
  end

  # Match and practice shots in the order fired, sighters and unscored captures left out, as
  # the shooter called them (Shot#final_*). Out of time counts as a 0. Positions in mm from
  # the centre with y flipped to DOWN, as the site keeps them (Spotter's y is up).
  def payload
    session.cards.flat_map(&:scored_shots).reject(&:sighter?).sort_by(&:fired_at).map { shot_json(it) }
  end

  private
    attr_reader :session

    def shot_json(shot)
      return { value: "0", at: shot.fired_at.utc.iso8601 } if shot.penalized?

      value = shot.final_ring.to_i == 10 && shot.final_inner_ten? ? "X" : shot.final_ring.to_i.to_s
      json = { value:, at: shot.fired_at.utc.iso8601 }
      json[:decimal] = shot.final_decimal.to_f.round(1) if shot.final_decimal
      if shot.final_x_mm && shot.final_y_mm
        json[:x_mm] = shot.final_x_mm.round(2)
        json[:y_mm] = (-shot.final_y_mm).round(2)
      end
      json
    end
end
