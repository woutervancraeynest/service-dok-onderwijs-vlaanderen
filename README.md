# service-dok-onderwijs-vlaanderen

Dok Service that gives agents access to the official data of the Flemish education department via the
[Onderwijs API-portaal](https://onderwijs-api-portaal.vlaanderen.be/apis): schools and their sites,
code lists and the official onderwijsdoelen (minimumdoelen, eindtermen).

Typical uses for a book distributor:

- **Prospecting / customer data** — find schools by region, network, umbrella, board or school community,
  with email, phone, website and directors.
- **Syncing** — `export_schools` returns a flat table; with `changed_since` only the changes.
- **Mapping books to goals** — `search_minimumdoelen` and `get_goal_set_outline` per level, grade and subject.

## Tools (v0.1)

| Tool | Purpose |
|---|---|
| `search_schools` | Search institutions (filters: name, municipality, province, postcode, level, network, koepel, bestuur, scholengemeenschap, changed since) |
| `get_school` | Full institution profile, optionally with its sites |
| `export_schools` | Flat column/row export for CRM syncs |
| `search_school_locations` / `get_school_location` | Vestigingsplaatsen and lesplaatsen |
| `list_codes` | Official code lists (net, instellingstype, hoofdstructuur, studierichting, …) |
| `list_goal_frameworks` | Goal frameworks and minimum-goal levels |
| `get_goal_filters` | Allowed filters and values per framework/level |
| `search_minimumdoelen` | Current minimum goals per level (kleuter, lager, secundair per graad) |
| `search_goals` | All onderwijsdoelen, including older versions, DKO, VWO |
| `get_goal_set_outline` | Heading tree of a goal set with codes and short texts |
| `get_goal_starting_points` | Uitgangspunten of a goal set |

See [SERVICE_SPEC.md](SERVICE_SPEC.md) for parameters, output and error codes and
[DOK_SETUP.md](DOK_SETUP.md) for registration in Dok.

## Roadmap

- **v0.2** — Onderwijsaanbod (BAO/SO/DKO/VWO) and Inschrijvingsaantallen, with `school_pupils_by_grade`
  (pupils per leerjaar/studierichting per school) for print-run estimates.
- **v0.3** — Structuuronderdelen, Beroepskwalificaties and Opleidingstrajecten.

## Development

```bash
bundle install
bundle exec rspec
cp .env.test.example .env.test   # add ONDERWIJS_API_KEY (never commit it)
script/live_call search_schools '{"name":"Sint-Jozef","detail":"contact","limit":3}'
```

Docker:

```bash
docker build -t dok-svc-onderwijs-vlaanderen .
docker run --rm -p 8080:8080 dok-svc-onderwijs-vlaanderen
curl localhost:8080/health
```

Data: Vlaamse Overheid, Modellicentie Gratis Hergebruik v1.0.
