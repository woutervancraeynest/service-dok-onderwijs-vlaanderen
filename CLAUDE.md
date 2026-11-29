# Onderwijs Vlaanderen Dok Service

Dok Service (Sinatra + Puma) that exposes the public APIs of the Onderwijs API-portaal
(https://onderwijs-api-portaal.vlaanderen.be) to Dok agents: institution data (scholen,
vestigingen, codelijsten) and onderwijsdoelen (minimumdoelen, eindtermen). Built after the
template in `dok/docker/service-template` and the conventions of `service-dok-meta4books`.

## Rules

- Stateless and read-only. The only state is `Onderwijs::Cache`: an in-memory TTL cache for public
  reference data (code lists, goal filters). Never cache per-project data or anything containing the key.
- The API key travels in the `x-api-key` header. Never log URLs with keys, request headers or raw
  responses; never put the key in error messages or tool output.
- Every tool returns bounded output: list tools page with `limit`/`offset`/`next_offset`
  (offset must be a multiple of limit because the API pages by page number).
- Validate parameters before calling the API and return `INVALID_PARAMS` without a network call.
  Goal filter values are validated against the framework's allowed values (filters API).
- Keep read timeouts below Dok's 30 s proxy timeout. Full-text goal search (`zoek`) takes ~8 s.
- `manifest.json` and `DokService::TOOLS` must list the same tools; level/code-list enums in the manifest
  must equal the constants in code (enforced by `spec/app_spec.rb`). Manifest < 100 KB.

## API facts (verified against production, Nov 2026)

- One host: `https://onderwijs.api.vlaanderen.be`; no test environment. Every API needs a key.
- Instellingsgegevens APIs: `page`/`size` paging (size up to 99999 works), envelope
  `{meta: {total_elements}, content: [...]}`, delta filter `zoek_*_gewijzigd_sinds`, multi-values comma-separated,
  400 errors as `{uitzonderingen: [{diagnose, annotaties}]}`. Instelling v3 exists but is undocumented; we use v2.
- Onderwijsdoelen: `paginanr`/`rijen_per_pagina` (1000 works), JSON-LD envelope `gegevens.member/totalItems`,
  **404 `NO_DATA_FOUND` means an empty result**. Goal texts are HTML with MathML (`Onderwijs::HtmlText`).
- Minimumdoelen: BaO uses `versie=2.0` with types "Te bereiken minimumdoelen op populatieniveau/individueel niveau"
  (lager per vakdiscipline, 4de/6de leerjaar). SO uses `versie=2.1` with type "Eindtermen"/"Specifieke eindtermen".
- Inschrijvingsaantal: BaO class groups are per leerjaar (kleuter as one group); ~10% of SO enrolment codes of past
  years are no longer in the class group catalogue (also not via the detail endpoint) → "Overig" bucket.
  Without `filter_schooljaar` only the latest year is returned. The catalogue has hardly any history (2025 works, 2023 and older are empty).
- Kwalificaties & Curriculum APIs page with `pagenr`/`size`; 404 bodies are `{uitzonderingen: [...]}`.
  Beroepskwalificaties has no text search (we index all ~600, `size=1000`, ~7 s). Curriculum dossiers are base64
  .docx files, only for some structuuronderdeel details. Opleidingstraject details embed a base64 JPG (never return it).
- `/onderwijsdoelen/filters/{code}` gives the fixed parameters (`vaste_filters`) and allowed filter values per
  framework; see `Onderwijs::Frameworks`.

## Architecture

- `app.rb` — Sinatra endpoint dispatching tool calls.
- `lib/onderwijs/client.rb` — HTTP client, one retry on 429/502/503/504, error mapping.
- `lib/onderwijs/school.rb` — Instelling/Instellingslocatie normalization and export columns.
- `lib/onderwijs/goal.rb`, `html_text.rb`, `frameworks.rb` — goal normalization, HTML/MathML → text, frameworks.
- `lib/onderwijs/offer.rb` — offer/enrolment paths, class group catalogue (cached), grade bucketing.
- `lib/onderwijs/curriculum.rb` — structuuronderdelen, beroepskwalificaties (cached index), opleidingstrajecten,
  .docx text extraction (rubyzip) for curriculum dossiers.
- `lib/onderwijs/cache.rb` — TTL cache for public reference data; concurrent misses for one key load once.
- `lib/tools/` — tool handlers; `base.rb` holds parameter parsing, paging and error handling.
- `docs/specs/` — OpenAPI specs of all 16 catalogue APIs (reference for later phases).
- `spec/fixtures/` — real API responses (public data, no keys).
- `script/live_call` — call a tool against production with the key from `.env.test`.

## Verification

```bash
bundle exec rspec
script/live_call search_minimumdoelen '{"level":"lager","vakdiscipline":"Wiskunde","limit":2}'
```
