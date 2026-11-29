# Service specification — onderwijs-vlaanderen

Dok contract: `GET /health` → `OK`; `POST /call` with `{tool, params, context}` → always HTTP 200 JSON.
Configuration: `context.configuration.api_key` (Onderwijs API-portaal key, `type: password`).
Optional env var `ONDERWIJS_API_URL` overrides the API host.

## Error codes

Errors are `{"error": "...", "code": "..."}`.

| Code | Meaning |
|---|---|
| `NOT_CONFIGURED` | No API key in the project's service settings |
| `INVALID_PARAMS` | Invalid parameter (checked locally, or rejected by the API with its diagnosis) |
| `NOT_FOUND` | Institution, site or starting points do not exist |
| `UNAUTHORIZED` | Key rejected (HTTP 401/403) |
| `RATE_LIMITED` | HTTP 429 (not retried) |
| `TIMEOUT` / `UNREACHABLE` | Network problems, or the call would exceed the 27 s time budget |
| `INVALID_RESPONSE` | Non-JSON or empty response, unreadable curriculum document |
| `HTTP_<status>` | Other HTTP errors (502/503/504 are retried once if enough time is left) |
| `UNKNOWN_TOOL` / `INVALID_REQUEST` | Unknown tool name / request body is not JSON (HTTP 400) |

Searches without results return an empty list, not an error (also where the API answers 404).
Every call checks the API key first, also when the answer comes from the cache.

## Time budget

