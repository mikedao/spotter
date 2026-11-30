# The guided hold drill: pick the settings,
# run it on a timer page, and keep what it reports (HoldDrill).
class HoldDrillsController < ApplicationController
  # Start one with your own settings, and see the ones you have done.
  def index
    @settings = HoldDrill.settings(params)
    @drills = Current.user.hold_drills.newest_first.limit(20)
  end

  # The timer page. ?reps=&hold=&rest= (clamped).
  def new
    @settings = HoldDrill.settings(reps: params[:reps], hold_seconds: params[:hold], rest_seconds: params[:rest])
    @voice = Voice.picked(Current.user)
    @cues = HoldDrill::CUES.to_h { [ it, Voice.piece_url(@voice.id, it) ] }   # where the browser gets each cue, in the user's voice
  end

  def create
    drill = Current.user.hold_drills.new(result_params.merge(performed_at: Time.current))
    if drill.save
      redirect_to hold_drills_path, notice: "Saved: #{drill.summary}.", status: :see_other
    else
      redirect_to hold_drills_path, alert: "#{drill.errors.full_messages.to_sentence}.", status: :see_other
    end
  end

  private
    def result_params = params.expect(hold_drill: %i[ reps hold_seconds rest_seconds reps_done let_downs held_seconds ])
end
