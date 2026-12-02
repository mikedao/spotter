# Settings: the announcer voice (VoicePickerComponent) and what it says -
# diagnostic mode and chatty mode - and the CompetitiveShooter.org API key.
class SettingsController < ApplicationController
  def show
  end

  # Diagnostic mode (also say why a shot is worth a look) and chatty mode (the
  # announcer comments: streaks, bests, pace, summaries). From now on.
  def update
    Current.user.update!(params.expect(user: [ :diagnostic_announcements, :chatty ]))
    redirect_to settings_path(anchor: "announcements"), notice: "Saved what the announcer says."
  end

  # The range screen's shot clock: shown or not, and when it beeps (User#shot_clock_beeps).
  def shot_clock
    p = params.expect(user: [ :shot_clock, :beeps_mode, :beeps_at ])
    beeps = p[:beeps_mode] == "custom" ? (User.beep_seconds_from(p[:beeps_at]) || "none") : p[:beeps_mode]
    if Current.user.update(shot_clock: p[:shot_clock], shot_clock_beeps: beeps)
      redirect_to settings_path(anchor: "shot_clock"), notice: "Saved the shot clock."
    else
      redirect_to settings_path(anchor: "shot_clock"),
                  alert: "Beeps: up to #{User::SHOT_CLOCK_MAX_BEEPS} times, each 1 to 600 seconds after the shot."
    end
  end

  # The CompetitiveShooter.org API key Share posts with; blank removes it.
  def competitive_shooter
    if params[:remove]
      Current.user.update!(cso_api_key: nil)
      return redirect_to settings_path(anchor: "competitive_shooter"), notice: "Removed your CompetitiveShooter.org key."
    end

    if Current.user.update(cso_api_key: params.dig(:user, :cso_api_key))
      redirect_to settings_path(anchor: "competitive_shooter"), notice: "Saved your CompetitiveShooter.org key."
    else
      redirect_to settings_path(anchor: "competitive_shooter"), alert: "That key #{Current.user.errors[:cso_api_key].first || "isn't right"}."
    end
  end

  # The range screen's Chatty button: on or off at will, mid-session, without a
  # page load (which would turn the sound off).
  def chatty
    Current.user.update!(chatty: ActiveModel::Type::Boolean.new.cast(params[:chatty]))
    render json: { chatty: Current.user.chatty }
  end
end
