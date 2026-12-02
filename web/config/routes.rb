Rails.application.routes.draw do
  root "practice_sessions#index"

  # Sign in / out (Rails 8 authentication) and open sign-up. No PIN-reset
  # route: the app sends no email (bin/rails users:reset_pin instead).
  get "sign_in", to: "sessions#new", as: :new_session
  resource :session, only: %i[ create destroy ]
  get "sign_up", to: "registrations#new", as: :new_registration
  post "sign_up", to: "registrations#create", as: :registration

  # New session: a setup wizard every time - camera, camera check, microphone
  # and sound check, then start. Before `practice/:id` so "new" isn't an id.
  scope "practice/new", controller: "session_setup", as: "setup" do
    post "/", action: :create, as: ""                       # find devices, then step 1
    get "camera", action: :camera, as: :camera
    post "camera", action: :choose_camera
    get "check", action: :check, as: :check
    post "check", action: :recheck
    post "check/stop", action: :stop_check, as: :stop_check
    get "check/overlay", action: :overlay, as: :overlay
    get "microphone", action: :microphone, as: :microphone
    post "microphone", action: :listen
    post "microphone/stop", action: :stop_listen, as: :stop_listen
    post "microphone/heard", action: :heard, as: :heard   # the browser's sound check heard a shot
    patch "microphone/level", action: :trigger_level, as: :trigger_level   # this mic's trigger level
    get "start", action: :start, as: :start
  end

  resources :practice_sessions, only: %i[ index show create update destroy ], path: "practice" do
    post :stop, on: :member
    patch :diary, on: :member        # the session diary: exercises, problems, fixes, learned
    patch :site_link, on: :member    # count a finished session for a block of the plan on CompetitiveShooter.org, after the fact
    post :site_send, on: :member     # send it to CompetitiveShooter.org (again), with restore after the site deleted it
    post :site_share, on: :member    # send it if needed, then open its share page on the site
    post :start_match, on: :member   # end a match's sighting time early
    post :refind, on: :member        # the camera got bumped: re-locate the target
    post :pause_scoring, on: :member   # changing cards: score nothing until resumed
    post :resume_scoring, on: :member
    post :resume, on: :member, path: "continue"   # carry on a finished practice session from today
    get :camera, on: :member   # the live camera picture, relayed from the engine
    post :trigger, on: :member # a shot the range screen's browser heard (mic "browser"), relayed to the engine
    resource :missed_shot, only: %i[ create show ]   # "Missed shot": the engine looks now; plot what it can't find
    resource :shotmetrix, only: :show, controller: "shotmetrix"   # the session as Shotmetrix QR codes
    resource :report, only: :show   # the session as a printable report (Save as PDF)
    resources :cards, only: %i[ show destroy ], param: :number   # any card of the session, its shots deletable
  end
  resources :shots, only: %i[ show update destroy ] do
    post :pinpoint, on: :member   # score a capture by tapping its hole
    get :plot, on: :member        # ...in a panel over the live range screen
  end

  # The hold drill: a guided timer (raise, hold, lower, rest), results kept for the journal.
  resources :slow_drills, only: %i[ index new create ], path: "slow"
  resources :timed_drills, only: %i[ index new create ], path: "timed"
  resources :hold_drills, only: %i[ index new create ], path: "holds"

  # The training plan lives on CompetitiveShooter.org: this page shows today's air pistol work
  # from it, or says where plans are made and how to connect (SitePlan).
  resource :training_plan, only: :show, path: "plan"

  # The learned scoring model: how its training is going (ModelProgress).
  resource :scoring_model, only: :show, path: "model"

  # The journal: trends across sessions, against the shooter's goal.
  resource :journal, only: %i[ show update ] do
    get :report   # the journal as a printable progress report (Save as PDF)
  end

  # Gear: the shooter's guns and pellets (one per lot), picked per session.
  get "gear", to: "gear#show", as: :gear
  resources :guns, only: %i[ new create show edit update ]
  resources :pellets, only: %i[ new create edit update ]

  # Settings: the announcer voice (pick one, hear each one's sample).
  get "settings", to: "settings#show", as: :settings
  patch "settings", to: "settings#update"
  patch "settings/competitive_shooter", to: "settings#competitive_shooter", as: :competitive_shooter_setting
  patch "settings/chatty", to: "settings#chatty", as: :chatty_setting   # the range screen's Chatty button
  patch "settings/shot_clock", to: "settings#shot_clock", as: :shot_clock_setting
  resource :personality, only: :update   # Settings, Personalities: none or one (Personality)
  resource :voice, only: :update do
    post :prepare   # render chatty mode's lines in the user's voice now, in the background
  end
  get "voices/:id/sample", to: "voices#sample", as: :voice_sample
  get "voices/:id/piece", to: "voices#piece", as: :voice_piece   # ?text=shot%204: one announcement piece

  # The wizard's camera step: look again, and each camera's preview picture.
  post "cameras/refresh", to: "cameras#refresh", as: :refresh_cameras
  get "cameras/:index/preview", to: "cameras#preview", as: :camera_preview, constraints: { index: /\d+/ }

  namespace :api do
    post "events", to: "events#create"
  end

  get "up" => "rails/health#show", as: :rails_health_check

  # Installable as an app (its own window, no browser tabs or address bar).
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
end
