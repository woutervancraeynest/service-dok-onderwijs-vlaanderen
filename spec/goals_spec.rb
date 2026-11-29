require "spec_helper"

RSpec.describe "goal tools" do
  let(:goals_path) { "/onderwijsdoelen/onderwijsdoel" }

  before do
    stub_api("/onderwijsdoelen/filters/LO_V2_0", body: fixture("filters_LO_V2_0.json"))
    stub_api("/onderwijsdoelen/filters/SO_2DE_GRAAD_V2_1", body: fixture("filters_SO_2DE_GRAAD_V2_1.json"))
  end

  describe "search_minimumdoelen" do
    it "combines the framework's fixed filters with canonicalised user filters" do
      stub_api(goals_path, body: fixture("onderwijsdoel_lo_wiskunde_4.json"))

      call_tool("search_minimumdoelen", params: { "level" => "lager", "leerjaar" => "4DE LEERJAAR",
                                                  "vakdiscipline" => "wiskunde", "limit" => 6, "offset" => 6 })

      expect_requested(goals_path, {
                         "onderwijsniveau" => "Basisonderwijs", "bo_onderwijs_subniveau" => "Lager Onderwijs",
                         "versie" => "2.0", "leerjaar" => "4de leerjaar", "vakdiscipline" => "Wiskunde",
                         "paginanr" => "2", "rijen_per_pagina" => "6"
                       })
    end

    it "returns compact goals with plain text and paging" do
      stub_api(goals_path, body: fixture("onderwijsdoel_lo_wiskunde_4.json"))

      call_tool("search_minimumdoelen", params: { "level" => "lager", "vakdiscipline" => "Wiskunde", "limit" => 6 })

      goal = json_response["goals"].first
      expect(json_response).to include("framework" => "LO_V2_0", "total" => 122, "next_offset" => 6)
      expect(goal).to include("id" => 93_164, "code" => "2.1.1", "subject" => "Wiskunde",
                              "text" => "De leerlingen kennen paraat de splitsingen tot en met 10 [F].",
                              "titles" => ["Getallenkennis", "Natuurlijke getallen"],
                              "validity" => { "status" => "Geldig", "from" => "2025-09-01" })
      expect(goal["set"]).not_to include("  ")
    end

    it "lists allowed values for an invalid filter value without querying goals" do
      call_tool("search_minimumdoelen", params: { "level" => "lager", "vakdiscipline" => "Latijn" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
      expect(json_response["error"]).to include("Wiskunde")
      expect(WebMock).not_to have_requested(:get, /onderwijsdoel\?/)
    end

    it "rejects filters the framework does not offer" do
      call_tool("search_minimumdoelen", params: { "level" => "lager", "filters" => { "stroom" => "A-stroom" } })

      expect(json_response["error"]).to include("not available for LO_V2_0")
    end

    it "matches values regardless of dash style" do
      stub_api(goals_path, body: fixture("onderwijsdoel_lo_wiskunde_4.json"))

      call_tool("search_minimumdoelen", params: { "level" => "so_2de_graad",
                                                  "vlaamse_sleutelcompetentie" => "Wiskunde - natuurwetenschappen - technologie - STEM" })

      expect_requested(goals_path, { "vlaamse_sleutelcompetentie" => "Wiskunde – natuurwetenschappen – technologie – STEM",
                                     "so_graad" => "2de graad", "versie" => "2.1" })
    end

    it "requires a valid level" do
      call_tool("search_minimumdoelen", params: { "level" => "universiteit" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "returns an empty result when the API reports no data" do
      stub_api(goals_path, status: 404, body: fixture("onderwijsdoel_none.json"))

      call_tool("search_minimumdoelen", params: { "level" => "lager" })

      expect(json_response).to include("total" => 0, "goals" => [], "next_offset" => nil)
    end

    it "looks up codes within the selection" do
      body = JSON.parse(fixture("onderwijsdoel_lo_wiskunde_4.json"))
      body["gegevens"]["totalItems"] = body["gegevens"]["member"].size
      stub_api(goals_path, body: body.to_json)

      call_tool("search_minimumdoelen", params: { "level" => "lager", "codes" => ["2.1.2", "9.9.9"] })

      expect(json_response["goals"].map { |g| g["code"] }).to eq(["2.1.2"])
      expect(json_response["not_found"]).to eq(["9.9.9"])
      expect_requested(goals_path, { "rijen_per_pagina" => "1000" })
    end

    it "converts MathML in goal texts" do
      stub_api(goals_path, body: fixture("onderwijsdoel_frans_math.json"))

      call_tool("search_goals", params: { "query" => "breuken", "filters" => { "versie" => "2.0" } })

      expect(json_response["goals"].first["text"]).to include("de breuken 1/10 en 1/100")
    end
  end

  describe "search_goals" do
    it "accepts raw API filters without a framework" do
      stub_api(goals_path, body: fixture("onderwijsdoel_lo_wiskunde_4.json"))

      call_tool("search_goals", params: { "filters" => { "onderwijsniveau" => "Basisonderwijs", "versie" => "2.0" },
                                          "validity" => "Geldig" })

      expect_requested(goals_path, { "onderwijsniveau" => "Basisonderwijs", "versie" => "2.0", "geldig" => "Geldig" })
    end

    it "rejects unknown raw filters" do
      call_tool("search_goals", params: { "filters" => { "hack" => "x" } })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "requires some selection" do
      call_tool("search_goals")

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "rejects unknown frameworks" do
      call_tool("search_goals", params: { "framework" => "NOPE" })

      expect(json_response["error"]).to include("Unknown framework")
    end

    it "adds details with detail=full" do
      stub_api(goals_path, body: fixture("onderwijsdoel_lo_wiskunde_4.json"))

      call_tool("search_goals", params: { "framework" => "LO_V2_0", "detail" => "full", "limit" => 1 })

      expect(json_response["goals"].first).to include("version" => "2.0", "starting_points_id" => 6637)
    end
  end

  describe "get_goal_filters" do
    it "returns the fixed parameters and allowed values" do
      call_tool("get_goal_filters", params: { "level" => "lager" })

      expect(json_response["fixed_parameters"]).to eq("onderwijsniveau" => "Basisonderwijs",
                                                      "bo_onderwijs_subniveau" => "Lager Onderwijs", "versie" => "2.0")
      leerjaar = json_response["filters"].find { |f| f["parameter"] == "leerjaar" }
      expect(leerjaar["values"]).to include("4de leerjaar", "6de leerjaar")
    end
  end

  describe "list_goal_frameworks" do
    it "lists levels and frameworks without an API call" do
      call_tool("list_goal_frameworks", context: { "configuration" => {} })

      expect(json_response["minimum_goal_levels"].first).to include("level" => "kleuter", "framework" => "KO_V2_0")
      expect(json_response["frameworks"].size).to eq(Onderwijs::Frameworks::LIST.size)
    end
  end

  describe "get_goal_set_outline" do
    before do
      body = JSON.parse(fixture("onderwijsdoel_lo_wiskunde_4.json"))
      body["gegevens"]["totalItems"] = body["gegevens"]["member"].size
      stub_api(goals_path, body: body.to_json)
    end

    it "builds a heading tree per goal set" do
      call_tool("get_goal_set_outline", params: { "level" => "lager", "vakdiscipline" => "Wiskunde" })

      set = json_response["sets"].first
      expect(set).to include("set_id" => 3406, "subject" => "Wiskunde", "goal_count" => 6, "starting_points_id" => 6637)
      top = set["outline"].first
      expect(top["title"]).to eq("Getallenkennis")
      expect(top["children"].first["title"]).to eq("Natuurlijke getallen")
      expect(top["children"].first["goals"].first).to include("code" => "2.1.1")
    end

    it "returns codes only with text=none" do
      call_tool("get_goal_set_outline", params: { "level" => "lager", "text" => "none" })

      expect(json_response.dig("sets", 0, "outline", 0, "children", 0, "goals", 0)).to eq("2.1.1")
    end

    it "refuses selections that are too large" do
      body = JSON.parse(fixture("onderwijsdoel_lo_wiskunde_4.json"))
      body["gegevens"]["totalItems"] = 5000
      stub_api(goals_path, body: body.to_json)

      call_tool("get_goal_set_outline", params: { "level" => "lager" })

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end
  end

  describe "get_goal_starting_points" do
    it "returns the sections as plain text" do
      stub_api("/onderwijsdoelen/uitgangspunten/6637", body: fixture("uitgangspunten_6637.json"))

      call_tool("get_goal_starting_points", params: { "id" => 6637 })

      expect(json_response["sections"].first["type"]).to eq("Uitgangspunten")
      expect(json_response["sections"].first["text"]).to start_with("Visie op het vak wiskunde")
    end

    it "reports unknown ids" do
      stub_api("/onderwijsdoelen/uitgangspunten/1", status: 404, body: "{}")

      call_tool("get_goal_starting_points", params: { "id" => 1 })

      expect(json_response["code"]).to eq("NOT_FOUND")
    end
  end
end
