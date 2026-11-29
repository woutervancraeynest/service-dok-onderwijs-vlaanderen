require "net/http"
require "openssl"
require "uri"
require "json"

module Onderwijs
  class Error < StandardError
    attr_reader :code

    def initialize(message, code: "API_ERROR")
      super(message)
      @code = code
    end
  end

  # HTTP client for the Onderwijs Vlaanderen API gateway. The API key travels
  # in the x-api-key header; request URLs and raw responses are never logged.
  #
  # One client serves one tool call: it keeps the connection open between
  # requests and enforces a total time budget below Dok's 30 s proxy timeout.
  class Client
    DEFAULT_BASE_URL = "https://onderwijs.api.vlaanderen.be".freeze
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 20
    TIME_BUDGET = 27
    RETRY_STATUSES = [502, 503, 504].freeze
    RETRY_DELAY = 1
    MIN_RETRY_BUDGET = 6

    def self.from_context(context)
      api_key = context.dig("configuration", "api_key").to_s.strip
      if api_key.empty?
        raise Error.new(
          "No Onderwijs Vlaanderen API key configured. Add it in the service settings of this project.",
          code: "NOT_CONFIGURED"
        )
      end

      new(api_key: api_key)
    end

    def initialize(api_key:, base_url: ENV.fetch("ONDERWIJS_API_URL", DEFAULT_BASE_URL), time_budget: TIME_BUDGET)
      @api_key = api_key
      @base_url = base_url.chomp("/")
      unless @base_url.start_with?("https://") || ENV["RACK_ENV"] == "test"
        raise Error.new("ONDERWIJS_API_URL must use https", code: "NOT_CONFIGURED")
      end

      @deadline = monotonic + time_budget
    end

    def inspect
      "#<#{self.class.name} base_url=#{@base_url}>"
    end

    def remaining
      @deadline - monotonic
    end

    # Returns the parsed JSON body, or nil for a 404 when allow_not_found is true.
    # Array values are sent comma-separated; nil values are dropped.
    def get(path, params = {}, allow_not_found: false)
      response = request(path, params)
      status = response.code.to_i
      return nil if status == 404 && allow_not_found

      check_status!(response)
      parse(response)
    end

    private

    def monotonic
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def request(path, params)
      uri = URI("#{@base_url}#{path}")
      query = encode(params)
      uri.query = query unless query.empty?

      response = perform(uri)
      return response unless RETRY_STATUSES.include?(response.code.to_i) && remaining > MIN_RETRY_BUDGET

      sleep(RETRY_DELAY)
      perform(uri)
    rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, Timeout::Error
      reset_connection
      raise Error.new("The Onderwijs Vlaanderen API did not respond in time. Try a narrower query or a smaller limit.",
                      code: "TIMEOUT")
    rescue SocketError, SystemCallError, IOError, Net::HTTPBadResponse, OpenSSL::SSL::SSLError => e
      reset_connection
      raise Error.new("Could not reach the Onderwijs Vlaanderen API (#{e.class}).", code: "UNREACHABLE")
    end

    def perform(uri)
      budget = remaining
      if budget < 1
        raise Error.new("This request needs more time than Dok allows. Narrow the selection (fewer schools, years or goals).",
                        code: "TIMEOUT")
      end

      http = connection(uri)
      http.read_timeout = [READ_TIMEOUT, budget].min
      http.request(Net::HTTP::Get.new(uri, "x-api-key" => @api_key, "Accept" => "application/json"))
    end

    def connection(uri)
      return @http if @http&.started? && @http.address == uri.host && @http.port == uri.port

      reset_connection
      @http = Net::HTTP.new(uri.host, uri.port)
      @http.use_ssl = uri.scheme == "https"
      @http.open_timeout = [OPEN_TIMEOUT, remaining].min
      @http.keep_alive_timeout = 10
      @http.start
    end

    def reset_connection
      @http&.finish if @http&.started?
    rescue IOError
      nil
    ensure
      @http = nil
    end

    def encode(params)
      pairs = params.filter_map do |key, value|
        next if value.nil? || value == [] || value == ""

        [key.to_s, value.is_a?(Array) ? value.join(",") : value.to_s]
      end
      URI.encode_www_form(pairs)
    end

    def parse(response)
      body = response.body.to_s
      raise Error.new("The Onderwijs Vlaanderen API returned an empty response.", code: "INVALID_RESPONSE") if body.strip.empty?

      JSON.parse(body)
    rescue JSON::ParserError
      raise Error.new("The Onderwijs Vlaanderen API returned an invalid JSON response.", code: "INVALID_RESPONSE")
    end

    def check_status!(response)
      status = response.code.to_i
      return if status == 200

      case status
      when 400
        raise Error.new("The Onderwijs Vlaanderen API rejected the request: #{diagnosis(response)}", code: "INVALID_PARAMS")
      when 401, 403
        raise Error.new("The Onderwijs Vlaanderen API rejected the API key (HTTP #{status}). Check the key in the service settings.",
                        code: "UNAUTHORIZED")
      when 404
        raise Error.new("Not found in the Onderwijs Vlaanderen API.", code: "NOT_FOUND")
      when 429
        raise Error.new("Onderwijs Vlaanderen API rate limit reached (HTTP 429). Wait before retrying.", code: "RATE_LIMITED")
      else
        raise Error.new("The Onderwijs Vlaanderen API returned HTTP #{status}.", code: "HTTP_#{status}")
      end
    end

    # The two API families report errors differently:
    # instellingsgegevens: [{identificatie, diagnose, annotaties}] or {uitzonderingen: [...]};
    # onderwijsdoelen: {error_code, error_message}.
    def diagnosis(response)
      data = JSON.parse(response.body.to_s)
      items = data.is_a?(Array) ? data : Array(data["uitzonderingen"])
      messages = items.filter_map do |item|
        next unless item.is_a?(Hash) && item["diagnose"]

        value = Array(item["annotaties"]).find { |a| a["naam"] == "veldwaarde" }&.dig("waarde")
        value ? "#{item['diagnose']} (#{value})" : item["diagnose"]
      end
      messages << data["error_message"] if data.is_a?(Hash) && data["error_message"]
      messages.empty? ? "HTTP 400" : messages.first(5).join("; ")
    rescue JSON::ParserError
      "HTTP 400"
    end
  end
end
