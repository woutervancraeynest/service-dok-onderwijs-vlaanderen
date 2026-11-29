require "spec_helper"

RSpec.describe "school tools" do
  let(:instelling_path) { "/instellingsgegevens/instelling/v2/instelling" }
  let(:locatie_path) { "/instellingsgegevens/instellingslocatie/v1/instellingslocatie" }

  describe "search_schools" do
    it "maps filters and paging to the Instelling API" do
      stub_api(instelling_path, body: fixture("instelling_list.json"))

      call_tool("search_schools", params: {
                  "name" => "tovertuin", "levels" => %w[BAO SO], "networks" => ["1"], "postcodes" => "9100,9160",
                  "board_numbers" => [113_969], "special_needs" => false, "changed_since" => "20261101",
                  "limit" => 2, "offset" => 4
                })

      expect_requested(instelling_path, {
                         "zoek_instelling_naam" => "tovertuin", "filter_instelling_niveau" => "BAO,SO",
                         "filter_instelling_net" => "1", "filter_instelling_postcode" => "9100,9160",
                         "filter_instelling_bestuur" => "113969", "filter_instelling_buitengewoon" => "false",
                         "zoek_instelling_gewijzigd_sinds" => "2026-11-01", "page" => "3", "size" => "2"
                       })
    end

    it "returns compact schools with paging info" do
      stub_api(instelling_path, body: fixture("instelling_list.json"))

      call_tool("search_schools", params: { "name" => "tovertuin", "limit" => 2 })

      school = json_response["schools"].first
      expect(json_response).to include("total" => 5, "offset" => 0, "limit" => 2, "returned" => 2, "next_offset" => 2)
      expect(school).to include("number" => 976, "level" => "BAO", "network" => "Gemeenschapsonderwijs",
                                "address" => "Slachthuisstraat 68, 9100 Sint-Niklaas")
      expect(school["board"]).to eq("number" => 113_969, "name" => "GO! scholengroep Waasland")
      expect(school).not_to have_key("email")
    end

    it "adds contact details with detail=contact" do
      stub_api(instelling_path, body: fixture("instelling_list.json"))

      call_tool("search_schools", params: { "detail" => "contact" })

      expect(json_response["schools"].first).to include("email" => "directie@detovertuin.be",
                                                        "directors" => ["Cindy DE MULDER"])
    end

    it "rejects an offset that is not a multiple of limit" do
      call_tool("search_schools", params: { "limit" => 20, "offset" => 5 })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "rejects unknown levels without calling the API" do
      call_tool("search_schools", params: { "levels" => ["XYZ"] })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
      expect(WebMock).not_to have_requested(:get, /onderwijs/)
    end

    it "rejects invalid dates" do
      call_tool("search_schools", params: { "changed_since" => "2026-02-31" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "passes API validation errors on" do
      stub_api(instelling_path, status: 400, body: fixture("error_400_instelling.json"))

      call_tool("search_schools", params: { "postcodes" => ["x"] })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
      expect(json_response["error"]).to include("filter_instelling_niveau")
    end
  end

  describe "get_school" do
    it "returns the full profile and locations" do
      stub_api("#{instelling_path}/976", body: fixture("instelling_976.json"))
      stub_api(locatie_path, query: { "filter_instelling_nummer" => "976" }, body: fixture("instellingslocatie_976.json"))

      call_tool("get_school", params: { "number" => 976, "include" => ["locations"] })

      expect(json_response["school"]).to include("number" => 976, "full_name" => "GO! Basisschool De Tovertuin Sint-Niklaas",
                                                 "main_structure" => ["Gewoon kleuteronderwijs", "Gewoon lager onderwijs"],
                                                 "coordinates" => { "latitude" => 51.17339, "longitude" => 4.14272 })
      expect(json_response["locations"].first).to include("location_number" => 1, "kind" => "Vestiging")
    end

    it "reports an unknown institution" do
      stub_api("#{instelling_path}/123", status: 404, body: "")

      call_tool("get_school", params: { "number" => 123 })

      expect(json_response["code"]).to eq("NOT_FOUND")
    end

    it "requires a number" do
      call_tool("get_school")

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "export_schools" do
    it "returns rows matching the columns" do
      stub_api(instelling_path, body: fixture("instelling_list.json"))

      call_tool("export_schools", params: { "levels" => ["BAO"], "limit" => 2 })

      columns = json_response["columns"]
      row = json_response["rows"].first.then { |r| columns.zip(r).to_h }
      expect(row).to include("number" => 976, "postcode" => "9100", "board_number" => 113_969,
                             "email" => "directie@detovertuin.be", "phones" => "0499 88 84 03")
      expect(json_response["rows"].map(&:size).uniq).to eq([columns.size])
    end

    it "caps the page size at 250" do
      call_tool("export_schools", params: { "limit" => 1000 })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "search_school_locations and get_school_location" do
    it "searches sites" do
      stub_api(locatie_path, body: fixture("instellingslocatie_976.json"))

      call_tool("search_school_locations", params: { "institution_numbers" => [976], "kinds" => ["VESTIGING"] })

      expect_requested(locatie_path, { "filter_instelling_nummer" => "976", "filter_instellingslocatie_soort" => "VESTIGING" })
      expect(json_response["locations"].first["address"]).to eq("Slachthuisstraat 68, 9100 Sint-Niklaas")
    end

    it "gets one site" do
      stub_api("#{locatie_path}/976/1", body: fixture("instellingslocatie_976_1.json"))

      call_tool("get_school_location", params: { "institution_number" => 976, "location_number" => 1 })

      expect(json_response["location"]).to include("institution_number" => 976, "postcode" => "9100")
    end

    it "rejects unsafe teaching place codes" do
      call_tool("get_school_location", params: { "institution_number" => 1, "location_number" => 1, "teaching_place_code" => "../x" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "list_codes" do
    it "returns and caches a code list" do
      stub = stub_api("/instellingsgegevens/codelijst/v1/codelijst/net", body: fixture("codelijst_net.json"))

      call_tool("list_codes", params: { "list" => "net" })
      call_tool("list_codes", params: { "list" => "net", "query" => "vrij" })

      expect(json_response["codes"]).to eq([{ "code" => "2", "description" => "Vrij gesubsidieerd onderwijs" }])
      expect(stub).to have_been_requested.once
    end

    it "rejects unknown lists" do
      call_tool("list_codes", params: { "list" => "nope" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end
end
