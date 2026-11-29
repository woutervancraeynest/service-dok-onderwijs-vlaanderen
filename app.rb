require "sinatra/base"
require "json"

require_relative "lib/tools/schools"
require_relative "lib/tools/offer"
require_relative "lib/tools/goals"
require_relative "lib/tools/curriculum"

class DokService < Sinatra::Base
  TOOLS = {
    "search_schools" => Tools::SearchSchools,
    "get_school" => Tools::GetSchool,
    "export_schools" => Tools::ExportSchools,
    "search_school_locations" => Tools::SearchSchoolLocations,
    "get_school_location" => Tools::GetSchoolLocation,
    "list_codes" => Tools::ListCodes,
    "school_pupils_by_grade" => Tools::SchoolPupilsByGrade,
    "get_enrolment_counts" => Tools::GetEnrolmentCounts,
    "search_class_groups" => Tools::SearchClassGroups,
    "list_school_offer" => Tools::ListSchoolOffer,
    "search_adult_education_offer" => Tools::SearchAdultEducationOffer,
    "list_school_years" => Tools::ListSchoolYears,
    "list_goal_frameworks" => Tools::ListGoalFrameworks,
    "get_goal_filters" => Tools::GetGoalFilters,
    "search_minimumdoelen" => Tools::SearchMinimumdoelen,
    "search_goals" => Tools::SearchGoals,
    "get_goal_set_outline" => Tools::GetGoalSetOutline,
    "get_goal_starting_points" => Tools::GetGoalStartingPoints,
    "search_study_programmes" => Tools::SearchStudyProgrammes,
    "get_study_programme" => Tools::GetStudyProgramme,
    "get_curriculum_dossier" => Tools::GetCurriculumDossier,
    "search_professional_qualifications" => Tools::SearchProfessionalQualifications,
    "get_professional_qualification" => Tools::GetProfessionalQualification,
    "search_training_paths" => Tools::SearchTrainingPaths,
    "get_training_path" => Tools::GetTrainingPath
  }.freeze

  set :show_exceptions, false
  set :host_authorization, { permitted_hosts: [] }

  get "/health" do
    "OK"
  end

  post "/call" do
    content_type :json
    data = JSON.parse(request.body.read)
    tool_name = data["tool"]
    handler = TOOLS[tool_name]

    return { error: "Unknown tool: #{tool_name.to_s[0, 100]}", code: "UNKNOWN_TOOL" }.to_json unless handler

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = handler.call(params: data.fetch("params", {}), context: data.fetch("context", {}))
    elapsed = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    $stdout.puts "[CALL] #{tool_name} project=#{data.dig('context', 'project_id')} #{elapsed}ms#{" error=#{result[:code]}" if result[:error]}" unless settings.test?
    result.to_json
  rescue JSON::ParserError
    status 400
    { error: "Invalid JSON request body", code: "INVALID_REQUEST" }.to_json
  rescue StandardError => e
    $stderr.puts "[ERROR] #{tool_name}: #{e.class}: #{e.message}"
    $stderr.puts e.backtrace.first(5).join("\n")
    { error: "Internal error: #{e.class}" }.to_json
  end

  run! if app_file == $0
end
