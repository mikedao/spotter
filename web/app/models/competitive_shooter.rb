# CompetitiveShooter.org's API (fl-shooters, docs at /developers), on the member's key ticked
# "Read your training plan and send air scores" there:
#
# - the training plan (2026-11-29; every plan lives on the site, Spotter runs its air blocks,
#   SitePlan): the plan's days.
# - sessions (2026-11-30, fl-shooters docs/plans/spotter-sessions.md): a finished session sent
#   whole, kept there on a private page that draws and posts the share pictures; a plan
#   session's shots go into its block too. Sending the same session again replaces it.
#
#   cso = CompetitiveShooter.new(user.cso_api_key)
#   cso.training_days(from: Date.current, to: Date.current)   # => { "plan" => {...} | nil, "days" => [...] }
#   cso.send_session!(session_id: "41", target: "pistol", cards: [ ... ], ...)
#   # => { "id" => "Ab3…", "url" => "https://competitiveshooter.org/air_sessions/Ab3…", "share_url" => "…", "block" => {...} }
#   cso.delete_session!("41")
class CompetitiveShooter
  class Error < StandardError; end
  # The member deleted this session on the site: it isn't sent again unless they ask (restore).
  class Gone < Error; end

  BASE_URL = ENV.fetch("SPOTTER_CSO_URL", "https://competitiveshooter.org")

  def initialize(key, base_url: BASE_URL)
    raise Error, "Add your CompetitiveShooter.org API key in Settings first." if key.blank?

    @key = key
    @base_url = base_url
  end

  # The live plan's days from..to (at most 31), every block named, air blocks in full.
  def training_days(from:, to:)
    uri = URI.join(@base_url, "/api/v1/training/days")
    uri.query = URI.encode_www_form(from: from.iso8601, to: to.iso8601)
    training(perform(uri, Net::HTTP::Get.new(uri), open_timeout: 5, read_timeout: 8), 200)   # a page waits on it
  end

  # One finished session, whole (the body AirSessionPayload builds); answers where it lives on the site.
  def send_session!(**body)
    uri = URI.join(@base_url, "/api/v1/air_sessions")
    request = Net::HTTP::Post.new(uri)
    request["Content-Type"] = "application/json"
    request.body = body.to_json
    training(perform(uri, request, read_timeout: 30), 200, 201)
  end

  # Deleted in Spotter: gone from the site too. Nothing there is fine.
  def delete_session!(session_id)
    uri = URI.join(@base_url, "/api/v1/air_sessions/#{ERB::Util.url_encode(session_id.to_s)}")
    response = perform(uri, Net::HTTP::Delete.new(uri), read_timeout: 15)
    return true if [ 204, 404 ].include?(response.code.to_i)

    training(response, 204)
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

    def training(response, *ok)
      data = JSON.parse(response.body.to_s) rescue {}
      return data if ok.include?(response.code.to_i)
      raise Gone, data["error"].presence || "You deleted this session on CompetitiveShooter.org." if response.code.to_i == 410

      message = data["error"].presence || Array(data["errors"]).join(", ").presence
      raise Error, case response.code.to_i
      when 401 then "CompetitiveShooter.org didn't accept your API key - it may have been revoked. Check it in Settings."
      when 403
        if message.to_s.include?("ticked")
          "Your CompetitiveShooter.org key can't read your training plan. Make a key there with “Read your training plan and send air scores” ticked and paste it in Settings."
        else
          "CompetitiveShooter.org won't take requests from your account right now: confirm your email, or agree to their updated terms on the site."
        end
      when 404 then "CompetitiveShooter.org doesn't have that any more."
      when 429 then "That's more than CompetitiveShooter.org takes in an hour. Try again later."
      else "CompetitiveShooter.org said: #{message || "HTTP #{response.code}"}"
      end
    end
end
