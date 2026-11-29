require "rack/test"
require "rspec"
require "webmock/rspec"

ENV["RACK_ENV"] = "test"
ENV.delete("ONDERWIJS_API_URL")

require_relative "../app"

WebMock.disable_net_connect!

module SpecHelpers
  API_KEY = "test-key".freeze
  BASE = "https://onderwijs.api.vlaanderen.be".freeze

  def fixture(name)
    File.read(File.join(__dir__, "fixtures", name))
  end

  def context_with_key
    { "project_id" => 1, "configuration" => { "api_key" => API_KEY } }
  end

  def stub_api(path, query: nil, body: "{}", status: 200)
    request = stub_request(:get, %r{\A#{Regexp.escape(BASE + path)}(\?.*)?\z})
    request = request.with(headers: { "x-api-key" => API_KEY })
    request = request.with(query: hash_including(query)) if query
    request.to_return(status: status, body: body, headers: { "Content-Type" => "application/json" })
  end

  def expect_requested(path, query)
    expect(WebMock).to have_requested(:get, %r{\A#{Regexp.escape(BASE + path)}(\?.*)?\z}).with(query: hash_including(query))
  end

  def json_response
    JSON.parse(last_response.body)
  end
end

RSpec.configure do |config|
  config.include Rack::Test::Methods
  config.include SpecHelpers

  config.before do
    Onderwijs::Cache.clear
    allow_any_instance_of(Onderwijs::Client).to receive(:sleep)
  end

  def app
    DokService
  end

  def call_tool(tool, params: {}, context: context_with_key)
    post "/call", { tool: tool, params: params, context: context }.to_json, { "CONTENT_TYPE" => "application/json" }
  end
end
