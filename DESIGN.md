# Clothes App Design

*A Choco Trail project*

## Problem

Choosing a work outfit each morning takes time and creates some decision fatigue. The app provides one suitable combination of a top, bottom, and shoes from a small personal wardrobe. Recommendations offer variety while avoiding recently worn tops and combinations that do not match. The app remembers which recommendations were confirmed as worn so future choices remain useful.

## Scope

Version one is a single-user R Shiny app hosted publicly on Posit Connect Cloud, deployed from the `main` branch of `ChocoTrail/clothes_app`. Its URL is not promoted and it has no application authentication. It provides a mobile-friendly morning decision screen, a wear-history view, a persistent warm/cold weather setting, rerolls, and confirmation of which recommendation was worn.

Version one does not manage laundry or temporary availability, use live weather or calendars, score favorites, plan future outfits, enforce bottom or shoe cooldowns, or edit the wardrobe inside Shiny.

## Brand and Visual Direction

The app follows the Choco Trail system documented in `../personal_brand/brand-guide/choco-trail-brand-essentials.md` and `../personal_brand/output/pdf/choco-trail-brand-guide.pdf`.

The interface expresses quiet rigor, restrained character, and plainspoken experimentation: warm, clear, dependable, and personally made rather than corporate. It avoids gradients, decorative animation, oversized display type, heavy shadows, excessive rounding, and ornamental use of status colors.

### Typography

- **Recursive Sans Linear** is the interface and body typeface, using weights 400 and 500 with `CASL 0`, `MONO 0`, `slnt 0`, and `CRSV 0.5`.
- **Azeret Mono** is reserved for timestamps, compact metadata, IDs, and tabular values.
- **Mina Bold** appears only inside the approved wordmark.

Both interface fonts load from Google Fonts. Self-hosting can be reconsidered if that proves unreliable.

### Color tokens

| Token | Hex | App use |
|---|---|---|
| River Stone Paper | `#F4F3EF` | Page background |
| Ink | `#22292B` | Primary text and high-emphasis structure |
| Surface | `#E5E9E6` | Outfit cards, history rows, and quiet panels |
| Border | `#C1C9C5` | Dividers, card edges, and inactive controls |
| Muted | `#5F6969` | Nonessential supporting text only |
| Current Turquoise | `#2F6F73` | Primary action, links, focus, and selected states |
| Current Soft | `#DCE8E7` | Selected-control and information backgrounds |
| Comet Dust | `#8B5E62` | Rare expressive detail; never a competing primary action |
| Success | `#42634A` / `#E1E8DE` | Confirmed saves and completed wear actions |
| Warning | `#7A5B22` / `#EEE4CF` | Conditions requiring attention |
| Cinder Red | `#A24E3F` / `#F0DCD8` | Errors and destructive meaning only |

Neutrals carry most of the interface. Color is always paired with text, an icon, a border, or another non-color cue.

### Shape, spacing, and identity

- Surfaces use a 3-pixel corner radius; controls use 4 pixels. Cards are flat, with borders rather than shadows.
- Spacing follows a 4, 8, 12, 16, 24, and 32 pixel rhythm.
- Pills are limited to genuine filters or statuses, such as the warm/cold selector.
- Interactive targets are about 44 by 44 CSS pixels.
- Keyboard focus uses Current Turquoise with a separating Paper gap. Body links are Current Turquoise and underlined.
- The approved Ink horizontal lockup sits quietly in the footer at no less than 180 CSS pixels wide. The approved favicon is used at smaller sizes, and a 180-by-180 PNG export of it is the Apple touch icon. Brand assets in `www/brand/` are copied from the personal-brand repository and never edited or redrawn.
- The app uses the existing clothing photography directly, with no decorative or stock imagery.

## Architecture

