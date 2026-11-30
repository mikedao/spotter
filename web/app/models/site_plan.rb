# The member's training plan, as CompetitiveShooter.org keeps it (every plan lives there;
# Spotter runs its air blocks: fl-shooters docs/plans/training-plans.md "The Spotter link").
# One read covers the last week through today, cached for a couple of minutes, so Practice,
# the Start step and a session page don't each call the site.
#
#   plan = SitePlan.new(user)
#   plan.today                 # => SitePlan::Day or nil (no key, no plan, no day today, or out of reach)
#   plan.today.runnable        # => the air blocks Spotter can shoot (not the blank-paper one)
#   plan.day(Date.new(2026, 12, 8))   # the day a session was shot, for "Count it as…"
#   plan.error                 # => what went wrong, in words, or nil
#   plan.live?                 # => a plan under way on the site
class SitePlan
  CACHE_FOR = 2.minutes
  DOWN_FOR = 1.minute   # a site out of reach isn't asked again on every page
  LOOK_BACK = 6   # days before today: a week through today

  # One block of a day. Air blocks carry what a session needs; others only their place.
  Block = Data.define(:id, :kind, :role, :name, :minutes, :done, :variant, :theme, :instructions, :shots,
                      :series_size, :series, :scored, :recorded, :day_on, :day_url, :day_week, :day_theme) do
    def self.from(json, day_on:, day_url:, day_week: nil, day_theme: nil)
      new(id: json["id"], kind: json["kind"], role: json["role"], name: json["name"], minutes: json["minutes"],
          done: json["done"] == true, variant: json["variant"], theme: json["theme"], instructions: json["instructions"],
          shots: json["shots"], series_size: json["series_size"], series: json["series"], scored: json["scored"] != false,
          recorded: json["recorded"] || {}, day_on: day_on.to_date, day_url:, day_week:, day_theme:)
    end

    # The copy kept on a session (practice_sessions.site_block).
    def self.from_stored(hash)
      hash.presence && from(hash, day_on: Date.iso8601(hash["day_on"]), day_url: hash["day_url"], day_week: hash["day_week"], day_theme: hash["day_theme"])
    end

    def stored = to_h.transform_keys(&:to_s).merge("day_on" => day_on.iso8601)

    def air? = kind == "air"
    # Shot for a score: Spotter can run it. "Shoot the white" is blank paper (scored: false).
    def runnable? = air? && scored
    def extra? = role == "extra"
    def per_card = shots.to_i.positive? ? [ 10, shots ].min : 10
    def group = (5 if series_size == 5)
    MATCH_SIMULATION = "air_match_simulation"
    def course = ("match" if variant == MATCH_SIMULATION)
    def match_simulation? = variant == MATCH_SIMULATION
    def shots_in = recorded["shots"].to_i
    # "Week 2 · Tue Dec 8 · Hold"
    def day_label = [ ("Week #{day_week}" if day_week), day_on.strftime("%a %b %-d"), day_theme ].compact.join(" · ")
  end

  Day = Data.define(:on, :week, :kind, :theme_name, :done, :url, :blocks) do
    def self.from(json)
      on = Date.iso8601(json["date"])
      new(on:, week: json["week"], kind: json["kind"], theme_name: json["theme_name"], done: json["done"] == true,
          url: json["url"], blocks: Array(json["blocks"]).map { Block.from(it, day_on: on, day_url: json["url"], day_week: json["week"], day_theme: json["theme_name"]) })
    end

    def runnable = blocks.select(&:runnable?)
    def unscored_air = blocks.select { it.air? && !it.scored }
    def rest? = kind == "rest"
  end

  attr_reader :user

  def initialize(user, today: Time.zone.today)
    @user = user
    @today = today
  end

  def self.expire(user, today: Time.zone.today) = Rails.cache.delete(cache_key(user, today))
  def self.cache_key(user, today) = [ "site_plan", user.id, Digest::SHA256.hexdigest(user.cso_api_key.to_s).first(12), today.iso8601 ]

  def connected? = user.cso_connected?
  def live? = loaded["plan"].present?
  def plan_url = loaded.dig("plan", "url")
  def error = (loaded; @error)
  def today = day(@today)

  # The day `on`, from the week's read when it is in it, else asked for on its own.
  def day(on)
    on = on.to_date
    json = if on.between?(@today - LOOK_BACK, @today) then loaded["days"]
    else fetch(on, on)&.dig("days")
    end
    Array(json).find { it["date"] == on.iso8601 }&.then { Day.from(it) }
  end

  private
    def loaded
      @loaded ||= if !connected? then NOTHING
      else
        read = Rails.cache.fetch(self.class.cache_key(user, @today)) do
          got = fetch(@today - LOOK_BACK, @today)
          Rails.cache.write(self.class.cache_key(user, @today), got || { "error" => @error }, expires_in: got ? CACHE_FOR : DOWN_FOR)
          got || { "error" => @error }
        end
        @error ||= read["error"]
        read["error"] ? NOTHING : read
      end
    end

    NOTHING = { "plan" => nil, "days" => [] }.freeze

    def fetch(from, to)
      CompetitiveShooter.new(user.cso_api_key).training_days(from:, to:)
    rescue CompetitiveShooter::Error => e
      @error = e.message
      nil
    end
end
