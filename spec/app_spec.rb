require "spec_helper"

RSpec.describe DokService do
  let(:manifest) { JSON.parse(File.read(File.join(__dir__, "..", "manifest.json"))) }

  describe "GET /health" do
    it "returns 200 OK" do
      get "/health"

      expect(last_response.status).to eq(200)
      expect(last_response.body).to eq("OK")
    end
  end

  describe "POST /call" do
    it "returns an error for an unknown tool" do
      call_tool("unknown_tool")

      expect(json_response["error"]).to include("Unknown tool")
    end

    it "returns 400 for invalid JSON" do
      post "/call", "not json", { "CONTENT_TYPE" => "application/json" }

      expect(last_response.status).to eq(400)
    end

    it "requires an API key" do
      call_tool("search_schools", context: { "configuration" => {} })

      expect(json_response["code"]).to eq("NOT_CONFIGURED")
    end

    it "rejects params that are not an object" do
      call_tool("search_schools", params: ["x"])

      expect(json_response["code"]).to eq("INVALID_PARAMS")
    end

    it "hides internal exception messages" do
      allow(Tools::SearchSchools).to receive(:call).and_raise(RuntimeError, "secret detail")
      allow($stderr).to receive(:puts)

      call_tool("search_schools")

      expect(json_response["error"]).to eq("Internal error: RuntimeError")
    end
  end

  describe "manifest" do
    it "lists every tool in TOOLS and nothing else" do
      expect(described_class::TOOLS.keys).to match_array(manifest["tools"].map { |t| t["name"] })
    end

    it "stays below Dok's 100 KB manifest limit" do
      expect(File.size(File.join(__dir__, "..", "manifest.json"))).to be < 100_000
    end

    it "stores the API key encrypted" do
      expect(manifest.dig("configuration", "api_key", "type")).to eq("password")
    end

    it "marks every tool read-only" do
      expect(manifest["tools"].map { |t| t.dig("annotations", "read_only_hint") }).to all(be(true))
    end

    it "offers the same minimum-goal levels as the code" do
      levels = Onderwijs::Frameworks::MINIMUM_GOAL_LEVELS.keys
      %w[search_minimumdoelen get_goal_filters get_goal_set_outline].each do |name|
        tool = manifest["tools"].find { |t| t["name"] == name }
        expect(tool.dig("input_schema", "properties", "level", "enum")).to eq(levels)
      end
    end

    it "offers the same umbrella names as the code" do
      %w[search_schools export_schools].each do |name|
        tool = manifest["tools"].find { |t| t["name"] == name }
        expect(tool.dig("input_schema", "properties", "umbrellas", "items", "enum")).to eq(Tools::SchoolFilters::UMBRELLAS.keys)
      end
    end

    it "only marks parameters required that exist" do
      manifest["tools"].each do |tool|
        required = tool.dig("input_schema", "required") || []
        expect(required - tool.dig("input_schema", "properties").keys).to be_empty, tool["name"]
      end
    end

    it "offers the same code lists as the code" do
      tool = manifest["tools"].find { |t| t["name"] == "list_codes" }
      expect(tool.dig("input_schema", "properties", "list", "enum")).to eq(Tools::ListCodes::LISTS)
    end
  end
end
