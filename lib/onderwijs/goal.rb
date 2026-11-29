require_relative "html_text"

module Onderwijs
  # Normalizes onderwijsdoel records (JSON-LD) into compact hashes.
  module Goal
    STRUCTURE_KEYS = %w[onderwijsniveau onderwijssoort onderwijs_subniveau graad leerjaar stroom finaliteit onderwijsvorm
                        onderwijstype opleidingsvorm].freeze
    KNOWLEDGE_KEYS = %w[feitenkennis conceptuele_kennis procedurele_kennis metacognitieve_kennis geheugenkennis
                        inzichtelijke_kennis vaardigheden cognitieve_dimensie affectieve_dimensie psychomotorische_dimensie].freeze
    EXTRA_TEXT_KEYS = %w[voetnoot memorie uitbreiding_op_doelzin woordenschat_richtinggevend context referentiekader
                         tekstkenmerken onderwijsdoel_pretekst onderwijsdoel_bijlage].freeze

    module_function

    def normalize(record, detail: "compact")
      set = record["onderwijsdoelenset"] || {}
      result = {
        id: record["@id"],
        code: record["code"],
        text: HtmlText.convert(record["omschrijving"]),
        type: record["onderwijsdoel_type"],
        set: set["onderwijsdoelenset"]&.squeeze(" "),
        set_id: set["onderwijsdoelenset_id"],
        subject: subject(set),
        structure: structure_label(set["onderwijsstructuur"]),
        titles: titles(record),
        validity: validity(record["geldigheid"])
      }
      return compact(result) unless detail == "full"

      EXTRA_TEXT_KEYS.each { |key| result[key.to_sym] = HtmlText.convert(record[key]) }
      result.merge!(
        attitude: record["attitude"] == 1 || record["attitude"] == true,
        optional: record["optioneel"],
        transversal: record["transversaal"],
        knowledge: KNOWLEDGE_KEYS.select { |k| truthy?(record[k]) },
        version: set["versie"],
        set_short_name: set["korte_naam"],
        starting_points_id: id_from_url(set["uitgangspunten"]),
        general_starting_points_id: id_from_url(set.dig("onderwijsstructuur", "algemene_uitgangspunten")),
        structure_details: structure(set["onderwijsstructuur"]),
        classification: set["indeling_onderwijsdoelen"]
      )
      compact(result)
    end

    def subject(set)
      %w[vakdiscipline vlaamse_sleutelcompetentie wetenschapsdomein].each do |key|
        return set.dig(key, "naam") if set.dig(key, "naam")
      end
      set.dig("indeling_onderwijsdoelen", "waarde") || set["korte_naam"]
    end

    def structure(value)
      return nil unless value.is_a?(Hash)

      value.slice(*STRUCTURE_KEYS).reject { |_, v| v.nil? || v == "" }.then { |h| h.empty? ? nil : h }
    end

    def structure_label(value)
      parts = structure(value)&.values&.flat_map { |v| Array(v) }
      parts&.any? ? parts.join(" - ") : nil
    end

    def titles(record)
      titels = record["titels"]
      return nil unless titels.is_a?(Hash) && titels.any?

      titels.sort_by { |key, _| key.to_i }.filter_map { |_, t| t.is_a?(Hash) ? HtmlText.convert(t["titel"]) : nil }
    end

    def validity(value)
      return nil unless value.is_a?(Hash)

      compact(status: value["type"], from: date(value["geldig_van_dt"]), until: date(value["geldig_tot_dt"]))
    end

    def date(value)
      value&.to_s&.slice(0, 10)
    end

    def id_from_url(url)
      url.to_s[%r{/uitgangspunten/(\d+)}, 1]&.to_i
    end

    def truthy?(value)
      value == true || value == 1 || value.to_s.downcase.then { |v| %w[1 ja true].include?(v) }
    end

    def compact(hash)
      hash.reject { |_, v| v.nil? || v == [] || v == "" }
    end
  end
end