The Google spreadsheet [`clothing_items`](https://docs.google.com/spreadsheets/d/1bJhNJWLV1vdM4jDoC6T2lUOMbBhPdkywE5tSejeauN0/edit?gid=0#gid=0) (`data` tab) is the editable catalog. A manually run R publisher validates it, generates every top-bottom-shoes combination, applies compatibility rules, and publishes the result to MotherDuck. The publisher updates catalog tables only; it never replaces settings or recommendation history.

The MotherDuck database is `choco_trail` and the application schema is `clothes_app`. The Shiny app reads eligible outfits from that schema and writes the weather mode and recommendation events back to it. Clothing images stay at public Google Drive URLs in the browser-safe `https://lh3.googleusercontent.com/d/FILE_ID=w1200` form, because Drive share pages and download redirects cannot be embedded reliably.

`MOTHERDUCK_TOKEN` is the only secret. It is supplied through local and Connect Cloud environment configuration and is never committed, sent to the browser, or logged. `CLOTHES_APP_DATABASE_TARGET` (`local` or `motherduck`, default `local`) selects the database. Other non-secret constants live in `R/config.R`. The publisher authenticates to the private Sheet through interactive `googlesheets4` OAuth; Google credentials are never deployed.

```mermaid
flowchart LR
    Sheet["Google Sheet<br/>clothing_items / data"]
    Publisher["Manual R publisher<br/>validate, combine, apply rules"]
    Database["MotherDuck<br/>catalog, settings, recommendations"]
    Images["Google Drive<br/>public image URLs"]
    App["R Shiny app<br/>Posit Connect Cloud"]
    User["User"]

    Sheet --> Publisher
    Publisher --> Database
    Database <--> App
    Images --> App
    User <--> App
```

## Source Data

The `data` tab contains exactly these columns:

| Column | Meaning |
|---|---|
| `item_id` | Permanent, unique lowercase underscore-separated slug that is never reused |
| `item_name` | Name displayed in the app |
| `category` | `top`, `bottom`, or `shoes` |
| `color` | One manually selected compatibility color |
| `season` | `all`, `warm`, or `cold` |
| `img_url` | Public browser-safe Google image URL |
| `active` | Long-term inclusion toggle |

An inactive item remains in the catalog and history but cannot be recommended. Items are made inactive rather than deleted so past recommendations keep valid references. Colors used by compatibility rules must be stored consistently (for example `black`, `darkblue`, `gray`, `khaki`, `silver`); multicolored items still receive one chosen compatibility color.

## Weather Filtering

The weather setting is `warm` or `cold`. It defaults to `warm` and persists until changed.

| Item `season` | Warm mode | Cold mode |
|---|---:|---:|
| `all` | Eligible | Eligible |
| `warm` | Eligible | Not eligible |
| `cold` | Not eligible | Eligible |

Changing to the other mode invalidates any active recommendation and returns to the ready state. Selecting the current mode is a no-op.

## Compatibility

The publisher generates the Cartesian product of all tops, bottoms, and shoes, retains every combination, and marks each as compatible or incompatible with an exclusion reason. Each outfit ID is the ordered top, bottom, and shoes item IDs joined with `--`; the three item-ID columns are also unique together.

The rules are:

- A black top cannot be worn with a dark-blue bottom.
- A silver or gray top cannot be worn with a khaki or gray bottom.
- Gray shoes cannot be worn with a khaki bottom.
- A purple top cannot be worn with a French roast bottom.

Rules live in `scripts/lib/compatibility.R`, not in the Sheet or the running app. New rules are added and tested there before the catalog is republished.

## Recommendation Flow

1. Every visit starts on the ready state. **Choose my outfit** creates and saves a recommendation, or reveals the one already active.
2. Refreshing or reopening the app keeps the same active recommendation.
3. **Give me another** marks the current recommendation as rerolled and saves a replacement in the same selection cycle.
4. **I wore this** opens a date dialog defaulting to today's Pacific date. Today or an earlier date is allowed; the server rejects future dates. Saving marks the recommendation worn on that date and completes the cycle; canceling leaves it active.
5. The next recommendation is generated only when requested.

A day off requires no action: recommendations advance through confirmed wear events, not calendar time.

```mermaid
stateDiagram-v2
    [*] --> NoActive
    NoActive --> Active: Choose outfit
    Active --> Rerolled: Give me another
    Rerolled --> Active: Save replacement
    Active --> Worn: I wore this
    Active --> SeasonInvalidated: Change weather mode
    Worn --> NoActive
    SeasonInvalidated --> NoActive
```

## Selection Algorithm

1. Start with compatible outfits whose three items are active and eligible for the weather mode.
2. Exclude tops from the last six worn outfits, ordered by wear date (ties broken by recommendation ID), regardless of the weather mode they were worn in. The length is `recommendation_cooldown` in `R/config.R`.
3. If nothing remains, reduce the cooldown one step at a time, down to zero.
4. Choose an eligible top uniformly at random, then one of its bottom-and-shoes combinations. Choosing the top first keeps tops with more combinations from appearing more often.

The effective cooldown is fixed when a cycle begins and reused for every reroll in that cycle. A reroll first removes combinations already shown in the cycle whenever an unseen one remains; once every eligible combination has been shown, the full set is available again. Rerolled suggestions never affect recency. If no outfit exists even at zero cooldown, the app shows an error.

The app reads the current catalog whenever it generates a recommendation. Publishing a catalog does not invalidate an active recommendation, but newly inactive or incompatible outfits cannot appear afterwards.

## Data Model

All objects are defined in `db/schema.sql`; field-level details are in `docs/data-contract.md`.

- **`clothing_items`**: the published Sheet rows plus publication metadata.
- **`outfits`**: one generated row per combination, with compatibility, exclusion reason, and publication metadata. Incompatible and disabled combinations remain for history.
- **`recommendations`**: one row per displayed recommendation, with its cycle, outfit, publication, weather mode, effective cooldown, status (`active`, `rerolled`, `worn`, or `season_invalidated`), creation time, and `worn_on` date (present only for `worn`). Each row snapshots the displayed item names and image URLs so later catalog edits do not rewrite history.
- **`app_settings`**: a singleton row with the weather mode, the active-recommendation pointer, a state version, and an update timestamp.
- **`wear_history`**: a view of worn recommendations, avoiding a second writable history table.

## State Correctness

`app_settings.active_recommendation_id` is the source of truth for the single active recommendation. Choosing, rerolling, confirming, and changing weather each run in one transaction that updates both the recommendation rows and this pointer. Each transition supplies the state version and active recommendation it started from; if either has changed, nothing is written and the app reloads the current state. Repeated or stale actions are therefore safe and never create a second active recommendation. Disabling buttons during writes is a user-interface courtesy, not the correctness mechanism.

`db/schema.sql` is idempotent and there is no migration ledger. A future structural change needs its own one-time migration, run and then removed once every database has been upgraded.

## Catalog Publication

Publication is manual and separate from the app:

1. Read and validate the `data` tab (columns, unique IDs, categories, colors, seasons, URLs, and active values).
2. Generate every outfit and apply compatibility rules.
3. Compare with the published catalog. Stop if a published item disappeared (it should be restored with `active = FALSE`) or changed category.
4. Preview counts. On a write, stage both tables and update the catalog in one transaction under a new publication ID.
5. Leave `recommendations` and `app_settings` untouched.

## User Interface

The bslib interface prioritizes phone use while remaining readable on desktop. It has a warm/cold control, a Today view with one card each for the top, bottom, and shoes, and a History view of collapsible, date-labeled cards showing the saved items. Cards stack on narrow screens and sit side by side on wider ones.

**I wore this** is the Current Turquoise primary action; **Give me another** uses a quieter outlined treatment. The weather control shows selection with Current Soft, an outline, and text rather than unrelated warm or cool colors. Messages are direct and calm, such as "Your choice was saved." Buttons are disabled during writes, focus stays visible, and narrow layouts and text enlargement must not clip or scroll horizontally.

The header leads with the project name. A small footer right-aligns the Ink horizontal lockup without accompanying text.

## Dependencies and Deployment

The project uses R 4.6.1 with `rv` (`rproject.toml`, `rv.lock`) managing a project-local library. Direct dependencies are Shiny, bslib, focused tidyverse packages, DBI, DuckDB, googlesheets4, testthat, and rsconnect.

Connect Cloud does not read `rv.lock`; it deploys from `manifest.json`, which `scripts/write_manifest.R` generates from the active library and an explicit list of runtime files. Activation files, libraries, credentials, tests, publishing scripts, and image working files are excluded. Connect Cloud republishes automatically on pushes to `main`.

## Testing

Tests use temporary local DuckDB databases and fixtures, never production data. They cover catalog validation, compatibility rules, eligibility, the cooldown and reroll rules, state transitions including stale and failed actions, and publication safety. Add a test only for behavior that existing tests do not already cover.

Visual and mobile behavior is checked manually against the deployed app.

## Alternatives Not Chosen

- A local-only database would be simpler, but MotherDuck persistence is an explicit learning goal.
- Editing MotherDuck directly bypasses catalog validation.
- A Parquet handoff adds another possible source of truth without a current need.
- Managing clothing inside Shiny adds substantial UI work outside the morning-decision goal.
- Keeping compatibility rules in the running app makes publication harder to validate.
- Choosing directly from outfit rows unfairly favors tops with more combinations.
- Weighted preference scoring is harder to explain and unnecessary for version one.
- A strict cooldown can produce no candidates; progressive fallback always leaves a path forward.
- Calendar-bound recommendations mishandle holidays and days off.
- Storing or bundling images, or authenticating to Drive, adds unnecessary complexity.
- A separate writable wear-history table would duplicate recommendation state.
- `renv` is established, but learning `rv` is an explicit project goal.
