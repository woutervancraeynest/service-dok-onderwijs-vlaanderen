module Onderwijs
  # Normalizes Instelling and Instellingslocatie records into compact hashes.
  module School
    DETAILS = %w[compact contact full].freeze
    INSTELLING_PATH = "/instellingsgegevens/instelling/v2/instelling".freeze
    LOCATIE_PATH = "/instellingsgegevens/instellingslocatie/v1/instellingslocatie".freeze

    EXPORT_COLUMNS = %w[
      number name full_name level type street house_number box postcode municipality province
      network umbrella_number umbrella board_number board school_community_number school_community
      email phones website directors main_structure special_needs last_changed latitude longitude
    ].freeze

    module_function

    def institution(record, detail: "compact")
      r = record
      result = {
        number: r["instelling_nummer"],
        name: r["instelling_naam"],
        level: r.dig("instelling_niveau", "code"),
        type: description(r["instelling_type"]),
        address: address(r, "instelling"),
        province: r["instelling_provincie"],
        network: description(r["instelling_net"]),
        umbrella: reference(r["instelling_koepel"]),
        board: reference(r["instelling_bestuur"]),
        school_community: reference(r["instelling_scholengemeenschap"])
      }
      return compact(result) if detail == "compact"

      result.merge!(
        email: r["instelling_email"],
        phones: phones(r, "instelling"),
        website: r["instelling_website"],
        directors: directors(r)
      )
      return compact(result) if detail == "contact"

      result.merge!(
        full_name: r["instelling_naam_volledig"],
        level_name: description(r["instelling_niveau"]),
        street: r["instelling_straatnaam"],
        house_number: r["instelling_huisnummer"],
        box: r["instelling_busnummer"],
        postcode: r["instelling_postcode"],
        municipality: r["instelling_gemeente"],
        nis_code: r["instelling_gemeente_nis"],
        main_location_number: r["instelling_hoofdzetel_vestigingsnr"],
        main_structure: Array(r["instelling_hoofdstructuur"]).map { |h| description(h) },
        special_needs: r["instelling_buitengewoon"],
        special_needs_types: Array(r["instelling_type_buitengewoon"]).map { |t| description(t) },
        offers_full_time: r["instelling_biedt_voltijds_aan"],
        offers_part_time: r["instelling_biedt_deeltijds_aan"],
        recognition: description(r["instelling_status_erkenning"]),
        philosophy: description(r["instelling_levensbeschouwing"]),
        language_system: description(r["instelling_taalstelsel"]),
        pedagogical_method: description(r["instelling_pedagogische_methode"]),
        board_kind: description(r["instelling_soort_bestuur"]),
        clb: reference(r["instelling_clb"]),
        learning_support_centre: reference(r["instelling_leersteuncentrum"]),
        boarding_school: reference(r["internaat"]),
        contact_school: reference(r["instelling_contactschool"]),
        kbo_enterprise_number: r["instelling_kbo_ondernemingsnummer"],
        kbo_establishment_number: r["instelling_kbo_vestigingseenheidsnummer"],
        start_date: r["instelling_begindatum"],
        end_date: r["instelling_einddatum"],
        last_changed: r["instelling_datum_laatste_wijziging"],
        situation_date: r["situatiedatum"],
        coordinates: coordinates(r)
      )
      compact(result)
    end

    def location(record, detail: "compact")
      r = record
      result = {
        institution_number: r["instelling_nummer"],
        location_number: r["instellingslocatie_vestigingsnummer"],
        teaching_place_code: r["instellingslocatie_lesplaatscode"],
        name: r["instellingslocatie_naam"] || r["instelling_naam"],
        institution_name: r["instelling_naam"],
        kind: description(r["instellingslocatie_soort"]),
        level: r.dig("instelling_niveau", "code"),
        address: address(r, "instellingslocatie"),
        province: r["instellingslocatie_provincie"],
        phones: phones(r, "instellingslocatie")
      }
      return compact(result) unless detail == "full"

      result.merge!(
        external_location_number: r["instellingslocatie_vestigingsnummer_extern"],
        street: r["instellingslocatie_straatnaam"],
        house_number: r["instellingslocatie_huisnummer"],
        box: r["instellingslocatie_busnummer"],
        postcode: r["instellingslocatie_postcode"],
        municipality: r["instellingslocatie_gemeente"],
        nis_code: r["instellingslocatie_gemeente_nis"],
        area: r["instellingslocatie_gebied"],
        temporary: r["instellingslocatie_tijdelijke_vestiging"],
        main_structure: Array(r["instellingslocatie_hoofdstructuur"]).map { |h| description(h) },
        pedagogical_method: description(r["instellingslocatie_pedagogische_methode"]),
        teaching_place_type: description(r["instellingslocatie_lesplaatstype"]),
        kbo_establishment_number: r["instellingslocatie_kbo_vestigingseenheidsnummer"],
        start_date: r["instellingslocatie_begindatum"],
        end_date: r["instellingslocatie_einddatum"],
        last_changed: r["instellingslocatie_datum_laatste_wijziging"],
        coordinates: coordinates(r)
      )
      compact(result)
    end

    def export_row(r)
      [
        r["instelling_nummer"], r["instelling_naam"], r["instelling_naam_volledig"],
        r.dig("instelling_niveau", "code"), description(r["instelling_type"]),
        r["instelling_straatnaam"], r["instelling_huisnummer"], r["instelling_busnummer"],
        r["instelling_postcode"], r["instelling_gemeente"], r["instelling_provincie"],
        description(r["instelling_net"]),
        r.dig("instelling_koepel", "instellingsnummer"), r.dig("instelling_koepel", "naam"),
        r.dig("instelling_bestuur", "instellingsnummer"), r.dig("instelling_bestuur", "naam"),
        r.dig("instelling_scholengemeenschap", "instellingsnummer"), r.dig("instelling_scholengemeenschap", "naam"),
        r["instelling_email"], phones(r, "instelling")&.join(" / "), r["instelling_website"],
        directors(r)&.join(" / "),
        Array(r["instelling_hoofdstructuur"]).map { |h| description(h) }.join(" / "),
        r["instelling_buitengewoon"], r["instelling_datum_laatste_wijziging"],
        r["gps_breedtegraad"], r["gps_lengtegraad"]
      ]
    end

    def description(value)
      value.is_a?(Hash) ? value["omschrijving"] : value
    end

    def reference(value)
      return nil unless value.is_a?(Hash) && value["instellingsnummer"]

      { number: value["instellingsnummer"], name: value["naam"] }
    end

    def address(r, prefix)
      street = [r["#{prefix}_straatnaam"], r["#{prefix}_huisnummer"]].compact.join(" ")
      street = "#{street} bus #{r["#{prefix}_busnummer"]}" if r["#{prefix}_busnummer"]
      city = [r["#{prefix}_postcode"], r["#{prefix}_gemeente"]].compact.join(" ")
      text = [street, city].reject(&:empty?).join(", ")
      text.empty? ? nil : text
    end

    def phones(r, prefix)
      list = Array(r["#{prefix}_telefoonnummers"])
      list = [r["#{prefix}_telefoon"]].compact if list.empty?
      list.empty? ? nil : list
    end

    def directors(r)
      list = Array(r["instelling_directeurs"])
      list = [r["instelling_directeur"]].compact if list.empty?
      names = list.map { |d| [d["voornaam"], d["naam"]].compact.join(" ") }.reject(&:empty?)
      names.empty? ? nil : names
    end

    def coordinates(r)
      return nil unless r["gps_breedtegraad"] && r["gps_lengtegraad"]

      { latitude: r["gps_breedtegraad"], longitude: r["gps_lengtegraad"] }
    end

    def compact(hash)
      hash.reject { |_, v| v.nil? || v == [] }
    end
  end
end
