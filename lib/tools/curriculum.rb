require_relative "base"
require_relative "../onderwijs/curriculum"

module Tools
  class SearchStudyProgrammes < Base
    def call
      paging = paging(default_limit: 20, max_limit: 100)
      data = client.get("#{Onderwijs::Curriculum::STRUCTUUR_PATH}/structuuronderdeelgroep", {
                          zoek_titel: param("query"),
                          filter_graad: enum_list_param("graad", %w[1 2 3]),
                          filter_finaliteit: list_param("finaliteit"),
                          filter_basisoptiecombinatie: list_param("basisoptiecombinatie"),
                          filter_situatiedatum: date_param("situation_date"),
                          zoek_gewijzigd_sinds: date_param("changed_since"),
                          pagenr: paging[:page], size: paging[:limit]
                        })
      groups = Array(data["structuuronderdeel_groepen"]).map { |g| Onderwijs::Curriculum.programme_group(g) }

      page_info(paging, data.dig("meta", "total_elements").to_i, groups.size).merge(groups: groups)
    end
  end

  class GetStudyProgramme < Base
    def call
      number = integer_param("number", min: 1) || raise(InvalidParams, "number (structuuronderdeel_nummer) is required")
      record = client.get("#{Onderwijs::Curriculum::STRUCTUUR_PATH}/structuuronderdeel/#{number}", {}, allow_not_found: true)
      return { error: "Study programme #{number} was not found", code: "NOT_FOUND" } unless record

      {
        programme: Onderwijs::Curriculum.programme(record),
        hint: "Goals: search_goals or search_minimumdoelen with filters {\"structuuronderdeel_groep_nummer\": group_number}. " \
              "Curriculum text: get_curriculum_dossier with a detail_number."
      }
    end
  end

  class GetCurriculumDossier < Base
    MAX_CHARS = 25_000

    def call
      number = required_param("detail_number").to_s.upcase
      raise InvalidParams, "detail_number looks like ADV-1818" unless number.match?(/\A[A-Z]+-\d+\z/)

      offset = integer_param("offset", default: 0, min: 0)
      record = client.get("#{Onderwijs::Curriculum::STRUCTUUR_PATH}/structuuronderdeel_detail/#{number}/curriculumdossier", {},
                          allow_not_found: true)
      return { error: "No curriculum dossier for #{number}", code: "NOT_FOUND" } unless record.is_a?(Hash) && record["content"]

      text = Onderwijs::Curriculum.docx_text(record["content"])
      chunk = text[offset, MAX_CHARS].to_s
      next_offset = offset + chunk.length
      {
        detail_number: number,
        filename: record["filename"],
        total_chars: text.length,
        offset: offset,
        next_offset: next_offset < text.length ? next_offset : nil,
        text: chunk
      }.compact
    end
  end

  class SearchProfessionalQualifications < Base
    def call
      paging = paging(default_limit: 25, max_limit: 100)
      terms = param("query").to_s.downcase.split
      levels = integer_list_param("vks_levels", max: 8)
      domain = param("domain")&.downcase
      changed_since = date_param("changed_since")
      include_withdrawn = boolean_param("include_withdrawn") == true

      matches = Onderwijs::Curriculum.qualification_index(client).select do |q|
        next false if q[:withdrawn] && !include_withdrawn
        next false if levels.any? && !levels.include?(q[:vks_level])
        next false if domain && q[:domains].to_a.none? { |d| d.downcase.include?(domain) }
        next false if changed_since && q[:last_changed].to_s < changed_since

        haystack = ([q[:title], q[:number]] + q[:synonyms].to_a + q[:domains].to_a).join(" ").downcase
        terms.all? { |t| haystack.include?(t) }
      end
      matches = matches.sort_by { |q| [rank(q[:title].downcase, terms), q[:title]] }
      page = matches[paging[:offset], paging[:limit]].to_a.map { |q| q.reject { |k, _| k == :synonyms }.merge(synonym_count: q[:synonyms].to_a.size) }

      page_info(paging, matches.size, page.size).merge(qualifications: page)
    end

    private

    # 0: a title word starts with every term, 1: the title contains every term, 2: synonym/domain match.
    def rank(title, terms)
      return 0 if terms.empty?

      words = title.split(/[^[:alnum:]]+/)
      return 0 if terms.all? { |t| words.any? { |w| w.start_with?(t) } }

      terms.all? { |t| title.include?(t) } ? 1 : 2
    end
  end

  class GetProfessionalQualification < Base
    def call
      version = required_param("version").to_s.upcase
      raise InvalidParams, "version looks like BK-0001-1 or BK-0001" unless version.match?(/\ABK-\d{4}(-\d+)?\z/)

      detail = enum_param("detail", %w[compact full], default: "compact")
      version = latest_version(version) unless version.match?(/-\d+-\d+\z/)
      partial = param("partial_qualification")&.to_s&.upcase
      path = "#{Onderwijs::Curriculum::BK_PATH}/beroepskwalificatie/#{version}"
      if partial
        raise InvalidParams, "partial_qualification looks like BK-0038-3-DBK-01" unless partial.match?(/\ABK-\d{4}-\d+-[A-Z]+-\d+\z/)

        path += "/deelkwalificatie/#{partial}"
      end

      data = client.get(path, {}, allow_not_found: true)
      record = data.is_a?(Hash) ? data["deelkwalificatie"] || data["beroepskwalificatie"] || data : nil
      return { error: "#{partial || version} was not found", code: "NOT_FOUND" } unless record.is_a?(Hash) && record["titel"]

      { qualification: Onderwijs::Curriculum.qualification(record, detail: detail) }
    end

    private

    def latest_version(number)
      entry = Onderwijs::Curriculum.qualification_index(client).find { |q| q[:number] == number }
      raise Onderwijs::Error.new("#{number} was not found", code: "NOT_FOUND") unless entry&.dig(:version)

      entry[:version]
    end
  end

  class SearchTrainingPaths < Base
    def call
      paging = paging(default_limit: 25, max_limit: 100)
      data = client.get("#{Onderwijs::Curriculum::TRAJECT_PATH}/opleidingstraject", {
                          filter_hoofdtype: enum_list_param("main_types", %w[BUSO_OV3 DUAAL VOLWASSENENONDERWIJS]),
                          filter_subtype: enum_list_param("subtypes", %w[BUSO_OV3_OPLEIDINGSFASE BUSO_OV3_KWALIFICATIEFASE
                                                                         BUSO_OV3_INTEGRATIEFASE DUAAL_BUSO_OV3 VO_BEROEPSOPLEIDING
                                                                         VO_OPLEIDING_ZONDER_BK BASISEDUCATIE]),
                          zoek_code: param("code"),
                          zoek_naam: param("query"),
                          gewijzigd_na_datum: date_param("changed_since"),
                          pagenr: paging[:page], size: paging[:limit]
                        })
      paths = Array(data["content"]).map { |t| Onderwijs::Curriculum.training_path_summary(t) }

      page_info(paging, data.dig("meta", "total_elements").to_i, paths.size).merge(training_paths: paths)
    end
  end

  class GetTrainingPath < Base
    def call
      id = integer_param("id", min: 1) || raise(InvalidParams, "id (ot_versie_id from search_training_paths) is required")
      detail = enum_param("detail", %w[compact full], default: "compact")
      record = client.get("#{Onderwijs::Curriculum::TRAJECT_PATH}/opleidingstraject/#{id}", {}, allow_not_found: true)
      return { error: "Training path #{id} was not found", code: "NOT_FOUND" } unless record.is_a?(Hash) && record["ot_versie_id"]

      { training_path: Onderwijs::Curriculum.training_path(record, detail: detail) }
    end
  end
end
