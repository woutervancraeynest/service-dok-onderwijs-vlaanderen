# Dok setup

## API key

Request a free key at https://onderwijs-api-portaal.vlaanderen.be/contact/aanvraag-apikey
(one key per application; use a separate personal key for local testing).

## Register the service (admin)

1. Tag a version in https://github.com/woutervancraeynest/service-dok-onderwijs-vlaanderen, e.g. `v0.1.0`.
2. In Dok admin → Services, create a service:
   - Name: `onderwijs-vlaanderen` (tools become `onderwijs-vlaanderen.search_schools`, …)
   - Git URL: `https://github.com/woutervancraeynest/service-dok-onderwijs-vlaanderen.git`
   - Version: the tag
   - Manifest: the contents of `manifest.json`
3. Move it through review → approved → published.

No OAuth configuration is needed.

## Project setup

1. Install and enable the service in the project.
2. Enter the API key in the service settings (`api_key`, stored encrypted).
3. Smoke test from the agent:
   - `onderwijs-vlaanderen.search_schools` with `{"name": "Sint-Jozef", "detail": "contact", "limit": 3}`
   - `onderwijs-vlaanderen.search_minimumdoelen` with `{"level": "lager", "leerjaar": "4de leerjaar", "vakdiscipline": "Wiskunde", "limit": 3}`

`UNAUTHORIZED` means the key is missing or invalid.
