# CompetitiveShooter.org's API (fl-shooters, docs at /developers), on the member's key:
#
# - posting: one post to the member's feed with up to 4 pictures. The post shows "via
#   Spotter". 10 posts an hour per member, counted together with the site's own form.
# - the training plan (2026-11-29; every plan lives on the site, Spotter runs its air
#   blocks, SitePlan): the plan's days, and a session's shots sent into an air block.
#   Both need a key ticked "Read your training plan and send air scores" there.
#
#   cso = CompetitiveShooter.new(user.cso_api_key)
#   cso.post!(body: "...", topics: [ "international-issf-pistol" ], images: [ [ "hero.jpg", bytes ] ])
#   # => { "id" => "p_...", "url" => "https://competitiveshooter.org/posts/..." }
#   cso.training_days(from: Date.current, to: Date.current)   # => { "plan" => {...} | nil, "days" => [...] }
#   cso.send_result!(block_id: 813, session_id: "41", shots: [ { value: "X", decimal: 10.4, ... } ])
class CompetitiveShooter
  class Error < StandardError; end

  BASE_URL = ENV.fetch("SPOTTER_CSO_URL", "https://competitiveshooter.org")
  VIA = "Spotter"
  MAX_IMAGES = 4
  MAX_TOPICS = 3
  BODY_MAX = 2000

  # The site's topics as listed on /developers (2026-11-20). An unknown slug is
  # refused by the site, so a topic added there needs adding here.
  TOPICS = {
    "international-issf-pistol" => "International / ISSF Pistol",
    "bullseye-precision-pistol" => "Bullseye / Precision Pistol",
    "gear" => "Gear",
    "other" => "Other"
  }.freeze

  # Air rifle has no topic of its own there.
  def self.default_topics(target) = target == "pistol" ? [ "international-issf-pistol" ] : [ "other" ]

  def initialize(key, base_url: BASE_URL)
    raise Error, "Add your CompetitiveShooter.org API key in Settings first." if key.blank?

    @key = key
    @base_url = base_url
    @uri = URI.join(base_url, "/api/v1/posts")
  end

  def post!(body:, topics:, images:)
    fields = [ [ "body", body.to_s ], [ "via", VIA ] ]
    topics.each { fields << [ "topics[]", it ] }
    images.each { |name, bytes| fields << [ "images[]", StringIO.new(bytes), { filename: name, content_type: "image/jpeg" } ] }

    request = Net::HTTP::Post.new(@uri)
    request.set_form(fields, "multipart/form-data")
    handle(perform(@uri, request, read_timeout: 60))
  end

  # The live plan's days from..to (at most 31), every block named, air blocks in full.
  def training_days(from:, to:)
    uri = URI.join(@base_url, "/api/v1/training/days")
    uri.query = URI.encode_www_form(from: from.iso8601, to: to.iso8601)
    training(perform(uri, Net::HTTP::Get.new(uri), open_timeout: 5, read_timeout: 8), 200)   # a page waits on it
  end

  # One session's shots (in firing order, y DOWN) into an air block; sending the same
  # session again replaces its shots there. Answers the block's state.
  def send_result!(block_id:, session_id:, shots:)
    uri = URI.join(@base_url, "/api/v1/training/blocks/#{Integer(block_id)}/result")
    request = Net::HTTP::Post.new(uri)
    request["Content-Type"] = "application/json"
    request.body = { session_id: session_id.to_s, shots: }.to_json
    training(perform(uri, request, read_timeout: 30), 200)
  end

  private
    def perform(uri, request, read_timeout:, open_timeout: 10)
      request["Authorization"] = "Bearer #{@key}"
      request["Accept"] = "application/json"
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout:, read_timeout:) do |http|
        http.request(request)
      end
    rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError => e
      raise Error, "Couldn't reach CompetitiveShooter.org (#{e.class.name.demodulize}). Check the connection and try again."
    end

    def training(response, ok)
      data = JSON.parse(response.body.to_s) rescue {}
      return data if response.code.to_i == ok

      message = data["error"].presence || Array(data["errors"]).join(", ").presence
      raise Error, case response.code.to_i
      when 401 then "CompetitiveShooter.org didn't accept your API key - it may have been revoked. Check it in Settings."
      when 403
        if message.to_s.include?("ticked")
          "Your CompetitiveShooter.org key can't read your training plan. Make a key there with both boxes ticked and paste it in Settings."
        else
          "CompetitiveShooter.org won't take requests from your account right now: confirm your email, or agree to their updated terms on the site."
        end
      when 404 then "That block isn't in your plan on CompetitiveShooter.org any more."
      when 429 then "That's more than CompetitiveShooter.org takes in an hour. Try again later."
      else "CompetitiveShooter.org said: #{message || "HTTP #{response.code}"}"
      end
    end

    def handle(response)
      data = JSON.parse(response.body.to_s) rescue {}
      case response.code.to_i
      when 201 then data
      when 401 then raise Error, "CompetitiveShooter.org didn't accept your API key - it may have been revoked. Check it in Settings."
      when 403 then raise Error, "CompetitiveShooter.org won't take posts from your account right now: confirm your email, or agree to their updated terms on the site."
      when 429 then raise Error, "That's CompetitiveShooter.org's limit of 10 posts an hour. Try again later."
      else raise Error, "CompetitiveShooter.org refused the post: #{Array(data['errors']).join(', ').presence || "HTTP #{response.code}"}"
      end
    end
end
