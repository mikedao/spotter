# Reviewing one shot: its close-ups and how it was scored, and the shooter's call.
# The call is stored beside the rules' proposal, never over it (see Shot).
class ShotsController < ApplicationController
  before_action :set_shot

  def show
    @session = @shot.practice_session
    @review = ShotReview.new(@shot)
  end

  def update
    review = ShotReview.new(@shot)
    blind = review.blind?
    if blind && call_params[:ring].blank?
      return redirect_to(shot_path(@shot), alert: "Pick the ring you see first.")
    end

    following = review.after_save   # decided before this call is saved
    @shot.record_call!(**call_params.to_h.symbolize_keys)
    accepted = following ? 0 : review.accept_rest!
    LiveBroadcast.new(@shot.practice_session).call
    notice = "Call saved for card #{@shot.card.number}, shot #{@shot.number}."
    notice += " #{reveal(@shot)}" if blind
    notice += " #{accepted} unflagged #{'shot'.pluralize(accepted)} accepted as scored." if accepted.positive?
    redirect_to(following ? shot_path(following) : practice_session_path(@shot.practice_session), notice:)
  rescue ActiveRecord::RecordInvalid => e
    redirect_to shot_path(@shot), alert: e.record.errors.full_messages.to_sentence
  end

  # Score a capture the engine couldn't: the shooter tapped the hole on its
  # picture (pixel x, y of the after frame).
  # In the live range screen's plot panel (a turbo-frame): the capture to tap.
  def plot
  end

  # From the plot panel the answer stays in the panel (the range screen keeps
  # going); from the shot's own page, back to it. Mid-session the range screen
  # updates and the announcer reads the shot as for any other.
  def pinpoint
    ShotPinpoint.new(@shot).call(params.require(:px), params.require(:py))
    session = @shot.practice_session.reload
    if session.live?
      EngineRunner.plotted!(session, @shot)   # the engine counts it and takes it into its baseline
      LiveBroadcast.new(session).call
      PersonalityAnnouncer.for(@shot.practice_session)&.shot!(@shot) || Announcement.for_shot(@shot).deliver!
      Commentary.after_event(session, type: "shot", record: @shot)
    end
    return render(:plotted) if turbo_frame_request?

    redirect_to shot_path(@shot), notice: "Scored by hand: card #{@shot.card.number}, shot #{@shot.number}. " \
                                          "Drag the amber circle to fine-tune it."
  rescue ShotPinpoint::Failed, ArgumentError => e
    if turbo_frame_request?
      @error = e.message
      return render(:plot, status: :unprocessable_content)
    end
    redirect_to shot_path(@shot), alert: "Couldn't score it: #{e.message}."
  end

  # Delete a shot that wasn't a real one; the card renumbers, a live range
  # screen updates.
  def destroy
    session = @shot.practice_session
    card_number = @shot.card.number
    label = "card #{card_number}, shot #{@shot.number}"
    EngineRunner.forget!(session, [ @shot ]) if session.live?
    @shot.remove!
    LiveBroadcast.new(session.reload).call if session.live?
    return render_toast(:notice, "Deleted #{label}.") if params[:back] == "live"

    back = params[:back] == "card" ? practice_session_card_path(session, card_number) : practice_session_path(session)
    redirect_to back, notice: "Deleted #{label}.", status: :see_other
  end

  private
    # Only the owner's shots: another user's id is a 404, not a peek.
    def set_shot
      @shot = Shot.joins(card: :practice_session)
                  .where(practice_sessions: { user_id: Current.user.id })
                  .includes(card: :practice_session).find(params[:id])
    end

    # After a blind call: what the engine (and the model) made of it.
    def reveal(shot)
      text = "You called #{shot.call_ring}; the engine scored #{format('%.1f', shot.decimal_score)} (ring #{shot.ring}"
      if shot.scored_by_model?
        text + " by the model), the rules ring #{shot.rules_ring}."
      else
        text + (shot.model_ring ? "), the model ring #{shot.model_ring}." : ").")
      end
    end

    def call_params
      params.expect(shot: [ :ring, :decimal, :x_mm, :y_mm, :note ])
    end
end
