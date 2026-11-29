require "spec_helper"
require "zip"

RSpec.describe "curriculum tools" do
  let(:structuur) { "/kwalificaties-en-curriculum/structuuronderdelen/v2" }
  let(:bk) { "/kwalificaties-en-curriculum/beroepskwalificaties/v2" }
  let(:trajecten) { "/kwalificaties-en-curriculum/trajecten/v1" }

  def docx_base64(paragraphs)
    body = paragraphs.map { |p| "<w:p><w:r><w:t>#{p}</w:t></w:r></w:p>" }.join
    xml = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>#{body}</w:body></w:document>"
    buffer = Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("word/document.xml")
      zip.write(xml)
    end
    Base64.strict_encode64(buffer.string)
  end

  describe "search_study_programmes" do
    it "maps filters and returns groups with programmes" do
      stub_api("#{structuur}/structuuronderdeelgroep", body: fixture("structuuronderdeelgroep_latijn.json"))

      call_tool("search_study_programmes", params: { "query" => "latijn", "graad" => ["2"], "limit" => 2 })

      expect_requested("#{structuur}/structuuronderdeelgroep", { "zoek_titel" => "latijn", "filter_graad" => "2",
                                                                 "pagenr" => "1", "size" => "2" })
      group = json_response["groups"].first
      expect(group).to include("group_number" => "G-0099", "title" => "Grieks-Latijn", "graad" => "Tweede graad")
      expect(group["programmes"].first).to include("number" => 109, "onderwijsvorm" => "ASO")
    end

    it "rejects an invalid graad" do
      call_tool("search_study_programmes", params: { "graad" => ["7"] })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "get_study_programme" do
    it "returns the programme with plain-text details and linked qualifications" do
      stub_api("#{structuur}/structuuronderdeel/1", body: fixture("structuuronderdeel_1.json"))

      call_tool("get_study_programme", params: { "number" => 1 })

      programme = json_response["programme"]
      expect(programme).to include("number" => 1, "group_number" => "G-0001", "finaliteit" => "Arbeidsmarktfinaliteit")
      detail = programme["details"].first
      expect(detail["detail_number"]).to eq("ADV-1193")
      expect(detail["description"]).to start_with("De leerlingen krijgen een pakket basisvorming")
      expect(detail["description"]).not_to include("<p")
      expect(detail["professional_qualifications"]).not_to be_empty
    end

    it "reports unknown programmes" do
      stub_api("#{structuur}/structuuronderdeel/99999", status: 404, body: '{"uitzonderingen":[]}')

      call_tool("get_study_programme", params: { "number" => 99_999 })

      expect(json_response["code"]).to eq("NOT_FOUND")
    end
  end

  describe "get_curriculum_dossier" do
    it "extracts and pages the document text" do
      content = docx_base64(["Positionering", "x" * 30_000])
      stub_api("#{structuur}/structuuronderdeel_detail/ADV-1818/curriculumdossier",
               body: { filename: "dossier.docx", content: content }.to_json)

      call_tool("get_curriculum_dossier", params: { "detail_number" => "adv-1818" })

      expect(json_response).to include("filename" => "dossier.docx", "total_chars" => 30_014, "next_offset" => 25_000)
      expect(json_response["text"]).to start_with("Positionering\nxxx")

      call_tool("get_curriculum_dossier", params: { "detail_number" => "ADV-1818", "offset" => 25_000 })

      expect(json_response["text"].length).to eq(5014)
      expect(json_response).not_to have_key("next_offset")
    end

    it "reports missing dossiers" do
      stub_api("#{structuur}/structuuronderdeel_detail/ADV-0001/curriculumdossier", status: 404, body: "{}")

      call_tool("get_curriculum_dossier", params: { "detail_number" => "ADV-0001" })

      expect(json_response["code"]).to eq("NOT_FOUND")
    end

    it "rejects malformed numbers" do
      call_tool("get_curriculum_dossier", params: { "detail_number" => "../../x" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "handles corrupt documents" do
      stub_api("#{structuur}/structuuronderdeel_detail/ADV-2/curriculumdossier", body: { content: Base64.encode64("nope") }.to_json)

      call_tool("get_curriculum_dossier", params: { "detail_number" => "ADV-2" })

      expect(json_response["code"]).to eq("INVALID_RESPONSE")
    end
  end

  describe "search_professional_qualifications" do
    before { stub_api("#{bk}/beroepskwalificatie", body: fixture("beroepskwalificaties_index.json")) }

    it "searches title and synonyms in the cached index" do
      call_tool("search_professional_qualifications", params: { "query" => "schrijnwerker" })
      call_tool("search_professional_qualifications", params: { "query" => "binnenschrijnwerker" })

      expect(json_response["qualifications"].map { |q| q["number"] }).to eq(["BK-0038"])
      expect(json_response["qualifications"].first).to include("version" => "BK-0038-3", "vks_level" => 3)
      expect(WebMock).to have_requested(:get, %r{beroepskwalificatie\?}).once
    end

    it "filters on VKS level and domain" do
      call_tool("search_professional_qualifications", params: { "vks_levels" => [5], "domain" => "transport" })

      expect(json_response["qualifications"].map { |q| q["number"] }).to eq(["BK-0001"])
    end
  end

  describe "get_professional_qualification" do
    it "resolves the latest version and returns competences" do
      stub_api("#{bk}/beroepskwalificatie", body: fixture("beroepskwalificaties_index.json"))
      stub_api("#{bk}/beroepskwalificatie/BK-0001-1", body: fixture("beroepskwalificatie_BK-0001-1.json"))

      call_tool("get_professional_qualification", params: { "version" => "bk-0001", "detail" => "full" })

      q = json_response["qualification"]
      expect(q).to include("version" => "BK-0001-1", "title" => "Dispatcher goederenvervoer", "vks_level" => 5)
      expect(q["competences"].first).to include("type" => "Vakspecifieke competentie")
      expect(q["competences"].first["skills"]).not_to be_empty
      expect(q["knowledge"].first).to start_with("Basiskennis")
    end

    it "rejects malformed versions" do
      call_tool("get_professional_qualification", params: { "version" => "BK-1/../x" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "reports unknown versions" do
      stub_api("#{bk}/beroepskwalificatie/BK-9999-1", status: 404, body: '{"uitzonderingen":[]}')

      call_tool("get_professional_qualification", params: { "version" => "BK-9999-1" })

      expect(json_response["code"]).to eq("NOT_FOUND")
    end
  end

  describe "training paths" do
    it "searches training paths" do
      stub_api("#{trajecten}/opleidingstraject", body: fixture("opleidingstrajecten.json"))

      call_tool("search_training_paths", params: { "query" => "huishoud", "main_types" => ["VOLWASSENENONDERWIJS"] })

      expect_requested("#{trajecten}/opleidingstraject", { "zoek_naam" => "huishoud", "filter_hoofdtype" => "VOLWASSENENONDERWIJS" })
      expect(json_response["training_paths"].first).to include("id" => 1838, "code" => "OT-00458", "diploma" => true)
    end

    it "returns one training path with modules" do
      stub_api("#{trajecten}/opleidingstraject/1838", body: fixture("opleidingstraject_1838.json"))

      call_tool("get_training_path", params: { "id" => 1838, "detail" => "full" })

      path = json_response["training_path"]
      expect(path).to include("name" => "Huishoudhulp zorg", "duration" => "490 lestijden")
      expect(path["modules"].first).to include("code" => "M HH C001", "lesson_periods" => 20)
      expect(path["modules"].first["content"]).to be_a(String)
      expect(last_response.body).not_to include("module_diagram")
    end
  end
end
