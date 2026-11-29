require_relative "base"
require_relative "../onderwijs/offer"

module Tools
  module OfferParams
    private

    def level_param(allowed = Onderwijs::Offer::LEVELS)
      enum_param("level", allowed) || raise(InvalidParams, "level is required: #{allowed.join(', ')}")
    end

    def school_year_param(name = "school_year")
      integer_param(name, min: 2000, max: 2100)
    end

    def school_years_param(name = "school_years")
      years = integer_list_param(name, max: 15)
      raise InvalidParams, "#{name} must be years like 2025 (= school year 2025-2026)" if years.any? { |y| y < 2000 || y > 2100 }

      years
    end

    def latest_enrolment_year(level)
      Onderwijs::Cache.fetch("enrolment_years:#{level}", ttl: 6 * 60 * 60) do
        data = client.get("#{Onderwijs::Offer::ENROLMENT_PATHS.fetch(level)}/schooljaar", { size: 100 }, allow_not_found: true) || {}
        Array(data["content"]).map { |r| r["schooljaar"].to_i }.max ||
          raise(Onderwijs::Error.new("No enrolment years available", code: "INVALID_RESPONSE"))
      end
    end

    def compact_record(record)
      record.each_with_object({}) do |(key, value), result|
        next if value.nil? || value == []

        result[key] = value.is_a?(Hash) && value.key?("omschrijving") ? value["omschrijving"] : value
      end
    end
  end

  class SearchClassGroups < Base
    include OfferParams

    # Filters per level as supported by the Onderwijsaanbod APIs.
    LEVEL_FIELDS = {
      "bao" => %w[hoofdstructuur niveau type_buitengewoon],
      "so" => %w[hoofdstructuur leerjaar graad onderwijsvorm finaliteit domein studierichting studiegebied leerweg
                 soortleerjaar stem_categorie fase_buso opleidingsvorm_buso],
      "dko" => %w[leerjaar graad domein optie sectie studierichting traject]
    }.freeze
    BOOLEAN_FIELDS = {
      "bao" => %w[buitengewoon ingericht],
      "so" => %w[buitengewoon ingericht duaal gemoderniseerd modulair niche],
      "dko" => %w[ingericht]
    }.freeze
    ALL_FIELDS = (LEVEL_FIELDS.values.flatten + BOOLEAN_FIELDS.values.flatten + %w[subject_codes]).uniq.freeze

    def call
      level = level_param(Onderwijs::Offer::CLASS_GROUP_LEVELS)
      detail = enum_param("detail", %w[compact full], default: "compact")
      paging = paging(default_limit: 25, max_limit: 100)
      records, total = list_page("#{Onderwijs::Offer::OFFER_PATHS[level]}/administratievegroep", filters(level), paging,
                                 items_key: "content")
      groups = records.map { |r| Onderwijs::Offer.class_group(r, detail: detail) }

      page_info(paging, total, groups.size).merge(level: level, class_groups: groups)
    end

    private

    def filters(level)
      allowed = LEVEL_FIELDS[level] + BOOLEAN_FIELDS[level] + (level == "dko" ? %w[subject_codes] : [])
      unsupported = ALL_FIELDS.reject { |f| param(f).nil? } - allowed
      raise InvalidParams, "Not available for level #{level}: #{unsupported.join(', ')}" if unsupported.any?

      result = {
        zoek_administratievegroep_omschrijving: param("query"),
        filter_instelling_nummer: integer_list_param("institution_numbers"),
        filter_instellingslocatie_vestigingsnummer: integer_list_param("location_numbers"),
        filter_schooljaar: school_year_param,
        zoek_administratievegroep_gewijzigd_sinds: date_param("changed_since"),
        zoek_inclusief_toekomst: boolean_param("include_future")
      }
      result[:filter_vak_code] = list_param("subject_codes") if level == "dko"
      LEVEL_FIELDS[level].each { |f| result[:"filter_administratievegroep_#{f}"] = list_param(f) }
      BOOLEAN_FIELDS[level].each { |f| result[:"filter_administratievegroep_#{f}"] = boolean_param(f) }
      result
    end
  end

  class ListSchoolOffer < Base
    include OfferParams

    def call
      level = level_param
      code_param = level == "vwo" ? "programme_codes" : "class_group_codes"
      numbers = integer_list_param("institution_numbers")
      codes = list_param(code_param)
      raise InvalidParams, "institution_numbers or #{code_param} is required" if numbers.empty? && codes.empty?

      year = school_year_param
      paging = paging(default_limit: 50, max_limit: 200)
      path, params = request(level, numbers, codes, year)
      records, total = list_page(path, params, paging, items_key: "content")
      catalog = level == "vwo" || records.empty? ? {} : Onderwijs::Offer.catalog_lookup(client, level, year)
      offer = records.map { |r| normalize(r, catalog) }

      page_info(paging, total, offer.size).merge(level: level, offer: offer)
    end

    private

    def request(level, numbers, codes, year)
      common = {
        filter_instelling_nummer: numbers,
        filter_instellingslocatie_vestigingsnummer: integer_list_param("location_numbers"),
        filter_schooljaar: year,
        zoek_gewijzigd_sinds: date_param("changed_since")
      }
      base = Onderwijs::Offer::OFFER_PATHS[level]
      if level == "vwo"
        ["#{base}/ingerichteopleidingsvariant", common.merge(filter_opleiding_code: codes)]
      else
        ["#{base}/ingerichteadministratievegroep", common.merge(filter_administratievegroep_code: codes)]
      end
    end

    def normalize(r, catalog)
      entry = catalog[r["administratievegroep_code"]] || {}
      {
        institution_number: r["instelling_nummer"],
        institution_name: r["instelling_naam"],
        location_number: r["instellingslocatie_vestigingsnummer"],
        area: r["instellingslocatie_gebied"],
        code: r["administratievegroep_code"] || r["opleidingsvariant_code"],
        name: r["administratievegroep_omschrijving"] || r["opleidingsvariant_omschrijving"],
        programme_code: r["opleiding_code"],
        programme: r["opleiding_omschrijving"],
        graad: entry[:graad],
        leerjaar: entry[:leerjaar],
        onderwijsvorm: entry[:onderwijsvorm],
        finaliteit: entry[:finaliteit],
        studierichting: entry[:studierichting],
        special_needs_type: Onderwijs::Offer.description(r["type_buitengewoon"]),
        school_year: r["schooljaar"],
        start_date: r["begindatum"],
        end_date: r["einddatum"],
        funded: r["financierbaar"],
        accepts_enrolments: r["inschrijvingen"],
        dual: r["duaal"],
        last_changed: r["datum_laatste_wijziging"]
      }.compact
    end
  end

  class SearchAdultEducationOffer < Base
    include OfferParams

    KINDS = %w[opleiding opleidingsvariant module modulevariant].freeze

    def call
      kind = enum_param("kind", KINDS, default: "opleiding")
      base = "#{Onderwijs::Offer::OFFER_PATHS['vwo']}/#{kind}"
      if (code = param("code"))
        raise InvalidParams, "code must be a number" unless code.to_s.match?(/\A\d+\z/)

        record = client.get("#{base}/#{code}", {}, allow_not_found: true)
        return { error: "#{kind} #{code} was not found", code: "NOT_FOUND" } unless record.is_a?(Hash) && record.any?

        return { kind: kind, item: compact_record(record) }
      end

      paging = paging(default_limit: 25, max_limit: 100)
      records, total = list_page(base, filters(kind), paging, items_key: "content")
      items = records.map { |r| compact_record(r) }
      page_info(paging, total, items.size).merge(kind: kind, items: items)
    end

    private

    def filters(kind)
      subject = kind.start_with?("module") ? "module" : "opleiding"
      if kind == "opleiding" && param("programme_codes")
        raise InvalidParams, "programme_codes is not available for kind=opleiding; use code"
      end
      raise InvalidParams, "module_codes is not available for kind=module; use code" if kind == "module" && param("module_codes")
      if subject == "module" && (param("programme_types") || param("study_areas"))
        raise InvalidParams, "programme_types and study_areas are only available for opleidingen"
      end

      query_key = kind == "opleidingsvariant" ? :zoek_opleidingsvariant_omschrijving : :"zoek_#{subject}_omschrijving"
      {
        query_key => param("query"),
        "zoek_#{kind}_gewijzigd_sinds": date_param("changed_since"),
        "filter_#{kind}_ingericht": boolean_param("organised"),
        filter_instelling_nummer: integer_list_param("institution_numbers"),
        filter_instellingslocatie_vestigingsnummer: integer_list_param("location_numbers"),
        filter_opleiding_code: list_param("programme_codes"),
        filter_module_code: list_param("module_codes"),
        filter_opleiding_type: enum_list_param("programme_types", %w[BE SVWO EX]),
        filter_opleiding_opleidingsgebied: list_param("study_areas"),
        filter_schooljaar: school_year_param,
        zoek_instelling_naam: param("institution_name"),
        zoek_inclusief_toekomst: boolean_param("include_future")
      }
    end
  end

  class GetEnrolmentCounts < Base
    include OfferParams

    ROW_FILTERS = %w[location_numbers class_group_codes programme_codes special_needs_types].freeze

    def call
      level = level_param
      per = enum_param("per", %w[class_group institution], default: "class_group")
      paging = paging(default_limit: 50, max_limit: 200)
      filters = filters(level, per)
      path = "#{Onderwijs::Offer::ENROLMENT_PATHS[level]}/#{per == 'institution' ? 'inschrijvingsaantalperinstelling' : 'inschrijvingsaantal'}"
      records, total = list_page(path, filters, paging, items_key: "content")
      catalog = if per == "class_group" && %w[bao so dko].include?(level) && records.any?
                  Onderwijs::Offer.catalog_lookup(client, level, records.map { |r| r["schooljaar"].to_i }.max)
                end
      rows = records.map { |r| normalize(level, r, catalog) }

      page_info(paging, total, rows.size).merge(
        level: level,
        note: "School year 2025 = 2025-2026; pupils counted on 1 February. Without school_years only the latest year is returned.",
        counts: rows
      )
    end

    private

    def filters(level, per)
      result = { filter_instelling_nummer: integer_list_param("institution_numbers"), filter_schooljaar: school_years_param }
      if per == "institution"
        used = ROW_FILTERS.reject { |f| param(f).nil? }
        raise InvalidParams, "Not available with per=institution: #{used.join(', ')}" if used.any?

        return result
      end

      raise InvalidParams, "programme_codes is only for level vwo" if level != "vwo" && param("programme_codes")
      raise InvalidParams, "class_group_codes is not available for level vwo; use programme_codes" if level == "vwo" && param("class_group_codes")
      raise InvalidParams, "special_needs_types is only for level so" if level != "so" && param("special_needs_types")

      result[:filter_instellingslocatie_vestigingsnummer] = integer_list_param("location_numbers")
      result[:filter_opleiding_code] = list_param("programme_codes")
      result[:filter_administratievegroep_code] = list_param("class_group_codes")
      result[:filter_type_buitengewoon] = list_param("special_needs_types")
      result
    end

    def normalize(level, r, catalog)
      pupils = r["aantal_inschrijvingen"]
      code = r["administratievegroep_code"]
      grade = catalog && Onderwijs::Offer.grade_for(level, catalog[code], r["administratievegroep_omschrijving"]).last
      {
        school_year: r["schooljaar"],
        institution_number: r["instelling_nummer"],
        institution_name: r["instelling_naam"],
        location_number: r["instellingslocatie_vestigingsnummer"],
        postcode: r["instellingslocatie_postcode"] || r["instelling_postcode"],
        municipality: r["instellingslocatie_gemeente"] || r["instelling_gemeente"],
        area: r["instellingslocatie_gebied"],
        code: code || r["opleiding_code"],
        name: r["administratievegroep_omschrijving"] || r["opleiding_omschrijving"],
        grade: grade,
        special_needs_type: Onderwijs::Offer.description(r["type_buitengewoon"]),
        pupils: Onderwijs::Offer.count(pupils),
        male: pupils.is_a?(Hash) ? pupils["man"]&.to_i : nil,
        female: pupils.is_a?(Hash) ? pupils["vrouw"]&.to_i : nil
      }.compact
    end
  end

  # Pupils per grade (and per study programme in SO) for a set of schools, one level at a time.
  module PupilAggregation
    MAX_ROWS = 20_000
    MAX_PROGRAMMES = 150

    private

    def pupils_by_grade(numbers, level, year:, compare:, programmes:, per_location:)
      years = compare ? [year, year - 1] : [year]
      rows = Onderwijs::Offer.fetch_all(client, "#{Onderwijs::Offer::ENROLMENT_PATHS[level]}/inschrijvingsaantal",
                                        { filter_instelling_nummer: numbers, filter_schooljaar: years }, max: MAX_ROWS)
      return [] if rows.empty?

      catalog = Onderwijs::Offer.catalog_lookup(client, level, year)
      rows.group_by { |r| [r["instelling_nummer"], per_location ? r["instellingslocatie_vestigingsnummer"] : nil] }
          .sort_by { |(number, location), _| [numbers.index(number) || numbers.size, location.to_i] }
          .map { |_, school_rows| summarize(level, school_rows, catalog, year, compare, programmes, per_location) }
    end

    def summarize(level, rows, catalog, year, compare, programmes, per_location)
      first = rows.first
      grades = Hash.new { |h, k| h[k] = { pupils: 0, previous: 0 } }
      programme_rows = Hash.new { |h, k| h[k] = { pupils: 0, previous: 0 } }

      rows.each do |r|
        entry = catalog[r["administratievegroep_code"]]
        sort_key, label = Onderwijs::Offer.grade_for(level, entry, r["administratievegroep_omschrijving"])
        field = r["schooljaar"] == year ? :pupils : :previous
        count = Onderwijs::Offer.count(r["aantal_inschrijvingen"])
        grades[[sort_key, label]][field] += count
        next unless programmes && level == "so"

        programme = if entry
                      [entry[:graad], entry[:leerjaar], entry[:onderwijsvorm], entry[:studierichting] || entry[:name]]
                    else
                      [nil, nil, nil, r["administratievegroep_omschrijving"]]
                    end
        programme_rows[[sort_key, programme]][field] += count
      end

      result = {
        institution_number: first["instelling_nummer"],
        institution_name: first["instelling_naam"],
        location_number: (first["instellingslocatie_vestigingsnummer"] if per_location),
        level: level.upcase,
        school_year: "#{year}-#{year + 1}",
        total: sum(rows, year),
        previous_total: (sum(rows, year - 1) if compare),
        by_grade: grades.sort_by { |(sort_key, _), _| sort_key.map(&:to_s) }.map do |(_, label), counts|
          grade_row({ grade: label }, counts, compare)
        end
      }
      add_programmes(result, programme_rows, compare) if programmes && level == "so"
      result.compact
    end

    def add_programmes(result, programme_rows, compare)
      list = programme_rows.sort_by { |(sort_key, programme), _| [sort_key.map(&:to_s), programme.map(&:to_s)] }.map do |(_, programme), counts|
        graad, leerjaar, vorm, richting = programme
        grade_row({ graad: graad, leerjaar: leerjaar&.to_i, onderwijsvorm: vorm, studierichting: richting }.compact, counts, compare)
      end
      result[:by_programme] = list.first(MAX_PROGRAMMES)
      result[:by_programme_truncated] = true if list.size > MAX_PROGRAMMES
    end

    def grade_row(base, counts, compare)
      row = base.merge(pupils: counts[:pupils])
      return row unless compare

      row.merge(previous: counts[:previous], change: counts[:pupils] - counts[:previous])
    end

    def sum(rows, year)
      rows.select { |r| r["schooljaar"] == year }.sum { |r| Onderwijs::Offer.count(r["aantal_inschrijvingen"]) }
    end
  end

  class SchoolPupilsByGrade < Base
    include OfferParams
    include PupilAggregation

    MAX_SCHOOLS = 25

    def call
      numbers = integer_list_param("institution_numbers", max: MAX_SCHOOLS)
      raise InvalidParams, "institution_numbers is required (1-#{MAX_SCHOOLS} instellingsnummers)" if numbers.empty?

      levels = enum_list_param("levels", %w[bao so dko]).then { |l| l.empty? ? %w[bao so] : l }
      requested_year = school_year_param
      compare = boolean_param("compare_previous") != false
      programmes = boolean_param("by_programme") != false
      per_location = boolean_param("per_location") == true

      years = levels.to_h { |level| [level, latest_enrolment_year(level)] }
      if requested_year && years.values.all? { |latest| requested_year > latest }
        raise InvalidParams, "No enrolment counts for #{requested_year}-#{requested_year + 1} yet; " \
                             "latest available: #{years.map { |l, y| "#{l} #{y}-#{y + 1}" }.join(', ')}"
      end

      schools = levels.flat_map do |level|
        year = requested_year || years[level]
        next [] if year > years[level]

        pupils_by_grade(numbers, level, year: year, compare: compare, programmes: programmes, per_location: per_location)
      end
      schools.sort_by! { |s| [numbers.index(s[:institution_number]) || numbers.size, s[:location_number].to_i] }
      missing = numbers - schools.map { |s| s[:institution_number] }

      {
        counted_on: "1 February of the school year (e.g. 2026-02-01 for 2025-2026)",
        schools: schools,
        no_data: missing,
        note: ("No enrolment counts for #{missing.join(', ')} in #{levels.join('/')}: not a school of these levels, " \
               "closed, or a BaO methodeschool without published class groups." if missing.any?)
      }.compact
    end
  end

  class ListSchoolYears < Base
    include OfferParams

    def call
      level = level_param
      offer = Onderwijs::Offer::OFFER_PATHS[level]
      enrolment = client.get("#{Onderwijs::Offer::ENROLMENT_PATHS[level]}/schooljaar", { size: 100 }, allow_not_found: true) || {}
      {
        level: level,
        enrolment_years: Array(enrolment["content"]).map { |r| r["schooljaar"] }.sort,
        offer_default_school_year: client.get("#{offer}/standaardschooljaar")["schooljaar"],
        offer_max_school_year: client.get("#{offer}/maxschooljaar")["schooljaar"],
        note: "A school year is written as its start year: 2025 = 2025-2026. Enrolments are counted on 1 February."
      }
    end
  end
end
