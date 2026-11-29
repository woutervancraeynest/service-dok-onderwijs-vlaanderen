require_relative "cache"

module Onderwijs
  # Onderwijsaanbod (class group catalogues and offer per school) and
  # Inschrijvingsaantal (enrolments) of the instellingsgegevens family.
  module Offer
    LEVELS = %w[bao so dko vwo].freeze
    CLASS_GROUP_LEVELS = %w[bao so dko].freeze
    OFFER_PATHS = {
      "bao" => "/instellingsgegevens/onderwijsaanbod_bao/v2",
      "so" => "/instellingsgegevens/onderwijsaanbod_so/v2",
      "dko" => "/instellingsgegevens/onderwijsaanbod_dko/v2",
      "vwo" => "/instellingsgegevens/onderwijsaanbod_vwo/v1"
    }.freeze
    ENROLMENT_PATHS = {
      "bao" => "/instellingsgegevens/inschrijvingsaantal_bao/v1",
      "so" => "/instellingsgegevens/inschrijvingsaantal_so/v1",
      "dko" => "/instellingsgegevens/inschrijvingsaantal_dko/v1",
      "vwo" => "/instellingsgegevens/inschrijvingsaantal_vwo/v1"
    }.freeze
    INSTITUTION_LEVELS = { "BAO" => "bao", "SO" => "so", "DKO" => "dko", "VWO" => "vwo" }.freeze
    CATALOG_PAGE_SIZE = 1000
    BULK_PAGE_SIZE = 2000

    CLASS_GROUP_FIELDS = %w[hoofdstructuur niveau graad leerjaar onderwijsvorm finaliteit domein studierichting studiegebied
                            leerweg soortleerjaar soort_programma stem_categorie fase_buso opleidingsvorm_buso type_buitengewoon
                            optie sectie traject].freeze
    CLASS_GROUP_FLAGS = %w[buitengewoon duaal gemoderniseerd modulair niche ingericht].freeze

    module_function

    def class_group(record, detail: "compact")
      r = record
      result = {
        code: r["administratievegroep_code"],
        name: r["administratievegroep_omschrijving"],
        short_name: r["administratievegroep_korte_omschrijving"]
      }
      CLASS_GROUP_FIELDS.each { |f| result[f.to_sym] = description(r["administratievegroep_#{f}"]) }
      CLASS_GROUP_FLAGS.each { |f| result[f.to_sym] = r["administratievegroep_#{f}"] }
      result[:structuuronderdeel] = r.dig("structuuronderdeel", "structuuronderdeel_nummer")
      if detail == "full"
        result.merge!(
          school_year: r["schooljaar"],
          start_date: r["administratievegroep_begindatum"],
          end_date: r["administratievegroep_einddatum"],
          language_subjects: r["administratievegroep_aantal_taalvakken"],
          last_changed: r["administratievegroep_datum_laatste_wijziging"]
        )
      end
      result.reject { |_, v| v.nil? || v == [] }
    end

    # Compact catalogue of a level's class groups keyed by code (cached 24 h).
    def catalog(client, level)
      Cache.fetch("catalog:#{level}") do
        page = 1
        result = {}
        loop do
          data = client.get("#{OFFER_PATHS.fetch(level)}/administratievegroep", { size: CATALOG_PAGE_SIZE, page: page })
          Array(data["content"]).each do |r|
            result[r["administratievegroep_code"]] = catalog_entry(r)
          end
          break if data.dig("meta", "last") != false || Array(data["content"]).empty?

          page += 1
        end
        result.freeze
      end
    end

    def catalog_entry(r)
      {
        name: r["administratievegroep_omschrijving"],
        hoofdstructuur: r.dig("administratievegroep_hoofdstructuur", "code"),
        graad: description(r["administratievegroep_graad"]),
        graad_code: r.dig("administratievegroep_graad", "code"),
        leerjaar: r.dig("administratievegroep_leerjaar", "code"),
        onderwijsvorm: r.dig("administratievegroep_onderwijsvorm", "code"),
        finaliteit: description(r["administratievegroep_finaliteit"]),
        studierichting: description(r["administratievegroep_studierichting"]),
        domein: description(r["administratievegroep_domein"]),
        buitengewoon: r["administratievegroep_buitengewoon"],
        opleidingsvorm_buso: description(r["administratievegroep_opleidingsvorm_buso"])
      }.compact.freeze
    end

    OTHER_LABEL = "Overig (afgebouwde of onbekende klasgroepen)".freeze

    # Grade bucket for an enrolment row: [sort_key, label]. Class groups that no
    # longer exist in the catalogue share one "other" bucket.
    def grade_for(level, entry, _fallback_name = nil)
      return [[9, 0], OTHER_LABEL] unless entry

      case level
      when "bao" then bao_grade(entry)
      when "so" then so_grade(entry)
      else [[1, entry[:leerjaar].to_i, entry[:name].to_s], entry[:name]]
      end
    end

    def bao_grade(entry)
      case entry[:hoofdstructuur]
      when "111" then [[0, 0], "Kleuteronderwijs"]
      when "121" then [[2, 0], "Buitengewoon kleuteronderwijs"]
      when "221" then [[3, 0], "Buitengewoon lager onderwijs"]
      else
        year = entry[:leerjaar].to_i
        year.positive? ? [[1, year], "#{ordinal(year)} leerjaar"] : [[1, 9], entry[:name]]
      end
    end

    def so_grade(entry)
      year = entry[:leerjaar].to_i
      if entry[:opleidingsvorm_buso] && !year.positive?
        [[3, 0, entry[:opleidingsvorm_buso]], "BuSO #{entry[:opleidingsvorm_buso]}"]
      elsif year.positive?
        prefix = entry[:buitengewoon] ? "BuSO " : ""
        [[entry[:buitengewoon] ? 2 : 1, year], "#{prefix}#{ordinal(year)} leerjaar"]
      else
        [[4, 0, entry[:name].to_s], entry[:graad] ? "#{entry[:graad]} - #{entry[:name]}" : entry[:name]]
      end
    end

    def ordinal(number)
      number == 1 || number == 8 || number >= 20 ? "#{number}ste" : "#{number}de"
    end

    def description(value)
      value.is_a?(Hash) ? value["omschrijving"] : value
    end

    def count(value)
      value.is_a?(Hash) ? value["totaal"].to_i : value.to_i
    end

    # Fetches every page of a list endpoint (instellingsgegevens envelope), up to max rows.
    def fetch_all(client, path, params, max:)
      rows = []
      page = 1
      loop do
        data = client.get(path, params.merge(size: BULK_PAGE_SIZE, page: page))
        content = Array(data["content"])
        total = data.dig("meta", "total_elements").to_i
        raise Error.new("Selection too large (#{total} rows, max #{max}). Use fewer schools or school years.", code: "INVALID_PARAMS") if total > max

        rows.concat(content)
        break if content.empty? || rows.size >= total

        page += 1
      end
      rows
    end
  end
end
