# Operations

All commands run from the project root.

## Databases

The app and scripts use one of two databases:

- `local` (the default): the ignored file `output/clothes_app_local.duckdb`.
- `motherduck`: `choco_trail.clothes_app`, which requires `MOTHERDUCK_TOKEN`.

The running app chooses with `CLOTHES_APP_DATABASE_TARGET`. Initialize or
update a database's schema with:

```sh
Rscript scripts/initialize_database.R --local   # local
Rscript scripts/initialize_database.R           # MotherDuck
```

The initializer applies `db/schema.sql`, is safe to re-run, and preserves
settings, catalog rows, and history. It prints the schema objects and the
settings row so you can confirm the result.

## Secrets

`MOTHERDUCK_TOKEN` is the only secret. Keep it in `.Renviron` (copied from
`.Renviron.example`, no quotes) locally and in the content variables on Connect
Cloud. Never put it in Git, `manifest.json`, application code, or shared logs.
The connection exposes it under the extension's lowercase `motherduck_token`
name only while attaching, then restores the prior environment.

## Change the wardrobe

Edit the `data` tab of the `clothing_items` Google Sheet. Columns and allowed
values are in [`data-contract.md`](data-contract.md). Keep `item_id` permanent,
and set items inactive rather than deleting rows.

Preview, review the counts, and then publish from an interactive R session:

```r
source("scripts/publish_catalog.R")
publish_catalog(target = "motherduck")
publish_catalog(target = "motherduck", write = TRUE)
```

Use `target = "local"` to publish to the local database instead. The preview
validates the Sheet, generates outfits, and compares them with the published
catalog without writing. The write stages both catalog tables and commits them
in one transaction. The production app sees the new catalog without a
deployment.

## Deploy a code change

Connect Cloud content settings:

- Repository `ChocoTrail/clothes_app`, branch `main`, primary file `app.R`
- Automatic publish on push enabled; default runtime and worker settings
- Variables: `MOTHERDUCK_TOKEN` (secret) and
  `CLOTHES_APP_DATABASE_TARGET=motherduck`

For a change:

1. Run `Rscript tests/testthat.R` and check the app locally.
2. If runtime files under `R/` or `www/`, or runtime packages, changed, run
   `Rscript scripts/write_manifest.R`. It writes `manifest.json` from the
   active `rv` library and an explicit runtime file list.
3. Review `git status` and the diff, then commit and push to `main`.
4. Watch the Connect Cloud build until the new commit is active.

If a change alters the database schema, decide whether the schema or the code
must go first so the deployed app keeps working in between, and run the
initializer against MotherDuck at that point.

After deploying, check the standalone public URL on a phone: the ready state,
weather persistence, persistence after a refresh, rerolling, the wear-date
dialog, history, images, and layout. Avoid recording production wear events
that did not happen.

## Add the app to an iPhone Home Screen

Open the standalone app URL in Safari, tap Share, choose **Add to Home
Screen**, turn on **Open as Web App** if shown, and tap **Add**. Safari uses
`www/brand/apple-touch-icon.png`. If an older shortcut exists, remove it and
add the site again so Safari fetches the current icon.

## Troubleshooting

- **The deployed app shows local or empty state:** confirm
  `CLOTHES_APP_DATABASE_TARGET=motherduck` in the content variables, then
  republish.
- **MotherDuck connection fails:** confirm `MOTHERDUCK_TOKEN` is present and
  current.
- **A Connect Cloud package build fails:** regenerate `manifest.json` from the
  locked `rv` environment, commit, and push.
- **A catalog change is missing:** run the MotherDuck preview, inspect the
  counts, then run the write.
- **A deployment fails:** no database reset is needed. Fix the issue locally,
  rerun the tests, and push again.
- **Local data looks wrong:** confirm the database target. Re-running the
  initializer is safe. Delete the local DuckDB file only for a deliberate full
  reset.
