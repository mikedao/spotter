# "Missed shot" on the live range screen: the scorer missed a hole the shooter
# can see. No clap needed: the engine looks at the card now (EngineRunner.report_missed!,
# its live view's POST /missed) as it would after a sound. Whatever comes back is a
# shot with trigger "reported" - scored, if the rules found the hole once asked; else
# an unscored capture, which this panel opens for plotting (the shots/plot form).
# Either way it is kept as a case the scorer missed, for the learned model.
#
# The answer comes from the engine's own event, so the panel (the plot dialog's
# turbo-frame) waits for it by asking again (GET show, frame_poll_controller.js)
# rather than holding one of Puma's few threads while the engine reports.
class MissedShotsController < ApplicationController
  WAIT = 20.seconds   # a capture with its pictures takes ~2-5 s; past this, say so

  before_action :set_session

  def create
    return message("The session isn't running any more.") unless @session.live?
    return message("Scoring is paused. Resume it first, then press Missed shot again.") if %w[ paused resuming ].include?(@session.status)
    return message("The engine can't take this - stop and start the session again to use Missed shot.") unless EngineRunner.report_missed!(@session)

    @since = Time.current.to_f
    render :waiting
  end

  def show
    @since = params.require(:since).to_f
    shot = @session.shots.where(trigger: "reported").where(created_at: Time.zone.at(@since - 1)..).order(:created_at).last
    if shot&.scored?
      @shot = shot
      render :found
    elsif shot&.after_image&.attached?
      @shot = shot
      render "shots/plot"
    elsif shot
      message("The engine couldn't take a picture of the card (#{shot.unscored_reason}).")
    elsif Time.current.to_f - @since > WAIT
      message("The engine didn't answer in time. If it's still not scored, press Missed shot again.")
    else
      render :waiting
    end
  end

  private
    def set_session
      @session = Current.user.practice_sessions.find(params[:practice_session_id])
    end

    def message(text)
      @message = text
      render :message
    end
end
