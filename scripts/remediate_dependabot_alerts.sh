#!/usr/bin/env bash
# Patch Ruby gems named in open Dependabot alerts, then rebuild Jekyll.
# Hosted Dependabot bundler jobs have been timing out; this uses the repo Bundler.
set -euo pipefail

if [ -z "${GITHUB_REPOSITORY:-}" ]; then
  echo "GITHUB_REPOSITORY is not set" >&2
  exit 1
fi

if [ -z "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ]; then
  echo "GH_TOKEN or GITHUB_TOKEN is not set" >&2
  exit 1
fi

alerts_json="$(
  gh api --paginate --slurp "repos/${GITHUB_REPOSITORY}/dependabot/alerts?state=open&per_page=100" \
    | jq 'add // []'
)"

unsupported="$(
  jq -r '
    [.[] | select(.dependency.package.ecosystem != "rubygems")
      | "\(.number) \(.dependency.package.ecosystem) \(.dependency.package.name)"]
    | unique
    | .[]
  ' <<<"$alerts_json"
)"
if [ -n "$unsupported" ]; then
  echo "Open Dependabot alerts in ecosystems this job does not patch:" >&2
  echo "$unsupported" >&2
  exit 1
fi

unpatched="$(
  jq -r '
    [.[] | select(.dependency.package.ecosystem == "rubygems")
      | select(.security_vulnerability.first_patched_version.identifier == null)
      | "\(.number) \(.dependency.package.name)"]
    | unique
    | .[]
  ' <<<"$alerts_json"
)"
if [ -n "$unpatched" ]; then
  echo "Open Ruby Dependabot alerts have no patched version:" >&2
  echo "$unpatched" >&2
  exit 1
fi

alert_count="$(jq 'length' <<<"$alerts_json")"
if [ "$alert_count" -eq 0 ]; then
  echo "No open Dependabot alerts"
  exit 0
fi

mapfile -t gems < <(
  jq -r '
    [.[] | select(.dependency.package.ecosystem == "rubygems")
      | .dependency.package.name]
    | unique
    | .[]
  ' <<<"$alerts_json"
)

if [ "${#gems[@]}" -eq 0 ]; then
  echo "Open alerts exist but no RubyGems package names were found" >&2
  exit 1
fi

echo "Patching gems: ${gems[*]}"

for gem in "${gems[@]}"; do
  patched="$(
    jq -r --arg gem "$gem" '
      [.[] | select(.dependency.package.name == $gem)
        | .security_vulnerability.first_patched_version.identifier]
      | unique
      | if length == 1 then .[0]
        else error("gem \( $gem ) has multiple patched versions: \(join(", "))")
        end
    ' <<<"$alerts_json"
  )"

  echo "Updating ${gem} to at least ${patched}"
  original_lockfile="$(mktemp)"
  cp Gemfile.lock "$original_lockfile"
  bundle lock --update="$gem"

  # Bundler 4 rewrites unrelated platform gems on lock --update. Keep the
  # original lockfile and apply only this gem's version bump.
  ruby -rbundler -e '
    require "rubygems"
    original_path, gem_name = ARGV
    original = Bundler::LockfileParser.new(File.read(original_path))
    updated = Bundler::LockfileParser.new(Bundler.read_file("Gemfile.lock"))

    def spec_key(spec)
      [spec.name, spec.platform.to_s]
    end

    original_specs = original.specs.to_h { |spec| [spec_key(spec), spec] }

    updated.specs.each do |spec|
      next if spec.name == gem_name
      previous = original_specs[spec_key(spec)]
      if previous.nil?
        abort("bundle lock added #{spec.name} (#{spec.platform}); refusing unrelated lockfile changes")
      end
      if previous.version != spec.version
        abort("bundle lock changed #{spec.name} from #{previous.version} to #{spec.version}; refusing unrelated lockfile changes")
      end
      if previous.dependencies.map { |dep| [dep.name, dep.requirement.to_s] }.sort !=
         spec.dependencies.map { |dep| [dep.name, dep.requirement.to_s] }.sort
        abort("bundle lock changed dependencies of #{spec.name}; refusing unrelated lockfile changes")
      end
    end

    target_updated = updated.specs.select { |spec| spec.name == gem_name }
    abort("#{gem_name} is missing from Gemfile.lock after bundle lock") if target_updated.empty?

    target_updated.each do |spec|
      previous = original_specs[spec_key(spec)]
      abort("#{gem_name} (#{spec.platform}) is missing from the original lockfile") if previous.nil?
      if previous.dependencies.map { |dep| [dep.name, dep.requirement.to_s] }.sort !=
         spec.dependencies.map { |dep| [dep.name, dep.requirement.to_s] }.sort
        abort("#{gem_name} dependency requirements changed; refusing a version-only lockfile edit")
      end
    end

    File.write("Gemfile.lock", File.read(original_path))
    target_updated.each do |spec|
      previous = original_specs[spec_key(spec)]
      lock_id = lambda do |s|
        s.platform.to_s == "ruby" ? s.version.to_s : "#{s.version}-#{s.platform}"
      end
      old = "    #{spec.name} (#{lock_id.call(previous)})"
      new = "    #{spec.name} (#{lock_id.call(spec)})"
      lock = File.read("Gemfile.lock")
      abort("could not find #{old} in Gemfile.lock") unless lock.lines.any? { |line| line.chomp == old }
      File.write("Gemfile.lock", lock.sub(/^#{Regexp.escape(old)}$/, new))
    end
  ' "$original_lockfile" "$gem"
  rm -f "$original_lockfile"

  locked="$(
    ruby -rbundler -e '
      specs = Bundler::LockfileParser.new(Bundler.read_file("Gemfile.lock")).specs
      spec = specs.find { |s| s.name == ARGV[0] }
      abort("#{ARGV[0]} is missing from Gemfile.lock") unless spec
      puts spec.version
    ' "$gem"
  )"

  ruby -e '
    require "rubygems"
    locked = Gem::Version.new(ARGV[0])
    patched = Gem::Version.new(ARGV[1])
    if locked < patched
      abort("#{ARGV[2]} is #{locked} after bundle lock; need >= #{patched}")
    end
  ' "$locked" "$patched" "$gem"

  echo "${gem} is now ${locked}"
done

if git diff --quiet -- Gemfile.lock; then
  echo "Open alerts remain but Gemfile.lock did not change" >&2
  exit 1
fi

bundle install
bundle exec jekyll build
