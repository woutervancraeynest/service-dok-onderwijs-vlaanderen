require_relative "base"
require_relative "../onderwijs/cache"
require_relative "../onderwijs/frameworks"
require_relative "../onderwijs/goal"

module Tools
  # Query building for the Onderwijsdoelen API. A framework (filters API code)
  # supplies the fixed parameters; user filters are validated against the
  # values the framework allows and mapped to their canonical spelling.
  module GoalQuery
    GOALS_PATH = "/onderwijsdoelen/onderwijsdoel".freeze
    FILTERS_PATH = "/onderwijsdoelen/filters".freeze
    SHORTCUTS = %w[leerjaar vakdiscipline vlaamse_sleutelcompetentie wetenschapsdomein studierichting stroom onderwijsdoel_type].freeze
    BULK_PAGE_SIZE = 1000
    MAX_BULK_GOALS = 3000

    private

    def framework_from_params(required:)
      if (level = param("level"))
        code = Onderwijs::Frameworks::MINIMUM_GOAL_LEVELS[level.to_s]
        raise InvalidParams, "level must be one of: #{Onderwijs::Frameworks::MINIMUM_GOAL_LEVELS.keys.join(', ')}" unless code

        return code
      end

      code = param("framework")&.to_s&.upcase
      raise InvalidParams, "framework or level is required (see list_goal_frameworks)" if code.nil? && required
      if code && !Onderwijs::Frameworks::LIST.key?(code)
        raise InvalidParams, "Unknown framework #{code}; use list_goal_frameworks for the codes"
      end

      code
    end

    def framework_definition(code)
      Onderwijs::Cache.fetch("filters:#{code}") do
        data = client.get("#{FILTERS_PATH}/#{code}", {}, allow_not_found: true)
        entry = Array(data && data["gegevens"]).first
        raise Onderwijs::Error.new("Framework #{code} has no filter definition", code: "NOT_FOUND") unless entry

        {
          "title" => entry["titel"],
          "info" => entry.dig("bijkomende_info", "bericht"),
          "fixed" => entry["vaste_filters"] || {},
          "filters" => Array(entry["filters"]).map do |f|
            { "parameter" => f["parameter"], "title" => f["titel"], "max" => f["maximum_selectie"],
              "values" => Array(f["waardes"]).map { |w| w["waarde"] }.compact }
          end
        }
      end
    end

    # Strings are one value (values can contain commas); use arrays for several values.
    def user_filters
      raw = param("filters") || {}
      raise InvalidParams, "filters must be an object, e.g. {\"vakdiscipline\": [\"Wiskunde\"]}" unless raw.is_a?(Hash)

      merged = raw.to_h { |k, v| [k.to_s, v] }
      SHORTCUTS.each { |key| merged[key] = param(key) unless param(key).nil? }
      merged.each_with_object({}) do |(key, value), result|
        values = Array(value).map { |v| v.to_s.strip }.reject(&:empty?)
        result[key] = values if values.any?
      end
    end

    def goal_query(framework_code)
      filters = user_filters
      query = {}

      if framework_code
        definition = framework_definition(framework_code)
        query.merge!(definition["fixed"])
        allowed = definition["filters"].to_h { |f| [f["parameter"], f] }
        filters.each do |key, values|
          query[key] = validated_values(framework_code, key, values, allowed).join(",")
        end
      else
        filters.each do |key, values|
          unless Onderwijs::Frameworks::GOAL_PARAMETERS.include?(key)
            raise InvalidParams, "Unknown filter #{key}; allowed: #{Onderwijs::Frameworks::GOAL_PARAMETERS.join(', ')}"
          end

          query[key] = values.join(",")
        end
      end

      query["zoek"] = param("query")
      query["geldig"] = enum_param("validity", Onderwijs::Frameworks::VALIDITY)
      query.compact
    end

    def validated_values(framework_code, key, values, allowed)
      filter = allowed[key]
      unless filter
        raise InvalidParams, "Filter #{key} is not available for #{framework_code}; available: #{allowed.keys.join(', ')}"
      end
      if filter["max"] && values.size > filter["max"]
        raise InvalidParams, "Filter #{key} accepts at most #{filter['max']} value(s)"
      end
      return values if filter["values"].empty?

      values.map do |value|
        filter["values"].find { |v| comparable(v) == comparable(value) } ||
          raise(InvalidParams, "#{key} #{value.inspect} is not valid for #{framework_code}. " \
                               "Allowed: #{filter['values'].first(60).join(' | ')}")
      end
    end

    def comparable(value)
      value.to_s.downcase.tr("\u2013\u2014\u2010\u2011", "-").gsub(/\s+/, " ").strip
    end

    def fetch_goal_page(query, page:, size:)
      data = client.get(GOALS_PATH, query.merge("paginanr" => page, "rijen_per_pagina" => size), allow_not_found: true)
      gegevens = data.is_a?(Hash) ? data["gegevens"] || {} : {}
      [Array(gegevens["member"]), gegevens["totalItems"].to_i]
    end

    def fetch_all_goals(query, max: MAX_BULK_GOALS)
      members, total = fetch_goal_page(query, page: 1, size: BULK_PAGE_SIZE)
      if total > max
        raise InvalidParams, "This selection contains #{total} goals (max #{max}). Narrow it down with filters " \
                             "(e.g. leerjaar, vakdiscipline, vlaamse_sleutelcompetentie)."
      end

      page = 1
      while members.size < total
        page += 1
        more, = fetch_goal_page(query, page: page, size: BULK_PAGE_SIZE)
        break if more.empty?

        members.concat(more)
      end
      members
    end
  end

  class ListGoalFrameworks < Base
    def call
      {
        minimum_goal_levels: Onderwijs::Frameworks::MINIMUM_GOAL_LEVELS.map do |level, code|
          { level: level, framework: code, title: Onderwijs::Frameworks::LIST[code] }
        end,
        frameworks: Onderwijs::Frameworks::LIST.map { |code, title| { framework: code, title: title } },
        hint: "Use a level with search_minimumdoelen for current goals, or a framework with search_goals. " \
              "get_goal_filters shows the filters and values a framework accepts."
      }
    end
  end

  class GetGoalFilters < Base
    include GoalQuery

    def call
      code = framework_from_params(required: true)
      definition = framework_definition(code)
      {
        framework: code,
        title: definition["title"],
        info: definition["info"],
        fixed_parameters: definition["fixed"],
        filters: definition["filters"].map do |f|
          { parameter: f["parameter"], title: f["title"], max_values: f["max"], values: f["values"] }.compact
        end
      }.compact
    end
  end

  class SearchGoals < Base
    include GoalQuery

    def call
      detail = enum_param("detail", %w[compact full], default: "compact")
      code = framework_from_params(required: false)
      query = goal_query(code)
      if code.nil? && query.keys == []
        raise InvalidParams, "Give a framework, level, filters or query to select goals"
      end

      codes = list_param("codes")
      return by_codes(query, codes, detail, code) if codes.any?

      paging = paging(default_limit: 25, max_limit: 100)
      members, total = fetch_goal_page(query, page: paging[:page], size: paging[:limit])
      goals = members.map { |m| Onderwijs::Goal.normalize(m, detail: detail) }

      { framework: code }.compact.merge(page_info(paging, total, goals.size)).merge(goals: goals)
    end

    private

    def by_codes(query, codes, detail, code)
      raise InvalidParams, "codes accepts at most 100 codes" if codes.size > 100

      goals = fetch_all_goals(query).select { |m| codes.include?(m["code"].to_s) }
      found = goals.map { |m| m["code"].to_s }.uniq
      {
        framework: code,
        goals: goals.first(200).map { |m| Onderwijs::Goal.normalize(m, detail: detail) },
        not_found: codes - found,
        note: ("Goal codes are only unique within one goal set; add filters such as leerjaar or vakdiscipline." if goals.size > found.size)
      }.compact
    end
  end

  # Same as SearchGoals but restricted to the current minimum goals per level.
  class SearchMinimumdoelen < SearchGoals
    def call
      raise InvalidParams, "level is required: #{Onderwijs::Frameworks::MINIMUM_GOAL_LEVELS.keys.join(', ')}" unless param("level")

      super
    end
  end

  # Heading tree of all goals in a selection, grouped per goal set.
  class GetGoalSetOutline < Base
    include GoalQuery

    TEXT_MODES = %w[none short full].freeze
    SHORT_LENGTH = 120
    AUTO_NONE_THRESHOLD = 300

    def call
      code = framework_from_params(required: true)
      query = goal_query(code)
      text_mode = enum_param("text", TEXT_MODES)
      members = fetch_all_goals(query)
      note = nil
      if text_mode.nil?
        text_mode = members.size > AUTO_NONE_THRESHOLD ? "none" : "short"
        note = "#{members.size} goals: texts omitted. Narrow the selection or pass text=short." if text_mode == "none"
      end

      sets = members.group_by { |m| m.dig("onderwijsdoelenset", "onderwijsdoelenset_id") }.map do |_, goals|
        build_set(goals, text_mode)
      end

      { framework: code, total_goals: members.size, sets: sets, note: note }.compact
    end

    private

    def build_set(goals, text_mode)
      set = goals.first["onderwijsdoelenset"] || {}
      root = { children: [], goals: [] }
      goals.each do |goal|
        node = Array(Onderwijs::Goal.titles(goal)).reduce(root) do |parent, title|
          parent[:children].find { |c| c[:title] == title } ||
            { title: title, children: [], goals: [] }.tap { |c| parent[:children] << c }
        end
        node[:goals] << goal_entry(goal, text_mode)
      end
      pruned = prune(root)

      {
        set_id: set["onderwijsdoelenset_id"],
        set: set["onderwijsdoelenset"]&.squeeze(" "),
        subject: Onderwijs::Goal.subject(set),
        structure: Onderwijs::Goal.structure_label(set["onderwijsstructuur"]),
        type: goals.first["onderwijsdoel_type"],
        version: set["versie"],
        starting_points_id: Onderwijs::Goal.id_from_url(set["uitgangspunten"]),
        goal_count: goals.size,
        outline: pruned[:children],
        goals: pruned[:goals]
      }.reject { |_, v| v.nil? || v == [] }
    end

    def goal_entry(goal, text_mode)
      return goal["code"] if text_mode == "none"

      max = text_mode == "short" ? SHORT_LENGTH : nil
      { code: goal["code"], id: goal["@id"], text: Onderwijs::HtmlText.convert(goal["omschrijving"], max_length: max) }
    end

    def prune(node)
      result = {}
      result[:title] = node[:title] if node[:title]
      result[:goals] = node[:goals] if node[:goals].any?
      result[:children] = node[:children].map { |c| prune(c) } if node[:children].any?
      result
    end
  end

  class GetGoalStartingPoints < Base
    MAX_LENGTH = 20_000

    def call
      id = integer_param("id", min: 1) || raise(InvalidParams, "id is required (starting_points_id from a goal or outline)")
      data = client.get("/onderwijsdoelen/uitgangspunten/#{id}", {}, allow_not_found: true)
      members = Array(data.is_a?(Hash) ? data.dig("gegevens", "member") : nil)
      return { error: "Starting points #{id} were not found", code: "NOT_FOUND" } if members.empty?

      budget = MAX_LENGTH
      sections = members.map do |m|
        text = Onderwijs::HtmlText.convert(m["inhoud"], max_length: [budget, 200].max).to_s
        budget -= text.length
        { type: m["type"], text: text }
      end
      { id: id, sections: sections }
    end
  end
end
