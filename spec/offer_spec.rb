require "spec_helper"

RSpec.describe "offer and enrolment tools" do
  let(:bao_offer) { "/instellingsgegevens/onderwijsaanbod_bao/v2" }
  let(:bao_enrolment) { "/instellingsgegevens/inschrijvingsaantal_bao/v1" }
  let(:so_offer) { "/instellingsgegevens/onderwijsaanbod_so/v2" }
  let(:so_enrolment) { "/instellingsgegevens/inschrijvingsaantal_so/v1" }
  let(:empty_page) { { meta: { total_elements: 0, last: true }, content: [] }.to_json }

  def so_group(code, leerjaar:, graad: "Tweede graad", vorm: "ASO", richting: "Latijn", buitengewoon: false, ov: nil)
    {
      administratievegroep_code: code, administratievegroep_omschrijving: "groep #{code}",
      administratievegroep_hoofdstructuur: { code: "311" }, administratievegroep_graad: { omschrijving: graad },
      administratievegroep_leerjaar: leerjaar && { code: leerjaar.to_s }, administratievegroep_onderwijsvorm: { code: vorm },
      administratievegroep_studierichting: { omschrijving: richting }, administratievegroep_buitengewoon: buitengewoon,
      administratievegroep_opleidingsvorm_buso: ov && { omschrijving: ov }
    }
  end

  def so_enrol(year, code, count, number: 500, name: "Atheneum")
    { schooljaar: year, instelling_nummer: number, instelling_naam: name, instellingslocatie_vestigingsnummer: 1,
      administratievegroep_code: code, administratievegroep_omschrijving: "oude groep #{code}",
      aantal_inschrijvingen: { totaal: count, man: 0, vrouw: count } }
  end

  def stub_so(catalog, enrolments)
    stub_api("#{so_offer}/administratievegroep", body: { meta: { last: true }, content: catalog }.to_json)
    stub_api("#{so_enrolment}/inschrijvingsaantal",
             body: { meta: { total_elements: enrolments.size }, content: enrolments }.to_json)
  end

  describe "school_pupils_by_grade" do
    before do
      stub_api("#{bao_offer}/administratievegroep", body: fixture("onderwijsaanbod_bao_catalog.json"))
      stub_api("#{bao_enrolment}/inschrijvingsaantal", body: fixture("inschrijvingsaantal_bao_976.json"))
      stub_api("#{bao_enrolment}/schooljaar", body: fixture("schooljaar_bao.json"))
    end

    it "sums BaO pupils per grade over sites with the previous year" do
      call_tool("school_pupils_by_grade", params: { "institution_numbers" => [976], "levels" => ["bao"] })

      school = json_response["schools"].first
      expect(json_response).to include("school_year" => "2025-2026", "previous_school_year" => "2024-2025",
                                       "counted_on" => "2026-02-01", "no_data" => [])
      expect(school).to include("institution_number" => 976, "level" => "BAO", "total" => 387, "previous_total" => 376)
      expect(school["by_grade"].first).to eq("grade" => "Kleuteronderwijs", "pupils" => 140, "previous" => 146, "change" => -6)
      expect(school["by_grade"].map { |g| g["grade"] }).to eq(["Kleuteronderwijs"] + (1..6).map { |n| "#{n == 1 ? '1ste' : "#{n}de"} leerjaar" })
      expect_requested("#{bao_enrolment}/inschrijvingsaantal", { "filter_instelling_nummer" => "976", "filter_schooljaar" => "2025,2024" })
    end

    it "splits per location on request" do
      call_tool("school_pupils_by_grade", params: { "institution_numbers" => [976], "levels" => ["bao"], "per_location" => true })

      expect(json_response["schools"].map { |s| s["location_number"] }).to eq([1, 2])
    end

    it "uses an explicit school year without comparison" do
      call_tool("school_pupils_by_grade", params: { "institution_numbers" => [976], "levels" => ["bao"],
                                                    "school_year" => 2025, "compare_previous" => false })

      expect(json_response["schools"].first["by_grade"].first).to eq("grade" => "Kleuteronderwijs", "pupils" => 140)
      expect_requested("#{bao_enrolment}/inschrijvingsaantal", { "filter_schooljaar" => "2025" })
    end

    it "reports schools without data" do
      stub_api("#{bao_enrolment}/inschrijvingsaantal", body: empty_page)

      call_tool("school_pupils_by_grade", params: { "institution_numbers" => [1], "levels" => ["bao"], "school_year" => 2025 })

      expect(json_response["no_data"]).to eq([1])
      expect(json_response["note"]).to include("methodeschool")
    end

    it "groups SO pupils per leerjaar and programme, with an 'other' bucket for ended groups" do
      stub_so(
        [so_group(1, leerjaar: 3), so_group(2, leerjaar: 3, vorm: "TSO", richting: "Elektriciteit"),
         so_group(3, leerjaar: nil, graad: nil, buitengewoon: true, ov: "Opleidingsvorm 1")],
        [so_enrol(2025, 1, 20), so_enrol(2025, 2, 10), so_enrol(2024, 1, 25), so_enrol(2025, 3, 4), so_enrol(2024, 99, 7)]
      )

      call_tool("school_pupils_by_grade", params: { "institution_numbers" => [500], "levels" => ["so"], "school_year" => 2025 })

      school = json_response["schools"].first
      expect(school["by_grade"]).to eq([
                                         { "grade" => "3de leerjaar", "pupils" => 30, "previous" => 25, "change" => 5 },
                                         { "grade" => "BuSO Opleidingsvorm 1", "pupils" => 4, "previous" => 0, "change" => 4 },
                                         { "grade" => Onderwijs::Offer::OTHER_LABEL, "pupils" => 0, "previous" => 7, "change" => -7 }
                                       ])
      expect(school["by_programme"].first).to eq("graad" => "Tweede graad", "leerjaar" => 3, "onderwijsvorm" => "ASO",
                                                 "studierichting" => "Latijn", "pupils" => 20, "previous" => 25, "change" => -5)
      expect(school["by_programme"].last).to include("studierichting" => "oude groep 99", "previous" => 7)
    end

    it "limits the number of schools" do
      call_tool("school_pupils_by_grade", params: { "institution_numbers" => (1..26).to_a })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "requires institution numbers" do
      call_tool("school_pupils_by_grade")

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "get_enrolment_counts" do
    it "returns rows with the grade label" do
      stub_api("#{bao_offer}/administratievegroep", body: fixture("onderwijsaanbod_bao_catalog.json"))
      stub_api("#{bao_enrolment}/inschrijvingsaantal", body: fixture("inschrijvingsaantal_bao_976.json"))

      call_tool("get_enrolment_counts", params: { "level" => "bao", "institution_numbers" => [976], "school_years" => [2025] })

      row = json_response["counts"].find { |r| r["code"] == 14_900 && r["school_year"] == 2025 && r["location_number"] == 1 }
      expect(row).to include("grade" => "1ste leerjaar", "pupils" => 30, "male" => 8, "female" => 22, "school_year" => 2025)
      expect_requested("#{bao_enrolment}/inschrijvingsaantal", { "filter_schooljaar" => "2025", "page" => "1", "size" => "50" })
    end

    it "supports totals per institution" do
      stub_api("#{bao_enrolment}/inschrijvingsaantalperinstelling",
               body: { meta: { total_elements: 1 }, content: [{ schooljaar: 2025, instelling_nummer: 976, aantal_inschrijvingen: 387 }] }.to_json)

      call_tool("get_enrolment_counts", params: { "level" => "bao", "per" => "institution", "institution_numbers" => [976] })

      expect(json_response["counts"]).to eq([{ "school_year" => 2025, "institution_number" => 976, "pupils" => 387 }])
    end

    it "rejects invalid years" do
      call_tool("get_enrolment_counts", params: { "level" => "so", "school_years" => [25] })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "search_class_groups" do
    it "maps level-specific filters" do
      stub_api("#{so_offer}/administratievegroep", body: fixture("onderwijsaanbod_so_groups.json"))

      call_tool("search_class_groups", params: { "level" => "so", "graad" => ["1"], "leerjaar" => "1", "duaal" => false, "limit" => 2 })

      expect_requested("#{so_offer}/administratievegroep", { "filter_administratievegroep_graad" => "1",
                                                             "filter_administratievegroep_leerjaar" => "1",
                                                             "filter_administratievegroep_duaal" => "false" })
      expect(json_response["class_groups"].first).to include("graad" => "Eerste graad", "leerjaar" => "Eerste leerjaar")
    end

    it "rejects filters the level does not support" do
      call_tool("search_class_groups", params: { "level" => "bao", "onderwijsvorm" => ["ASO"] })

      expect(json_response["error"]).to include("Not available for level bao: onderwijsvorm")
    end
  end

  describe "list_school_offer" do
    it "enriches the organised groups from the catalogue" do
      stub_api("#{bao_offer}/administratievegroep", body: fixture("onderwijsaanbod_bao_catalog.json"))
      stub_api("#{bao_offer}/ingerichteadministratievegroep", body: fixture("ingerichte_bao_976.json"))

      call_tool("list_school_offer", params: { "level" => "bao", "institution_numbers" => [976] })

      expect(json_response["offer"].first).to include("institution_number" => 976, "code" => 14_900, "leerjaar" => "1",
                                                      "funded" => true)
    end

    it "requires schools or codes" do
      call_tool("list_school_offer", params: { "level" => "so" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "search_adult_education_offer" do
    it "searches opleidingen and flattens code descriptions" do
      stub_api("/instellingsgegevens/onderwijsaanbod_vwo/v1/opleiding", body: fixture("vwo_opleiding.json"))

      call_tool("search_adult_education_offer", params: { "query" => "Nederlands", "programme_types" => ["SVWO"] })

      expect_requested("/instellingsgegevens/onderwijsaanbod_vwo/v1/opleiding",
                       { "zoek_opleiding_omschrijving" => "Nederlands", "filter_opleiding_type" => "SVWO" })
      expect(json_response["items"].first["opleiding_type"]).to eq("Secundair Volwassenenonderwijs")
    end

    it "rejects non-numeric codes" do
      call_tool("search_adult_education_offer", params: { "code" => "../x" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "list_school_years" do
    it "combines enrolment years and offer years" do
      stub_api("#{bao_enrolment}/schooljaar", body: fixture("schooljaar_bao.json"))
      stub_api("#{bao_offer}/standaardschooljaar", body: '{"schooljaar":2026}')
      stub_api("#{bao_offer}/maxschooljaar", body: '{"schooljaar":2027}')

      call_tool("list_school_years", params: { "level" => "bao" })

      expect(json_response).to include("offer_default_school_year" => 2026, "offer_max_school_year" => 2027)
      expect(json_response["enrolment_years"]).to include(2013, 2025)
    end
  end

  describe "get_school with pupils and offer" do
    it "adds the pupil summary and organised offer" do
      stub_api("/instellingsgegevens/instelling/v2/instelling/976", body: fixture("instelling_976.json"))
      stub_api("#{bao_offer}/administratievegroep", body: fixture("onderwijsaanbod_bao_catalog.json"))
      stub_api("#{bao_enrolment}/inschrijvingsaantal", body: fixture("inschrijvingsaantal_bao_976.json"))
      stub_api("#{bao_enrolment}/schooljaar", body: fixture("schooljaar_bao.json"))
      stub_api("#{bao_offer}/ingerichteadministratievegroep", body: fixture("ingerichte_bao_976.json"))

      call_tool("get_school", params: { "number" => 976, "include" => %w[pupils offer] })

      expect(json_response["pupils"]).to include("total" => 387, "school_year" => "2025-2026")
      expect(json_response["offer"].first).to include("code" => 14_900, "name" => "1ste leerjaar")
    end
  end
end
