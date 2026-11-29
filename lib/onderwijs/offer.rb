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
    CATALOG_PAGE_SIZE = 5000
    BULK_PAGE_SIZE = 2000
    OTHER_LABEL = "Overig (afgebouwde of onbekende klasgroepen)".freeze
    # BuSO opleidingsvormen by their description in the catalogue.
    BUSO_FORMS = {
      "Sociale aanpassing" => "OV1",
      "Sociale aanpassing en arbeidsgeschiktmaking" => "OV2",
      "Beroepsonderwijs" => "OV3",
      "Algemeen, beroeps-, kunst- en technisch onderwijs" => "OV4"
    }.freeze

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

    # Class group lookup for enrolment rows: the catalogue of the given school year
    # (groups that existed then), completed with the current catalogue. Cached 24 h.
    def catalog_lookup(client, level, year = nil)
      current = catalog(client, level)
      return current if year.nil?

      historic = catalog(client, level, year)
      historic.empty? ? current : current.merge(historic)
    end

    def catalog(client, level, year = nil)
      Cache.fetch("catalog:#{level}:#{year || 'current'}") do
        page = 1
        result = {}
        loop do
          data = client.get("#{OFFER_PATHS.fetch(level)}/administratievegroep",
                            { size: CATALOG_PAGE_SIZE, page: page, filter_schooljaar: year }, allow_not_found: true) || {}
          content = Array(data["content"])
          content.each { |r| result[r["administratievegroep_code"]] = catalog_entry(r) }
          break if content.empty? || data.dig("meta", "last") != false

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
        buitengewoon: r["administratievegroep_buitengewoon"],
        opleidingsvorm_buso: description(r["administratievegroep_opleidingsvorm_buso"]),
        fase_buso: description(r["administratievegroep_fase_buso"])
      }.compact.freeze
    end

    # Grade bucket for an enrolment row: [sort_key, label]. Unknown SO/BaO class
    # groups share one "other" bucket; DKO falls back to the group name.
    def grade_for(level, entry, fallback_name = nil)
      case level
      when "bao" then entry ? bao_grade(entry) : [[9, 0], OTHER_LABEL]
      when "so" then entry ? so_grade(entry) : [[9, 0], OTHER_LABEL]
      else
        name = entry&.dig(:name) || fallback_name || OTHER_LABEL
        [[1, entry&.dig(:leerjaar).to_i, name.to_s], name]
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
      case entry[:hoofdstructuur]
      when "312" then [[5, 0], "Deeltijds beroepssecundair onderwijs (DBSO)"]
      when "315" then [[6, 0], "Leertijd (Syntra)"]
      when "321" then buso_grade(entry, year)
      else
        if year.positive? && %w[1 2 3].include?(entry[:graad_code])
          [[1, year], "#{ordinal(year)} leerjaar"]
        else
          label = entry[:graad] || entry[:name]
          [[4, 0, label.to_s], label]
        end
      end
    end

    def buso_grade(entry, year)
      form = BUSO_FORMS[entry[:opleidingsvorm_buso]] || entry[:opleidingsvorm_buso] || "overige"
      if form == "OV4" && year.positive?
        [[2, year], "BuSO OV4 #{ordinal(year)} leerjaar"]
      elsif form == "OV3" && entry[:fase_buso]
        [[3, 3, entry[:fase_buso]], "BuSO OV3 #{entry[:fase_buso].downcase}"]
      else
        [[3, form == "OV4" ? 4 : form.to_s[-1].to_i, form.to_s], "BuSO #{form}"]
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
        data = client.get(path, params.merge(size: BULK_PAGE_SIZE, page: page), allow_not_found: true) || {}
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
