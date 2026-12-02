# The range screen's "since last shot" clock, for a plan block that sets the pace
# (PracticeSession#rhythm, e.g. one shot every 30 to 40 seconds; the shooter,
# 2026-12-02). Counts up from the card's latest shot: grey before the window,
# green inside it, amber past it; a tone as the window opens and a lower one as
# it closes (through the announcer, so the Sound button rules them). shot_clock_controller.js ticks it.
#
# It lives in the latest-shot panel, which LiveBroadcast replaces on every engine
# event, so it is always started from the newest shot. The server sends the shot's
# AGE, not its time: the laptop's clock and the server's need not agree.
class ShotClockComponent < ApplicationComponent
  def initialize(session:, shot:, now: Time.current)
    @session = session
    @shot = shot
    @now = now
  end

  def render? = @session.live? && @shot&.fired_at.present? && window.present?

  def window = @window ||= @session.rhythm
  def age_ms = ((@now - @shot.fired_at) * 1000).round.clamp(0, nil)
  def label = "#{window.begin}–#{window.end} s"
end
