require "date"
require_relative "../onderwijs/client"

module Tools
  class InvalidParams < StandardError; end

  # Shared parameter handling for tool handlers. Handlers return plain hashes;
  # errors become {error:, code:} responses with HTTP 200 per the Dok contract.
  class Base
    def self.call(params:, context:)
      tool = new(params, context)
      tool.send(:client) if requires_key?
      tool.call
    rescue InvalidParams => e
      { error: e.message, code: "INVALID_PARAMS" }
    rescue Onderwijs::Error => e
      { error: e.message, code: e.code }
    end

    # Tools answer from cached public data too, but the key contract stays the same.
    def self.requires_key?
      true
    end

    def initialize(params, context)
      raise InvalidParams, "params must be an object" unless params.nil? || params.is_a?(Hash)

      @params = params || {}
      @context = context.is_a?(Hash) ? context : {}
    end

    private

    attr_reader :params

    def client
      @client ||= Onderwijs::Client.from_context(@context)
    end

    def param(name)
      value = params[name.to_s]
      value.is_a?(String) ? value.strip.then { |v| v.empty? ? nil : v } : value
    end

    def required_param(name)
      param(name) || raise(InvalidParams, "#{name} is required")
    end

    def list_param(name)
      value = param(name)
      list = value.is_a?(Array) ? value : value.to_s.split(",")
      list.map { |item| item.to_s.strip }.reject(&:empty?)
    end

    def integer_param(name, default: nil, min: nil, max: nil)
      value = param(name)
      return default if value.nil?

      number = value.is_a?(Float) && value == value.floor ? value.to_i : Integer(value.to_s, 10, exception: false)
      raise InvalidParams, "#{name} must be an integer" if number.nil?
      raise InvalidParams, "#{name} must be at least #{min}" if min && number < min
      raise InvalidParams, "#{name} must be at most #{max}" if max && number > max

      number
    end

    def integer_list_param(name, max: 100)
      list = list_param(name)
      raise InvalidParams, "#{name} accepts at most #{max} values" if list.size > max

      list.map { |item| Integer(item, 10, exception: false) || raise(InvalidParams, "#{name} must contain numbers, got #{item.inspect}") }
    end

    def boolean_param(name)
      value = param(name)
      return nil if value.nil?
      return value if [true, false].include?(value)

      case value.to_s.downcase
      when "true", "1", "yes", "ja" then true
      when "false", "0", "no", "nee" then false
      else raise InvalidParams, "#{name} must be true or false"
      end
    end

    # Accepts YYYY-MM-DD or YYYYMMDD; returns YYYY-MM-DD.
    def date_param(name)
      value = param(name)
      return nil if value.nil?

      match = value.to_s.match(/\A(\d{4})-?(\d{2})-?(\d{2})\z/)
      raise InvalidParams, "#{name} must be a date like 2026-09-01" unless match

      Date.new(match[1].to_i, match[2].to_i, match[3].to_i).iso8601
    rescue Date::Error
      raise InvalidParams, "#{name} is not a valid date"
    end

    def enum_param(name, allowed, default: nil)
      value = param(name)
      return default if value.nil?
      return value.to_s if allowed.include?(value.to_s)

      raise InvalidParams, "#{name} must be one of: #{allowed.join(', ')}"
    end

    def enum_list_param(name, allowed)
      list = list_param(name)
      invalid = list - allowed
      raise InvalidParams, "#{name} contains invalid values #{invalid.join(', ')}; allowed: #{allowed.join(', ')}" if invalid.any?

      list
    end

    # The API pages by page number; tools expose limit/offset so agents can page
    # uniformly. offset must therefore be a multiple of limit.
    def paging(default_limit:, max_limit:)
      limit = integer_param("limit", default: default_limit, min: 1, max: max_limit)
      offset = integer_param("offset", default: 0, min: 0)
      raise InvalidParams, "offset must be a multiple of limit (use next_offset from the previous response)" unless (offset % limit).zero?

      { limit: limit, offset: offset, page: (offset / limit) + 1 }
    end

    # One page of a list endpoint. Empty results (404 on some APIs) and pages past
    # the end (400 "page" on instellingsgegevens) become an empty page with the real total.
    # Returns [items, total].
    def list_page(path, params, paging, items_key:, page_key: :page, size_key: :size)
      query = params.merge(page_key => paging[:page], size_key => paging[:limit])
      data = begin
        client.get(path, query, allow_not_found: true)
      rescue Onderwijs::Error => e
        raise unless e.code == "INVALID_PARAMS" && paging[:page] > 1 && e.message.include?("page")

        probe = client.get(path, params.merge(page_key => 1, size_key => 1), allow_not_found: true)
        return [[], probe.is_a?(Hash) ? probe.dig("meta", "total_elements").to_i : 0]
      end
      return [[], 0] unless data.is_a?(Hash)

      [Array(data[items_key]), data.dig("meta", "total_elements").to_i]
    end

    def page_info(paging, total, returned)
      next_offset = paging[:offset] + paging[:limit]
      {
        total: total,
        offset: paging[:offset],
        limit: paging[:limit],
        returned: returned,
        next_offset: returned.positive? && next_offset < total.to_i ? next_offset : nil
      }
    end
  end
end
