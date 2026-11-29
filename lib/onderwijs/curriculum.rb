require "base64"
require "stringio"
require "zip"
require "nokogiri"
require_relative "html_text"
require_relative "cache"

module Onderwijs
  # Kwalificaties & Curriculum APIs: structuuronderdelen (SO study programmes),
  # beroepskwalificaties and opleidingstrajecten.
  module Curriculum
    STRUCTUUR_PATH = "/kwalificaties-en-curriculum/structuuronderdelen/v2".freeze
    BK_PATH = "/kwalificaties-en-curriculum/beroepskwalificaties/v2".freeze
    TRAJECT_PATH = "/kwalificaties-en-curriculum/trajecten/v1".freeze
    TEXT_LIMIT = 1500
    MAX_DOCX_BYTES = 10 * 1024 * 1024
    MAX_XML_BYTES = 5 * 1024 * 1024
    BK_PAGE_SIZE = 1000

    module_function

    def description(value)
      return nil unless value.is_a?(Hash)

      value["omschrijving"] || value["naam"] || value["inhoud"]
    end

    def text(html, max = TEXT_LIMIT)
      HtmlText.convert(html, max_length: max)
    end

    def compact(hash)
      hash.reject { |_, v| v.nil? || v == [] || v == "" }
    end

    # --- structuuronderdelen

    def programme_group(group)
      compact(
        group_number: group["structuuronderdeel_groep_nummer"],
        title: group["titel"],
        graad: description(group["graad"]),
        finaliteit: description(group["finaliteit"]),
        programmes: Array(group["structuuronderdelen"]).map { |s| programme_summary(s) }
      )
    end

    def programme_summary(s)
      compact(
        number: s["structuuronderdeel_nummer"],
        title: s["titel"],
        onderwijsvorm: s.dig("onderwijsvorm", "code"),
        studiedomein: description(s["studiedomein"]),
        discipline: s["discipline"],
        duaal: s["duaal"],
        aanloop: s["aanloop"],
        niche: s["niche"],
        stem: s["stem_classificatie"],
        leerjaren: Array(s["leerjaren"]).map { |l| l["code"] },
        start_date: s["begindatum"],
        end_date: s["einddatum"]
      )
    end

    def programme(s)
      group = s["structuuronderdeel_groep"] || {}
      compact(programme_summary(s).merge(
                group_number: group["structuuronderdeel_groep_nummer"],
                group_title: group["titel"],
                graad: description(group["graad"]),
                finaliteit: description(group["finaliteit"]),
                old_studierichting_number: s["studierichting_nummer_oud"],
                coefficient: s["coefficient"],
                ov4_possible: s["ov4_mogelijk"],
                systems: Array(s["onderwijsstelsels"]).map { |o| description(o) },
                institution_types: Array(s["instellingstypes"]).map { |o| description(o) },
                preparatory_programmes: Array(s["voorbereidende_structuuronderdelen"]).map do |p|
                  { number: p["structuuronderdeel_nummer"], title: p["titel"] }
                end,
                last_changed: s["datum_laatste_wijziging"],
                details: Array(s["structuuronderdeel_details"]).map { |d| programme_detail(d) }
              ))
    end

    def programme_detail(d)
      compact(
        detail_number: d["structuuronderdeel_detail_nummer"],
        version: d["structuuronderdeel_detail_versie"],
        status: description(d["status"]),
        start_date: d["begindatum"],
        end_date: d["einddatum"],
        description: text(d["omschrijving"]),
        progression_profile: text(d["doorstroomprofiel"]),
        admission_requirements: Array(d["bijkomende_toelatingsvoorwaarden"]).filter_map { |t| text(t["omschrijving"], 500) },
        professional_qualifications: Array(d["beroepskwalificaties"]).map do |b|
          compact(version: b["versie_nr_lang"], title: b["titel"], completeness: b["volledigheid"])
        end,
        training_paths: Array(d["trajecten"]).map { |t| compact(code: t["code"], name: t["naam"], type: t["type"]) },
        certificates: Array(d["studiebekrachtigingen"]).map do |c|
          compact(name: c["uitgebreide_naam"] || c["naam"], vks_level: c["vks_niveau"],
                  qualification: c["onderwijskwalificatie"].is_a?(Hash) ? description(c["onderwijskwalificatie"]) : c["onderwijskwalificatie"])
        end,
        workplace: d.dig("arbeidsovereenkomst", "werkplekcomponent_type")
      )
    end

    # Plain text of a base64-encoded .docx (paragraphs of word/document.xml), read
    # with a streaming parser so large documents stay within the container's memory.
    def docx_text(base64)
      encoded = base64.to_s
      raise Error.new("Curriculum document is too large", code: "INVALID_RESPONSE") if encoded.bytesize * 3 / 4 > MAX_DOCX_BYTES

      bytes = Base64.decode64(encoded)
      xml = nil
      Zip::File.open_buffer(StringIO.new(bytes)) do |zip|
        entry = zip.find_entry("word/document.xml")
        raise Error.new("Curriculum document has no text", code: "INVALID_RESPONSE") unless entry
        raise Error.new("Curriculum document is too large", code: "INVALID_RESPONSE") if entry.size > MAX_XML_BYTES

        xml = entry.get_input_stream.read(MAX_XML_BYTES + 1)
      end
      raise Error.new("Curriculum document is too large", code: "INVALID_RESPONSE") if xml.to_s.bytesize > MAX_XML_BYTES

      paragraphs_text(xml.to_s)
    rescue Zip::Error
      raise Error.new("Curriculum document could not be read", code: "INVALID_RESPONSE")
    end

    def paragraphs_text(xml)
      reader = Nokogiri::XML::Reader
      paragraphs = []
      current = +""
      in_text = false
      reader.from_memory(xml).each do |node|
        case node.node_type
        when reader::TYPE_ELEMENT
          case node.local_name
          when "t" then in_text = !node.self_closing?
          when "tab" then current << "\t"
          when "p" then paragraphs << "" if node.self_closing?
          end
        when reader::TYPE_END_ELEMENT
          in_text = false if node.local_name == "t"
          if node.local_name == "p"
            paragraphs << current
            current = +""
          end
        when reader::TYPE_TEXT, reader::TYPE_SIGNIFICANT_WHITESPACE
          current << node.value.to_s if in_text
        end
      end
      paragraphs << current unless current.empty?
      paragraphs.join("\n").gsub(/\n{3,}/, "\n\n").strip
    rescue Nokogiri::XML::SyntaxError
      raise Error.new("Curriculum document could not be read", code: "INVALID_RESPONSE")
    end

    # --- beroepskwalificaties

    # Compact index of all professional qualifications (the API has no text search).
    def qualification_index(client)
      Cache.fetch("bk_index") do
        entries = []
        page = 1
        loop do
          data = client.get("#{BK_PATH}/beroepskwalificatie", { size: BK_PAGE_SIZE, pagenr: page }, allow_not_found: true) || {}
          items = Array(data["gegevens"])
          entries.concat(items.map { |q| index_entry(q) })
          break if items.empty? || data.dig("meta", "last") != false

          page += 1
        end
        entries.freeze
      end
    end

    def index_entry(q)
      latest = q["laatst_erkende_versie"] || {}
      version = Array(q["versies"]).find { |v| v["versie_nr_lang"] == latest["versie_nr_lang"] } || Array(q["versies"]).last || {}
      compact(
        number: q["beroepskwalificatie_nr"],
        version: latest["versie_nr_lang"] || version["versie_nr_lang"],
        title: (latest["titel"] || version["titel"]).to_s.strip,
        vks_level: version["vks_niveau"],
        status: version["status"],
        domains: Array(version["domeinen"]).map { |d| d["pad_tekst"] }.compact,
        synonyms: Array(q["synoniemen"]).map { |s| s["waarde"] }.compact.uniq,
        partial_qualifications: Array(version["deelkwalificaties"]).map do |d|
          { number: d["deelkwalificatie_nr_lang"], title: d["titel"] }
        end,
        withdrawn: q["geschrapt"],
        recognised_on: latest["erkenningsdatum"],
        last_changed: latest["laatste_wijzigingsdatum"]
      ).freeze
    end

    def qualification(q, detail:)
      result = compact(
        version: q["versie_nr_lang"],
        title: q["titel"].to_s.strip,
        status: q["status"],
        vks_level: q["vks_niveau"],
        latest_version: q["nieuwste_versie"],
        recognised_on: q["erkenningsdatum"],
        end_date: q["einddatum"],
        definition: q["definitie"],
        summary: q["omschrijving_kort"],
        title_note: q["titel_toelichting"],
        extra_info: q["extra_info"],
        domains: Array(q["domeinen"]).map { |d| d["pad_tekst"] }.compact,
        synonyms: Array(q["synoniemen"]).map { |s| s["waarde"] }.compact.uniq,
        led_subject: description(q["led_onderwerp"]),
        isced: q.dig("isced", "studiegebieden", "detail", "omschrijving"),
        partial_qualifications: Array(q["deelkwalificaties"]).map { |d| { number: d["deelkwalificatie_nr_lang"], title: d["titel"] } },
        competences: Array(q["competenties"]).map do |c|
          entry = { type: c["competentie_type"], text: c["waarde"] }
          entry[:skills] = Array(c["vaardigheden"]).map { |v| v["waarde"] } if detail == "full"
          compact(entry)
        end,
        website: q.dig("links", "website", "href")
      )
      return result unless detail == "full"

      result.merge(compact(
                     knowledge: Array(q["kennis"]).map { |k| "#{k['kennis_type']}: #{k['waarde']}" },
                     environment_context: Array(q["omgevingscontext"]).map { |v| v["waarde"] },
                     action_context: Array(q["handelingscontext"]).map { |v| v["waarde"] },
                     autonomy: Array(q["autonomie"]).map { |v| "#{v['autonomie_type']} #{v['waarde']}".strip },
                     responsibility: Array(q["verantwoordelijkheid"]).map { |v| v["waarde"] }
                   ))
    end

    # --- opleidingstrajecten

    def training_path_summary(t)
      compact(
        id: t["ot_versie_id"],
        code: t["ot_code"],
        name: t["ot_naam"],
        version: t["ot_versie"],
        start: t["ot_start"]&.slice(0, 10),
        main_type: description(t["hoofdtype"]),
        subtype: description(t["subtype"]),
        study_area: t["ot_studiegebied"],
        category: t["ot_categorie_vwo"],
        diploma: t["ot_is_diplomagericht"].to_s == "true",
        professional_qualifications: Array(t["referentiekaders"]).filter_map do |r|
          bk = r["beroepskwalificatie"]
          bk && compact(version: bk["code-versie"], name: bk["naam"], level: bk["inschalingsniveau"])
        end
      )
    end

    def training_path(t, detail:)
      modules = Array(t["modules"]).map do |m|
        entry = { code: m["inhoudelijke_code"], name: m["naam"], lesson_periods: m["lestijden"] }
        if detail == "full"
          entry[:content] = text(m["leerinhoud"], 600)
          entry[:competences] = Array(m["competenties"]).map { |c| c["naam"] }.compact
        end
        compact(entry)
      end
      compact(training_path_summary(t).merge(
                description: text(t["ot_omschrijving"], 3000),
                content_code: t["ot_inhoudelijke_code"],
                duration: t["ot_studieduur_info"],
                dual_possible: t["duaal_mogelijk"],
                coherence: text(t.dig("samenhang", "inhoud"), 1500),
                documents: Array(t["ot_docs"]).map { |d| d["bestandsnaam"] }.compact,
                modules: modules
              ))
    end
  end
end
