# Contributing Guide

## Prerequisites

This guide assumes you are on macOS and have homebrew installed.

Install docker:

```shell
brew install --cask docker
```

Install Python 3. We recommend using [uv](https://docs.astral.sh/uv/#installation) to manage
Python and Python virtual environments:

```shell
curl -LsSf https://astral.sh/uv/install.sh | sh
uv python install 3.12 --default --preview
uv venv .venv/
source .venv/bin/activate
uv sync
```

Install Ruby. We recommend using `rbenv` to manage Ruby versions:

```shell
brew install rbenv
rbenv install 3.4.2
rbenv local 3.4.2
eval "$(rbenv init - zsh)"
```

Confirm `ruby -v` is 3.4.2 and `which ruby` is under `~/.rbenv` (not `/usr/bin/ruby`). Then install Bundler and gems **without** `sudo` (sudo targets macOS system Ruby 2.6):

```shell
gem install bundler
rbenv rehash
bundle install
```

## CLI

We use [Task](https://taskfile.dev) as the project CLI.

List commands with `task` or `task --list`:

```shell
$ task
task: Available tasks for this project:
* default:       list all tasks
* build:         build docker image
* run:           run docker image in interactive mode
* serve:         serve jekyll site
* update:        update Ruby dependencies locally (requires bundler)
```

## Snapshot refresh (GitHub Actions)

The homepage widgets read committed `_data` JSON. There is no machine crontab. Each snapshot workflow under [`.github/workflows/`](.github/workflows/) is the schedule: GitHub Actions starts it on a hosted `ubuntu-latest` runner (`on.schedule` cron in that YAML), then the job commits and pushes if the file changed. Those commits use `GITHUB_TOKEN`, which does not start other `push` workflows, so [`.github/workflows/jekyll-gh-pages.yml`](.github/workflows/jekyll-gh-pages.yml) also listens for `workflow_run` after the snapshot jobs and the Dependabot alert remediation job and rebuilds the site. Inspect or run workflows from the repo **Actions** tab (`workflow_dispatch` for a one-off). GitHub may delay or skip scheduled jobs on idle public repos.

## Dependabot alert remediation (GitHub Actions)

Open Dependabot alerts are patched by [`.github/workflows/remediate-dependabot-alerts.yml`](.github/workflows/remediate-dependabot-alerts.yml) (`15 7 * * *`, 07:15 UTC daily) via [`scripts/remediate_dependabot_alerts.sh`](scripts/remediate_dependabot_alerts.sh). Hosted Dependabot bundler jobs have been timing out, and Dependabot security updates are off, so weekly version-update PRs are not closing these alerts. The job reads open alerts, runs `bundle lock --update` for each patched Ruby gem with the repo Bundler, rebuilds Jekyll, and commits `Gemfile.lock` if it changed. That commit uses `GITHUB_TOKEN`, so Pages rebuilds through the same `workflow_run` path as the snapshot jobs. The job fails if an alert is outside RubyGems, has no patched version, or Bundler cannot reach the patched version.

## Lichess ratings snapshot

The homepage Blitz/Rapid charts read [`_data/lichess-rating-history.json`](_data/lichess-rating-history.json), refreshed by [`.github/workflows/lichess-ratings-snapshot.yml`](.github/workflows/lichess-ratings-snapshot.yml) (`0 0,6,12,18 * * *`, every 6 hours UTC). The widget's **as of** date is snapshot `fetched_at` (when GitHub Actions pulled Lichess), not the last rated game. Jekyll inlines that file at build time; the browser never calls Lichess. Lichess only computes rating history for authenticated API calls, so the workflow uses a personal access token.

`LICHESS_TOKEN` is a **GitHub Actions repo secret only**. It is not a local env var and is **not** required for `task serve`: Jekyll needs the committed `_data` snapshot. If that file is missing, the widget fails immediately instead of querying Lichess.

1. Create a token at [lichess.org/account/oauth/token](https://lichess.org/account/oauth/token) (no special scopes required).
2. Add it as the repo secret `LICHESS_TOKEN` (Settings → Secrets and variables → Actions).
3. Run **Snapshot Lichess rating history** once from the Actions tab, then the 4×/day GitHub Actions schedule keeps it fresh.

## Last.fm top-charts snapshot

The homepage artists/albums/tracks lists read [`_data/lastfm_top.json`](_data/lastfm_top.json), refreshed by [`.github/workflows/lastfm-top-snapshot.yml`](.github/workflows/lastfm-top-snapshot.yml) (`30 6 * * *`, 06:30 UTC daily) via [`scripts/fetch_lastfm_top.py`](scripts/fetch_lastfm_top.py) for Last.fm's `3month` window (shown as last 90 days). The widget's **as of** date is snapshot `fetched_at`. Jekyll inlines that file at build time; the browser never calls Last.fm. Chart methods need an API key but not a user session or shared secret. The snapshot drops the placeholder artist `ID`.

`LASTFM_API_KEY` is a **GitHub Actions repo secret**. For a local refresh, export it and run `python3 scripts/fetch_lastfm_top.py`. It is **not** required for `task serve`: Jekyll needs the committed `_data` snapshot. If that file is missing, the widget shows an error instead of querying Last.fm.

1. Create an API account at [last.fm/api/account/create](https://www.last.fm/api/account/create) (callback URL unused).
2. Add the key as the repo secret `LASTFM_API_KEY` (Settings → Secrets and variables → Actions).
3. Run **Snapshot Last.fm top charts** once from the Actions tab, then the daily GitHub Actions schedule keeps it fresh.

## Update Ruby dependencies

```shell
bundle update
```
