require "spec_helper"

RSpec.describe Onderwijs::Client do
  subject(:client) { described_class.new(api_key: SpecHelpers::API_KEY) }

  let(:path) { "/instellingsgegevens/codelijst/v1/codelijst/net" }

  it "sends the key as x-api-key header, never in the query" do
    stub_api(path, body: fixture("codelijst_net.json"))

    client.get(path)

    expect(WebMock).to have_requested(:get, "#{SpecHelpers::BASE}#{path}").with(headers: { "x-api-key" => "test-key" })
  end

  it "joins arrays with commas and drops empty values" do
    stub_api("/x", body: "{}")

    client.get("/x", { a: %w[1 2], b: nil, c: [], d: "", e: false })

    expect(WebMock).to have_requested(:get, "#{SpecHelpers::BASE}/x?a=1,2&e=false")
  end

  it "maps 401 to UNAUTHORIZED" do
    stub_api(path, status: 401, body: '{"title":"Unauthorized"}')

    expect { client.get(path) }.to raise_error(Onderwijs::Error) { |e| expect(e.code).to eq("UNAUTHORIZED") }
  end

  it "turns instellingsgegevens 400 diagnostics into INVALID_PARAMS" do
    stub_api(path, status: 400, body: fixture("error_400_instelling.json"))

    expect { client.get(path) }.to raise_error(Onderwijs::Error) do |e|
      expect(e.code).to eq("INVALID_PARAMS")
      expect(e.message).to include("filter_instelling_niveau (XYZ)")
    end
  end

  it "returns nil for 404 when allowed" do
    stub_api(path, status: 404, body: fixture("onderwijsdoel_none.json"))

    expect(client.get(path, {}, allow_not_found: true)).to be_nil
  end

  it "retries once on 503" do
    stub_request(:get, "#{SpecHelpers::BASE}#{path}")
      .to_return({ status: 503, body: "" }, { status: 200, body: fixture("codelijst_net.json") })

    expect(client.get(path).size).to eq(4)
  end

  it "reports 429 as RATE_LIMITED without retrying" do
    stub_api(path, status: 429, body: "")

    expect { client.get(path) }.to raise_error(Onderwijs::Error) { |e| expect(e.code).to eq("RATE_LIMITED") }
    expect(WebMock).to have_requested(:get, "#{SpecHelpers::BASE}#{path}").once
  end

  it "maps timeouts to TIMEOUT" do
    stub_request(:get, "#{SpecHelpers::BASE}#{path}").to_timeout

    expect { client.get(path) }.to raise_error(Onderwijs::Error) { |e| expect(e.code).to eq("TIMEOUT") }
  end

  it "maps invalid JSON to INVALID_RESPONSE" do
    stub_api(path, body: "<html>")

    expect { client.get(path) }.to raise_error(Onderwijs::Error) { |e| expect(e.code).to eq("INVALID_RESPONSE") }
  end

  it "never puts the key in error messages" do
    stub_api(path, status: 500, body: "")

    expect { client.get(path) }.to raise_error(Onderwijs::Error) { |e| expect(e.message).not_to include("test-key") }
  end
end

RSpec.describe Onderwijs::HtmlText do
  it "converts paragraphs, lists, links and MathML to plain text" do
    html = "<p>Breuken <math><mfrac><mi>1</mi><mn>10</mn></mfrac></math> en&nbsp;<math><msup><mi>a</mi><mn>2</mn></msup></math></p>" \
           "<ul><li>een</li><li>twee</li></ul><a href=\"https://x.be/a.pdf\">Pdf</a>"

    expect(described_class.convert(html)).to eq("Breuken 1/10 en a^2\n\n- een\n- twee\nPdf (https://x.be/a.pdf)")
  end

  it "truncates to max_length" do
    expect(described_class.convert("<p>abcdefghij</p>", max_length: 5)).to eq("abcd…")
  end
end
