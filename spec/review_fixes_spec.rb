require "spec_helper"
require "zip"

RSpec.describe "review fixes" do
  let(:instelling_path) { "/instellingsgegevens/instelling/v2/instelling" }

  describe "paging past the end" do
    it "returns an empty page with the real total instead of an API error" do
      stub_request(:get, %r{#{instelling_path}\?.*page=3})
        .to_return(status: 400, body: '{"uitzonderingen":[{"diagnose":"Attribuut niet kleiner dan maximumwaarde: page"}]}')
      stub_request(:get, %r{#{instelling_path}\?.*page=1&size=1})
        .to_return(status: 200, body: { meta: { total_elements: 5 }, content: [{}] }.to_json)

      call_tool("search_schools", params: { "name" => "x", "limit" => 5, "offset" => 10 })

      expect(json_response).to include("total" => 5, "returned" => 0, "next_offset" => nil, "schools" => [])
    end

    it "treats a 404 from a curriculum list as an empty result" do
      stub_api("/kwalificaties-en-curriculum/structuuronderdelen/v2/structuuronderdeelgroep", status: 404,
                                                                                            body: '{"uitzonderingen":[]}')

      call_tool("search_study_programmes", params: { "query" => "xqz" })

      expect(json_response).to include("total" => 0, "groups" => [])
    end

    it "keeps the total for goal pages past the end" do
      stub_api("/onderwijsdoelen/filters/LO_V2_0", body: fixture("filters_LO_V2_0.json"))
      stub_request(:get, /onderwijsdoel\?.*paginanr=9/).to_return(status: 404, body: fixture("onderwijsdoel_none.json"))
      stub_request(:get, /onderwijsdoel\?.*paginanr=1/).to_return(status: 200, body: fixture("onderwijsdoel_lo_wiskunde_4.json"))

      call_tool("search_minimumdoelen", params: { "level" => "lager", "limit" => 10, "offset" => 80 })

      expect(json_response).to include("total" => 122, "returned" => 0, "goals" => [])
    end
  end

  describe "school search conveniences" do
    before { stub_api(instelling_path, body: fixture("instelling_list.json")) }

    it "accepts umbrella organisations by name" do
      call_tool("search_schools", params: { "umbrellas" => %w[katholiek go], "umbrella_numbers" => [61_581] })

      expect_requested(instelling_path, { "filter_instelling_koepel" => "61581,111311" })
    end

    it "includes deelgemeenten by default when searching a municipality" do
      call_tool("search_schools", params: { "municipality" => "Brugge" })

      expect_requested(instelling_path, { "zoek_instelling_gemeente" => "Brugge", "zoek_inclusief_fusiegemeente" => "true" })
    end

    it "lets the caller switch deelgemeenten off" do
      call_tool("search_schools", params: { "municipality" => "Brugge", "include_merged_municipalities" => false })

      expect_requested(instelling_path, { "zoek_inclusief_fusiegemeente" => "false" })
    end
  end

  describe "goal filters" do
    before { stub_api("/onderwijsdoelen/filters/SO_2DE_GRAAD_V2_1", body: fixture("filters_SO_2DE_GRAAD_V2_1.json")) }

    it "translates structuuronderdeel_groep_nummer into the studierichting" do
      stub_api("/onderwijsdoelen/onderwijsdoel", body: fixture("onderwijsdoel_lo_wiskunde_4.json"))

      call_tool("search_minimumdoelen", params: { "level" => "so_2de_graad", "filters" => { "structuuronderdeel_groep_nummer" => "G-0068" } })

      expect_requested("/onderwijsdoelen/onderwijsdoel", { "studierichting" => "Creatie en mode" })
    end

    it "explains an unknown group number" do
      call_tool("search_minimumdoelen", params: { "level" => "so_2de_graad", "filters" => { "structuuronderdeel_groep_nummer" => "G-9999" } })

      expect(json_response["error"]).to include("G-9999 is not a study programme")
    end

    it "rejects nested filter values and values with commas" do
      call_tool("search_minimumdoelen", params: { "level" => "so_2de_graad", "filters" => { "stroom" => { "a" => 1 } } })
      expect(json_response["code"]).to eq("INVALID_PARAMS")

      call_tool("search_minimumdoelen", params: { "level" => "so_2de_graad", "studierichting" => "a,b" })
      expect(json_response["error"]).to include("commas")
    end

    it "rejects codes together with a full-text query" do
      call_tool("search_goals", params: { "query" => "x", "codes" => ["1.1"] })

      expect(json_response["error"]).to include("either codes or query")
    end
  end

  describe "get_goal_set_outline limits" do
    it "refuses full texts for large selections" do
      stub_api("/onderwijsdoelen/filters/LO_V2_0", body: fixture("filters_LO_V2_0.json"))
      body = JSON.parse(fixture("onderwijsdoel_lo_wiskunde_4.json"))
      body["gegevens"]["member"] *= 50
      body["gegevens"]["totalItems"] = body["gegevens"]["member"].size
      stub_api("/onderwijsdoelen/onderwijsdoel", body: body.to_json)

      call_tool("get_goal_set_outline", params: { "level" => "lager", "text" => "full" })

      expect(json_response["error"]).to include("too many for text=full")
    end
  end

  describe "parameter validation" do
    it "rejects filters the class group API does not support for the level" do
      call_tool("search_class_groups", params: { "level" => "bao", "leerjaar" => ["1"] })
      expect(json_response["error"]).to include("Not available for level bao: leerjaar")

      call_tool("search_class_groups", params: { "level" => "so", "subject_codes" => ["1"] })
      expect(json_response["error"]).to include("subject_codes")
    end

    it "rejects row filters with per=institution" do
      call_tool("get_enrolment_counts", params: { "level" => "so", "per" => "institution", "location_numbers" => [1] })

      expect(json_response["error"]).to include("per=institution")
    end

    it "accepts only one value for single-value curriculum filters" do
      call_tool("search_training_paths", params: { "main_type" => "NOPE" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "API key contract" do
    it "requires a key even when the answer is cached" do
      stub_api("/instellingsgegevens/codelijst/v1/codelijst/net", body: fixture("codelijst_net.json"))
      call_tool("list_codes", params: { "list" => "net" })

      call_tool("list_codes", params: { "list" => "net" }, context: { "configuration" => {} })

      expect(json_response["code"]).to eq("NOT_CONFIGURED")
    end

    it "does not echo the request body on invalid JSON" do
      post "/call", '{"context":{"configuration":{"api_key":"secret-123"}', { "CONTENT_TYPE" => "application/json" }

      expect(last_response.body).not_to include("secret-123")
    end

    it "keeps the key out of inspect" do
      expect(Onderwijs::Client.new(api_key: "secret-123").inspect).not_to include("secret-123")
    end
  end

  describe "time budget" do
    it "stops before Dok's proxy timeout instead of starting new requests" do
      client = Onderwijs::Client.new(api_key: "k", time_budget: 0)

      expect { client.get("/x") }.to raise_error(Onderwijs::Error) { |e| expect(e.code).to eq("TIMEOUT") }
    end

    it "does not retry when too little time is left" do
      stub_request(:get, "#{SpecHelpers::BASE}/x").to_return(status: 503, body: "")
      client = Onderwijs::Client.new(api_key: "k", time_budget: 3)

      expect { client.get("/x") }.to raise_error(Onderwijs::Error) { |e| expect(e.code).to eq("HTTP_503") }
      expect(WebMock).to have_requested(:get, "#{SpecHelpers::BASE}/x").once
    end
  end

  describe "curriculum dossier extraction" do
    def docx(xml)
      buffer = Zip::OutputStream.write_buffer do |zip|
        zip.put_next_entry("word/document.xml")
        zip.write(xml)
      end
      Base64.strict_encode64(buffer.string)
    end

    it "keeps entities, tabs and empty paragraphs" do
      xml = '<w:document xmlns:w="w"><w:body><w:p><w:r><w:t>A &amp; B</w:t><w:tab/><w:t xml:space="preserve"> C</w:t></w:r></w:p>' \
            "<w:p/><w:p><w:r><w:t>D</w:t></w:r></w:p></w:body></w:document>"

      expect(Onderwijs::Curriculum.docx_text(docx(xml))).to eq("A & B\t C\n\nD")
    end

    it "rejects oversized documents before decoding" do
      huge = "A" * ((Onderwijs::Curriculum::MAX_DOCX_BYTES * 4 / 3) + 100)

      expect { Onderwijs::Curriculum.docx_text(huge) }.to raise_error(Onderwijs::Error, /too large/)
    end

    it "rejects documents whose text part is too large" do
      xml = "<w:document xmlns:w=\"w\"><w:body><w:p><w:r><w:t>#{'x' * (Onderwijs::Curriculum::MAX_XML_BYTES + 10)}</w:t></w:r></w:p></w:body></w:document>"

      expect { Onderwijs::Curriculum.docx_text(docx(xml)) }.to raise_error(Onderwijs::Error, /too large/)
    end
  end
end
