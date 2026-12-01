class PracticeSessionsController < ApplicationController
  RECENT_SESSIONS = 5   # Practice lists these; the rest open under "Show all"

  before_action :set_session, only: %i[ show update diary site_link site_send site_share stop start_match refind pause_scoring resume_scoring resume trigger destroy ]

  def index
    @sessions = Current.user.practice_sessions.newest_first.includes(:gun, :pellet, cards: :shots)
    @running = EngineRunner.running
    @home = PracticeHome.new(Current.user, running: @running)
  end

  # The range screen: live while the session runs, its record afterwards.
  def show
    EngineRunner.reconcile!(@session)
  end

  # Start: the setup wizard's last step. Create the session and launch the
  # engine for it, once this user's checks have let go of the camera and mic.
  def create
    params = start_params
    site_block = SitePlan::Block.from_stored(Current.user.setup_site_block)
    logger.info "[setup] start: mode #{params[:mode].inspect}, site block #{site_block&.id.inspect}"
    # "What are you shooting?": the plan block ("plan"), practice ("") or a course. Picking
    # anything but the plan block starts an ordinary session, not counted for the plan.
    mode = params[:mode]
    site_block = nil if mode && mode != "plan"
    course = if mode == "plan" then site_block&.course
    elsif mode then mode.presence
    else params[:course]
    end
    RigCheck.stop_for!(Current.user)
    gear = GearParams.new(Current.user, gear_params).attributes
    session = EngineRunner.start!(user: Current.user, target: params[:target], per_card: params[:per_card],
                                  camera: params[:camera], mic: params[:mic], course:, gear:)
    group_of = params[:group_of].presence&.to_i
    session.update!(group_of:) if [ 0, 5, 10 ].include?(group_of)   # anything else: as before (the plan's, else the card)
    session.update!(site_block_id: site_block.id, site_block: site_block.stored) if site_block
    Current.user.update!(setup_site_block: nil)
    redirect_to practice_session_path(session)
  rescue EngineRunner::BadCamera => e
    redirect_to setup_start_path, alert: "#{e.message.upcase_first}."
  rescue RigCheck::Busy => e
    redirect_to setup_start_path, alert: "#{e.message.upcase_first}."
  rescue EngineRunner::Busy => e
    redirect_to practice_sessions_path, alert: "#{e.message} - one session at a time on this rig."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to setup_start_path, alert: e.record.errors.full_messages.to_sentence
  end

  # Count a finished, unlinked session for an air block of the plan on CompetitiveShooter.org,
  # of the day it was shot (SitePlanLinkComponent); its shots are sent there at once.
  def site_link
    on = @session.started_at.in_time_zone.to_date
    block = on >= Time.zone.today - SitePlan::LOOK_BACK && SitePlan.new(Current.user).day(on)&.runnable&.find { it.id == params[:block].to_i && it.course.to_s == @session.course.to_s }
    if @session.live? || @session.site_linked? || @session.plan_week || !block
      return redirect_to(practice_session_path(@session), alert: "That can't be counted for the plan.", status: :see_other)
    end

    @session.link_to_site_block!(block)
    sent = SiteSessionSender.new(@session).call   # the shooter is waiting on this page: not on a thread
    redirect_to practice_session_path(@session), status: :see_other,
                **(sent ? { notice: "Counted for the plan: #{block.name}." } : { alert: "Counted for #{block.name}, but not sent yet: #{@session.reload.site_send_error}" })
  end

  # "Send to the site" / "Send again": the whole session to CompetitiveShooter.org now, even if
  # nothing changed (and back after it was deleted there); kept in step from then on.
  def site_send
    return redirect_to(practice_session_path(@session), alert: "Finish the session first.", status: :see_other) if @session.live?

    @session.update_columns(site_wanted: true)
    sent = SiteSessionSender.new(@session).call(force: true)
    message = if sent then { notice: "Sent to CompetitiveShooter.org." }
    else { alert: "Not sent: #{@session.reload.site_send_error || "nothing to send"}" }
    end
    redirect_to practice_session_path(@session, anchor: "site"), status: :see_other, **message
  end

  # Share: the site draws and posts the pictures now (fl-shooters docs/plans/spotter-sessions.md,
  # decision 3). The session goes there first if it isn't there as it stands, then the browser
  # opens its share page on the site.
  def site_share
    return redirect_to(practice_session_path(@session), alert: "Finish the session first.", status: :see_other) if @session.live?

    @session.update_columns(site_wanted: true)
    sent = SiteSessionSender.new(@session).call
    @session.reload
    if @session.site_deleted_at
      redirect_to practice_session_path(@session, anchor: "site"), status: :see_other,
                  alert: "You deleted this session on CompetitiveShooter.org. Send it again first to share it."
    elsif sent && @session.site_share_url.present?
      redirect_to @session.site_share_url, allow_other_host: true, status: :see_other
    else
      redirect_to practice_session_path(@session, anchor: "site"), status: :see_other,
                  alert: "Couldn't send it to CompetitiveShooter.org: #{@session.site_send_error || "nothing to share yet"}"
    end
  end

  # The session's gun, pellets and gun adjustments - set at the start, changeable
  # any time (during the session or after), from the session page.
  def update
    if @session.update(GearParams.new(Current.user, gear_params).attributes)
      redirect_to practice_session_path(@session, anchor: "gear"), notice: "Saved the gun and pellets.", status: :see_other
    else
      redirect_to practice_session_path(@session, anchor: "gear"), alert: "#{@session.errors.full_messages.to_sentence}.", status: :see_other
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to practice_session_path(@session, anchor: "gear"), alert: "#{e.record.errors.full_messages.to_sentence}.", status: :see_other
  end

  # The session diary: exercise tags, problems, what fixed them, what was learned.
  def diary
    DiaryParams.new(Current.user, diary_params).apply!(@session)
    redirect_to practice_session_path(@session, anchor: "diary"), notice: "Saved the diary.", status: :see_other
  rescue ActiveRecord::RecordInvalid => e
    redirect_to practice_session_path(@session, anchor: "diary"), alert: "#{e.record.errors.full_messages.to_sentence}.", status: :see_other
  end

  # A sound the range screen's browser heard (browser_trigger_controller.js),
  # relayed to the engine at once; the engine decides whether it is a shot. No
  # page load (the sound, and the microphone, would stop).
  def trigger
    sound = params.permit(:ago_ms, :over_db, :len_ms)
    ok = EngineRunner.trigger!(@session, ago_ms: sound[:ago_ms], over_db: sound[:over_db], len_ms: sound[:len_ms])
    head(ok ? :no_content : :conflict)   # 409: not listening through the browser, or no engine
  end

  # Stop: the same as Ctrl+C - the engine does its final check, then ends the session.
  def stop
    EngineRunner.stop!(@session)
    redirect_to practice_session_path(@session)   # the header says "Stopping…" until it has
  end

  # "Re-find target": the engine re-locates the card (after a bump). No page
  # load - that would stop the sound; the status line and "ready" answer it.
  def refind
    EngineRunner.refind!(@session) ? head(:no_content) : head(:conflict)   # 409: an engine too old for it
  end

  # "Pause scoring" / "Resume scoring": change cards without false shots. The
  # engine ignores sounds and camera checks while paused; on resume it takes a
  # fresh baseline and works out same card or new. No page load (the sound).
  def pause_scoring
    EngineRunner.pause!(@session) ? head(:no_content) : head(:conflict)   # 409: not running, or too old
  end

  def resume_scoring
    EngineRunner.resume_scoring!(@session) ? head(:no_content) : head(:conflict)
  end

  # Continue a finished practice session from today: the engine starts again on
  # the same session, rig and gear, and works out whether the card on the target
  # carries on or a new one starts.
  def resume
    RigCheck.stop_for!(Current.user)
    EngineRunner.continue!(@session)
    redirect_to practice_session_path(@session)
  rescue EngineRunner::NotContinuable, RigCheck::Busy => e
    redirect_to practice_session_path(@session), alert: "#{e.message.upcase_first}."
  rescue EngineRunner::Busy => e
    redirect_to practice_session_path(@session), alert: "#{e.message} - one session at a time on this rig."
  end

  # "Start match": end the sighting time now; the range officer calls the match.
  def start_match
    EngineRunner.start_match!(@session)
    redirect_to practice_session_path(@session)
  end

  # Delete a finished session and everything in it (cards, shots, your calls,
  # pictures). A running one must be stopped first.
  def destroy
    EngineRunner.reconcile!(@session)   # a session whose engine died is over
    if @session.destroy
      redirect_to practice_sessions_path, notice: "Deleted #{@session.title}.", status: :see_other
    else
      redirect_to practice_session_path(@session), alert: "#{@session.errors.full_messages.to_sentence}.", status: :see_other
    end
  end

  # The live camera picture, relayed from the engine (which holds the camera and
  # serves it on 127.0.0.1 only), so it stays behind the login and works from a
  # phone. Polled a few times a second by live_camera_controller.js; 204 = none
  # right now, 410 = the session is over (the page then drops the picture).
  def camera
    session = Current.user.practice_sessions.find(params[:id])
    return head(:gone) unless session.live?

    jpeg = EngineRunner.snapshot(session)
    return head(:no_content) unless jpeg

    response.headers["Cache-Control"] = "no-store"
    send_data jpeg, type: "image/jpeg", disposition: "inline"
  end

  private
    def set_session
      @session = Current.user.practice_sessions.includes(cards: :shots).find(params[:id])
    end

    def start_params
      params.expect(practice_session: [ :target, :per_card, :camera, :mic, :course, :mode, :group_of ])
    end

    def diary_params
      params.fetch(:practice_session, {}).permit(:new_exercise, :problems, :fixes, :learned, exercise_ids: [])
    end

    def gear_params
      params.fetch(:practice_session, {}).permit(:gun_id, :pellet_id, :gun_adjustments,
                                                 new_pellet: %i[ name lot weight_grains head_mm ])
    end
end