One tool call shares one HTTP connection and a 27 s budget (Dok's proxy times out at 30 s). Requests get at most
20 s read time and never more than the remaining budget; when less than 1 s is left the tool stops with `TIMEOUT`.

## Paging

List tools accept `limit` and `offset` and return `total`, `offset`, `limit`, `returned` and `next_offset`
(`null` on the last page). `offset` must be a multiple of `limit`. An offset past the end returns an empty page
with the real `total`.

| Tool | Default / max limit |
|---|---|
| `search_schools`, `search_school_locations`, `search_study_programmes` | 20 / 100 |
| `export_schools` | 100 / 250 |
| `search_minimumdoelen`, `search_goals`, `search_class_groups`, `search_adult_education_offer`, `search_professional_qualifications`, `search_training_paths` | 25 / 100 |
| `get_enrolment_counts`, `list_school_offer` | 50 / 200 |

## School tools

Source: Instelling API v2 and Instellingslocatie API v1 (data refreshed 5× per week).

- `search_schools` → `schools[]`. `detail`:
  - `compact`: `number, name, level, type, address, province, network, umbrella{number,name}, board{…}, school_community{…}`
  - `contact`: + `email, phones[], website, directors[]`
  - `full`: everything of `get_school`
- `get_school` → `school` (full) and with `include: ["locations"]` → `locations[]`. Full adds `full_name`,
  address parts, `nis_code`, `main_location_number`, `main_structure[]`, `special_needs`, `recognition`,
  `philosophy`, `language_system`, `pedagogical_method`, `clb`, `learning_support_centre`, `boarding_school`,
  KBO numbers, dates, `last_changed`, `coordinates{latitude, longitude}`.
- `export_schools` → `columns[]` + `rows[][]` (fixed columns, see `Onderwijs::School::EXPORT_COLUMNS`).
  Multi-value cells (phones, directors, main structure) are joined with ` / `.
  Ended institutions disappear from the list; detect them by diffing or via `get_school`.
- `search_school_locations` / `get_school_location` → sites with `institution_number, location_number,
  teaching_place_code (VWO), name, kind, address, phones`; full adds main structures, KBO establishment number,
  coordinates and dates. Sites have no email address.
- `list_codes` → `codes[{code, description}]` (cached 24 h).

Koepels, besturen and scholengemeenschappen are institutions themselves: filter with their instellingsnummer.
Umbrella organisations can also be given by name with `umbrellas` (`katholiek` 61581, `go` 111311, `ovsg` 61705,
`pov` 61549, `oko` 146721, `steiner` 117986, `fopem` 117978, `ipco` 117697, `voop` 117689); all koepels are
`search_schools types=["700"]`. Name search only matches the short name (e.g. "Kat.Ond.Vla.").
With `municipality`, deelgemeenten are included unless `include_merged_municipalities` is false.
`get_school` adds `locations_truncated` / `offer_truncated` when more than 100 sites / 200 offer rows exist.

## Offer and enrolment tools

Sources: Onderwijsaanbod BAO/SO/DKO (v2) and VWO (v1), Inschrijvingsaantal BaO/SO/DKO/VWO (v1).
School years are written as their start year (2025 = 2025-2026). Enrolments are the verified counts of
1 February, since 2013, Dutch-language education only. The offer year switches to the next year on 15 June.

- `school_pupils_by_grade` (1-25 schools, levels default `bao`+`so`; without `school_year` each level's own latest
  enrolment year; a year without data for any level → `INVALID_PARAMS` naming the latest years) →
  `counted_on, schools[], no_data[]`. Per school (and level):
  `institution_number, institution_name, level, school_year, total, previous_total, by_grade[{grade, pupils, previous, change}]`,
  in SO also `by_programme[{graad, leerjaar, onderwijsvorm, studierichting, pupils, previous, change}]` (max 150 rows).
  Grades:
  - BaO: `Kleuteronderwijs`, `1ste`–`6de leerjaar`, `Buitengewoon kleuteronderwijs`, `Buitengewoon lager onderwijs`.
  - SO: `1ste`–`7de leerjaar` (regular full-time, graad 1-3), `BuSO OV4 Nde leerjaar`, `BuSO OV3 <fase>`,
    `BuSO OV1`/`OV2`, `Hoger beroepsonderwijs` (HBO5), `Onthaalklas anderstalige nieuwkomers` (OKAN),
    `Deeltijds beroepssecundair onderwijs (DBSO)`, `Leertijd (Syntra)`.
  - DKO: the class group name.
  - Class groups missing from the catalogue (of the enrolment year and the current year) are counted under
    `Overig (afgebouwde of onbekende klasgroepen)`.
  BaO methodescholen publish no class-group breakdown → `no_data`.
- `get_enrolment_counts` → `counts[{school_year, institution_number, institution_name, location_number, postcode,
  municipality, code, name, grade, pupils, male, female}]`; `per=institution` gives totals per institution and
  rejects row filters (locations, codes).
- `search_class_groups` → `class_groups[]` with names and code descriptions (graad, leerjaar, onderwijsvorm, finaliteit,
  studierichting, …, `structuuronderdeel`). Filters are level-specific codes (BaO has no `leerjaar`, DKO no
  `hoofdstructuur`, `subject_codes` is DKO only); others return `INVALID_PARAMS`.
- `list_school_offer` → `offer[]` organised groups per site, enriched from the catalogue with graad, leerjaar,
  onderwijsvorm, finaliteit and studierichting; `vwo` lists organised opleidingsvarianten.
- `search_adult_education_offer` → `items[]` (API fields, code objects flattened to their description) or `item` with `code`.
- `list_school_years` → `enrolment_years[]`, `offer_default_school_year`, `offer_max_school_year`.
- `get_school` `include: ["pupils"]` → `{school_year, total, previous_total, by_grade}`; `include: ["offer"]` → organised groups.

The class group catalogues (BaO 44, SO ~3000 groups) are loaded per school year and cached 24 h (SO ~3 s per
catalogue on first use).

## Goal tools

Source: Onderwijsdoelen API 1.0 and Onderwijsdoelen-filters API 1.0 (same data as onderwijsdoelen.be).

Frameworks (`Onderwijs::Frameworks::LIST`) are filter API codes such as `LO_V2_0`. Each framework fixes
parameters like `onderwijsniveau`, `bo_onderwijs_subniveau` and `versie`. The minimum-goal levels map to the
current frameworks:

| level | framework | goal types |
|---|---|---|
| `kleuter` / `lager` | `KO_V2_0` / `LO_V2_0` | Te bereiken minimumdoelen op populatieniveau / individueel niveau |
| `buitengewoon_kleuter` / `buitengewoon_lager` | `BKO_V2_0` / `BLO_V2_0` | idem + Na te streven minimumdoelen |
| `so_1ste_graad`, `so_2de_graad`, `so_3de_graad`, `so_7de_jaar` | `SO_*_V2_1` | Eindtermen, Specifieke eindtermen, … |
| `buso_ov4_*` | `BSO_*_OV4_V2_1` | idem |

Filters (`leerjaar`, `vakdiscipline`, `vlaamse_sleutelcompetentie`, `wetenschapsdomein`, `studierichting`,
`stroom`, `onderwijsdoel_type` or `filters{}`) are validated against the framework's allowed values
(case- and dash-insensitive) and sent in their official spelling. A string is one value; use arrays for more.
Values cannot contain commas (the API's value separator) and must be strings. `structuuronderdeel_groep_nummer`
(e.g. `G-0135` from `search_study_programmes`) is translated to the matching `studierichting` of the framework.
`search_goals` also accepts `level` and the shortcut filters.

- `search_minimumdoelen` / `search_goals` → `goals[]`:
  `id, code, text (plain), type, set, set_id, subject, structure, titles[] (heading path), validity{status, from, until}`.
  `detail=full` adds `voetnoot, memorie, uitbreiding_op_doelzin, woordenschat_richtinggevend, context, …,
  attitude, optional, knowledge[], version, starting_points_id, general_starting_points_id, structure_details`.
  With `codes` (max 100, not combined with `query`) the whole selection (max 3000 goals) is fetched and filtered;
  codes are unique only within a set. Max 200 goals are returned (`total_matches`, `truncated`).
- `get_goal_set_outline` → `sets[{set_id, set, subject, structure, type, version, starting_points_id, goal_count,
  outline[{title, children[], goals[]}], goals[] (goals without headings)}]`. Goals are `{code, id, text}` or plain
  codes. `text`: `none` (max 3000 goals), `short` (120 chars, max 1000), `full` (max 200); default `short`,
  or `none` above 300 goals. No `query`.
- `get_goal_starting_points` → `sections[{type, text}]` (max 20 000 chars in total; `truncated` when cut).
- `get_goal_filters` → `fixed_parameters`, `filters[{parameter, title, max_values, values[]}]` (cached 24 h).
- `list_goal_frameworks` → static list, no API call.

Full-text search (`query`) uses the API's `zoek` parameter and takes about 8 seconds.

## Curriculum and qualification tools

Sources: Structuuronderdelen 2.0, Beroepskwalificaties 2.1 and Opleidingstrajecten 1.0 (`pagenr`/`size` paging).

`graad`, `finaliteit` and `basisoptiecombinatie` (study programmes) and `main_type`, `subtype` (training paths) take
one value: the API ignores lists.

- `search_study_programmes` → `groups[{group_number, title, graad, finaliteit, programmes[{number, title, onderwijsvorm,
  studiedomein, discipline, duaal, aanloop, niche, stem, leerjaren[], start_date, end_date}]}]`.
  `group_number` (G-xxxx) is the `structuuronderdeel_groep_nummer` filter of the goal tools; SO class groups
  (`search_class_groups`) carry the programme `number` as `structuuronderdeel`.
- `get_study_programme` → `programme` with group, coefficient, systems, institution types, preparatory programmes and
  `details[{detail_number, version, status, dates, description, progression_profile, admission_requirements,
  professional_qualifications, training_paths, certificates, workplace}]` (texts plain, max 1500 chars).
- `get_curriculum_dossier` → `{detail_number, filename, total_chars, offset, next_offset, text}`. The API returns a
  base64 .docx; the service extracts the paragraph text with a streaming parser (document max 10 MB, text part
  max 5 MB, 25 000 chars per call). Only some programme
  versions (mainly recent duaal / 7th-year ones) have a dossier; others give `NOT_FOUND`.
- `search_professional_qualifications` searches a cached index of all qualifications (the API has no search; first
  load ~7 s, then 24 h cached). All query words must occur in title, number, synonyms or domains; titles with a word
  starting with each query word rank first, then other title matches, then synonym/domain matches. Withdrawn qualifications are hidden unless `include_withdrawn`.
- `get_professional_qualification` (`BK-0038-3`, or `BK-0038` for the latest recognised version; optional
  `partial_qualification`) → definition, summary, VKS level, domains, synonyms, ISCED, competences;
  `detail=full` adds skills, knowledge, context, autonomy and responsibility.
- `search_training_paths` / `get_training_path` → id, code, name, types, study area, linked beroepskwalificaties;
  detail adds description, duration, coherence, document names and `modules[{code, name, lesson_periods}]`
  (`detail=full`: content and competences). Embedded images and documents are not returned.
