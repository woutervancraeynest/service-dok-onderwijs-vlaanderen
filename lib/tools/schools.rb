require_relative "base"
require_relative "../onderwijs/school"
require_relative "../onderwijs/cache"
require_relative "offer"

module Tools
  # Filters shared by search_schools and export_schools (Instelling API v2).
  module SchoolFilters
    LEVELS = %w[BAO SO DKO VWO HO CLB INTERNAAT SB ANDERE].freeze
    NETWORKS = %w[1 2 3 4].freeze
    # Umbrella organisations (instellingstype 700 "Koepel"). Their short names in the
    # register (e.g. "Kat.Ond.Vla.") are hard to find by name search.
    UMBRELLAS = {
      "katholiek" => 61_581, "go" => 111_311, "ovsg" => 61_705, "pov" => 61_549, "oko" => 146_721,
      "steiner" => 117_986, "fopem" => 117_978, "ipco" => 117_697, "voop" => 117_689
    }.freeze

    private

    def school_filters
      municipality = param("municipality")
      merged = boolean_param("include_merged_municipalities")
      merged = true if merged.nil? && municipality
      umbrellas = enum_list_param("umbrellas", UMBRELLAS.keys).map { |name| UMBRELLAS[name] }

      {
        zoek_instelling_naam: param("name"),
        zoek_instelling_gemeente: municipality,
        zoek_instelling_provincie: param("province"),
        zoek_instelling_straatnaam: param("street"),
        zoek_inclusief_fusiegemeente: merged,
        filter_instelling_postcode: list_param("postcodes"),
        filter_instelling_niveau: enum_list_param("levels", LEVELS),
        filter_instelling_net: enum_list_param("networks", NETWORKS),
        filter_instelling_type: list_param("types"),
        filter_instelling_hoofdstructuur: list_param("main_structures"),
        filter_instelling_koepel: (integer_list_param("umbrella_numbers") + umbrellas).uniq,
        filter_instelling_bestuur: integer_list_param("board_numbers"),
        filter_instelling_scholengemeenschap: integer_list_param("school_community_numbers"),
        filter_instelling_buitengewoon: boolean_param("special_needs"),
        zoek_instelling_gewijzigd_sinds: date_param("changed_since"),
        zoek_inclusief_toekomst: boolean_param("include_future"),
        filter_situatiedatum: date_param("situation_date")
      }
    end
  end

  class SearchSchools < Base
    include SchoolFilters

    def call
      detail = enum_param("detail", Onderwijs::School::DETAILS, default: "compact")
      paging = paging(default_limit: 20, max_limit: 100)
      records, total = list_page(Onderwijs::School::INSTELLING_PATH, school_filters, paging, items_key: "content")
      schools = records.map { |r| Onderwijs::School.institution(r, detail: detail) }

      page_info(paging, total, schools.size).merge(schools: schools)
    end
  end

  # Flat column/row export for syncing to other systems; bigger pages, fixed columns.
  class ExportSchools < Base
    include SchoolFilters

    def call
      paging = paging(default_limit: 100, max_limit: 250)
      records, total = list_page(Onderwijs::School::INSTELLING_PATH, school_filters, paging, items_key: "content")
      rows = records.map { |r| Onderwijs::School.export_row(r) }

      page_info(paging, total, rows.size).merge(
        columns: Onderwijs::School::EXPORT_COLUMNS,
        rows: rows,
        hint: "Repeat with offset=next_offset until next_offset is null. For incremental syncs pass changed_since " \
              "(the date of the previous sync). Ended institutions are not listed; check them with get_school."
      )
    end
  end

  class GetSchool < Base
    include OfferParams
    include PupilAggregation

    INCLUDES = %w[locations pupils offer].freeze
    MAX_OFFER = 200
    MAX_LOCATIONS = 100

    def call
      number = integer_param("number", min: 1) || raise(InvalidParams, "number is required")
      includes = enum_list_param("include", self.class::INCLUDES)
      situation_date = date_param("situation_date")

      record = client.get("#{Onderwijs::School::INSTELLING_PATH}/#{number}", { filter_situatiedatum: situation_date },
                          allow_not_found: true)
      return { error: "Institution #{number} was not found", code: "NOT_FOUND" } unless record.is_a?(Hash) && record["instelling_nummer"]

      result = { school: Onderwijs::School.institution(record, detail: "full") }
      add_locations(result, number, situation_date) if includes.include?("locations")
      add_pupils_and_offer(result, record, includes)
      result
    end

    private

    def add_locations(result, number, situation_date)
      data = client.get(Onderwijs::School::LOCATIE_PATH,
                        { filter_instelling_nummer: number, filter_situatiedatum: situation_date, size: MAX_LOCATIONS },
                        allow_not_found: true) || {}
      result[:locations] = Array(data["content"]).map { |r| Onderwijs::School.location(r) }
      result[:locations_truncated] = true if data.dig("meta", "total_elements").to_i > MAX_LOCATIONS
    end

    def add_pupils_and_offer(result, record, includes)
      return if (includes & %w[pupils offer]).empty?

      level = Onderwijs::Offer::INSTITUTION_LEVELS[record.dig("instelling_niveau", "code")]
      unless level
        result[:note] = "Pupils and offer exist only for BAO, SO, DKO and VWO institutions."
        return
      end

      number = record["instelling_nummer"]
      result[:pupils] = pupils(number, level) if includes.include?("pupils")
      add_offer(result, number, level) if includes.include?("offer")
    end

    def pupils(number, level)
      year = latest_enrolment_year(level)
      if %w[bao so dko].include?(level)
        summary = pupils_by_grade([number], level, year: year, compare: true, programmes: false, per_location: false).first
        return summary ? summary.slice(:total, :previous_total, :by_grade).merge(school_year: "#{year}-#{year + 1}") : nil
      end

      data = client.get("#{Onderwijs::Offer::ENROLMENT_PATHS[level]}/inschrijvingsaantalperinstelling",
                        { filter_instelling_nummer: number, filter_schooljaar: [year], size: 10 }, allow_not_found: true) || {}
      row = Array(data["content"]).first
      row && { school_year: "#{row['schooljaar']}-#{row['schooljaar'].to_i + 1}", total: Onderwijs::Offer.count(row["aantal_inschrijvingen"]) }
    end

    def add_offer(result, number, level)
      base = Onderwijs::Offer::OFFER_PATHS[level]
      path = level == "vwo" ? "#{base}/ingerichteopleidingsvariant" : "#{base}/ingerichteadministratievegroep"
      data = client.get(path, { filter_instelling_nummer: number, size: MAX_OFFER }, allow_not_found: true) || {}
      result[:offer] = Array(data["content"]).map do |r|
        {
          location_number: r["instellingslocatie_vestigingsnummer"],
          code: r["administratievegroep_code"] || r["opleidingsvariant_code"],
          name: r["administratievegroep_omschrijving"] || r["opleidingsvariant_omschrijving"],
          school_year: r["schooljaar"]
        }.compact
      end
      result[:offer_truncated] = true if data.dig("meta", "total_elements").to_i > MAX_OFFER
    end
  end

  class SearchSchoolLocations < Base
    KINDS = %w[VESTIGING VESTIGING_VWO LESPLAATS].freeze

    def call
      detail = enum_param("detail", %w[compact full], default: "compact")
      paging = paging(default_limit: 20, max_limit: 100)
      records, total = list_page(Onderwijs::School::LOCATIE_PATH, filters, paging, items_key: "content")
      locations = records.map { |r| Onderwijs::School.location(r, detail: detail) }

      page_info(paging, total, locations.size).merge(locations: locations)
    end

    private

    def filters
      municipality = param("municipality")
      merged = boolean_param("include_merged_municipalities")
      merged = true if merged.nil? && municipality
      {
        filter_instelling_nummer: integer_list_param("institution_numbers"),
        filter_instelling_niveau: enum_list_param("levels", SchoolFilters::LEVELS),
        zoek_instelling_naam: param("name"),
        zoek_instellingslocatie_gemeente: municipality,
        zoek_instellingslocatie_provincie: param("province"),
        zoek_instellingslocatie_straatnaam: param("street"),
        zoek_inclusief_fusiegemeente: merged,
        filter_instellingslocatie_postcode: list_param("postcodes"),
        filter_instellingslocatie_soort: enum_list_param("kinds", KINDS),
        filter_instellingslocatie_hoofdstructuur: list_param("main_structures"),
        filter_administratievegroep_code: list_param("class_group_codes"),
        zoek_instellingslocatie_gewijzigd_sinds: date_param("changed_since"),
        zoek_inclusief_toekomst: boolean_param("include_future"),
        filter_situatiedatum: date_param("situation_date")
      }
    end
  end

  class GetSchoolLocation < Base
    def call
      number = integer_param("institution_number", min: 1) || raise(InvalidParams, "institution_number is required")
      location = integer_param("location_number", min: 0) || raise(InvalidParams, "location_number is required")
      code = param("teaching_place_code")&.to_s
      raise InvalidParams, "teaching_place_code may only contain letters, digits, - and _" if code && !code.match?(/\A[\w-]+\z/)

      path = [Onderwijs::School::LOCATIE_PATH, number, location, code].compact.join("/")
      record = client.get(path, { filter_situatiedatum: date_param("situation_date") }, allow_not_found: true)
      unless record.is_a?(Hash) && record["instelling_nummer"]
        return { error: "Location #{number}/#{location}#{"/#{code}" if code} was not found", code: "NOT_FOUND" }
      end

      { location: Onderwijs::School.location(record, detail: "full") }
    end
  end

  class ListCodes < Base
    LISTS = %w[
      net instelling_niveau instellingstype instellingslocatie_soort lesplaatstype levensbeschouwing pedagogische_methode
      soort_bestuur status_erkenning taalstelsel onderwijstaal structuur_niveau hoofdstructuur
      leerjaar leerweg graad_so onderwijsvorm_so stelsel_so studiegebied_so studierichting_so soort_leerjaar_so
      soort_programma type_buitengewoon fase_buso opleidingsvorm_buso
      domein_dko graad_dko optie_dko sectie_dko studierichting_dko traject_dko
      moduletype_vwo opleidingsgebied_vwo opleidingstype_vwo studiebewijs_vwo variant_vwo
    ].freeze
    PATH = "/instellingsgegevens/codelijst/v1/codelijst".freeze

    def call
      list = enum_param("list", LISTS) || raise(InvalidParams, "list is required; one of: #{LISTS.join(', ')}")
      query = param("query")&.to_s&.downcase
      codes = Onderwijs::Cache.fetch("codelijst:#{list}") { Array(client.get("#{PATH}/#{list}")).freeze }
      codes = codes.select { |c| "#{c['code']} #{c['omschrijving']}".downcase.include?(query) } if query

      { list: list, total: codes.size, codes: codes.map { |c| { code: c["code"], description: c["omschrijving"] } } }
    end
  end
end
