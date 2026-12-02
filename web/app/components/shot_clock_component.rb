# The range screen's "since last shot" clock (the shooter, 2026-12-02): counts up
# from the card's latest shot in every live session, unless hidden in Settings
# (User#shot_clock). A plan block that sets the pace (PracticeSession#rhythm, e.g.
# one shot every 30 to 40 seconds) colours it: grey before the window, green inside
# it, amber past it; without one it stays grey. It beeps at the seconds Settings
# says (User#shot_clock_beeps_for: the plan's window by default), through the
# announcer, so the Sound button rules them; the last of several is a lower note.
# shot_clock_controller.js ticks it.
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

  def render? = @session.live? && @shot&.fired_at.present? && @session.user.shot_clock

  def window = @window ||= @session.rhythm
  def beeps = @session.user.shot_clock_beeps_for(@session)
  def age_ms = ((@now - @shot.fired_at) * 1000).round.clamp(0, nil)
  def label = window ? "#{window.begin}–#{window.end} s" : "since shot"
end
