#!/usr/bin/env bash
set -Eeuo pipefail

repo_root="$(git rev-parse --show-toplevel)"
task_root="${MCL03C_TASK_ROOT:-${RUNNER_TEMP:-/tmp}/mclogiora-mcl03c-upgrade}"
wp_env_prefix="${MCL03C_WP_ENV_PREFIX:-$task_root/wp-env-tools}"
wp_env_version="${MCL03C_WP_ENV_VERSION:-12.4.1}"
wp_core_version="${MCL03C_WP_CORE_VERSION:-7.1}"
wp_env_home="${WP_ENV_HOME:-$task_root/wp-env-home}"
export WP_ENV_HOME="$wp_env_home"
historical_101_commit="35da688fbd173457bcf6ede0fb4349b666830315"
historical_101_tree="4ad5e38438770c19262ec98baf7a6340438cb345"
historical_102_sha256="e8e58a9114f30d2849308eee6134d5b4dfd667f51e8bd975d23d1cb1e1f5694c"
official_102_url="https://downloads.wordpress.org/plugin/mclogiora.1.0.2.zip"

if [[ -e "$task_root" ]]; then
  echo "Task result directory already exists; refusing to overwrite it: $task_root" >&2
  exit 2
fi
mkdir -p "$task_root"
chmod 700 "$task_root"

packages="$task_root/packages"
results="$task_root/results"
env_project="$task_root/wp-env-project"
historical_101="$packages/historical-source-1.0.1/mclogiora"
historical_102="$packages/historical-package-1.0.2/mclogiora"
current_package="$packages/current-source-package/mclogiora"
active_plugin="$task_root/active-installation/mclogiora"
mkdir -p "$historical_101" "$historical_102" "$current_package" "$active_plugin" "$results" "$env_project"
chmod 700 "$packages" "$results" "$env_project"

wp_env="$wp_env_prefix/node_modules/.bin/wp-env"
cleanup() {
  local original_status=$?
  trap - EXIT
  if [[ -x "$wp_env" && -f "$env_project/.wp-env.json" ]]; then
    local stop_status=0
    ( cd "$env_project" && "$wp_env" stop ) >"$results/wp-env-stop.log" 2>&1 || stop_status=$?
    if [[ $stop_status -ne 0 ]]; then
      echo "wp-env stop returned $stop_status; see $results/wp-env-stop.log" >&2
      if [[ $original_status -eq 0 ]]; then original_status=$stop_status; fi
    else
      echo "Task-specific wp-env containers stopped; named volumes were not removed." >>"$results/wp-env-stop.log"
    fi
  fi
  exit "$original_status"
}
trap cleanup EXIT

if [[ ! -x "$wp_env" ]]; then
  mkdir -p "$wp_env_prefix"
  npm --prefix "$wp_env_prefix" install --no-save --no-package-lock "@wordpress/env@$wp_env_version" >"$results/npm-install.log" 2>&1
fi
if [[ ! -x "$wp_env" ]]; then
  echo "wp-env executable was not installed at the task-scoped prefix." >&2
  exit 1
fi

python3 "$repo_root/tools/validate-release-metadata.py" >"$results/release-metadata-validation.log"
current_version="$(python3 - "$repo_root" <<'PYV'
import re
import sys
from pathlib import Path
root = Path(sys.argv[1])
plugin = (root / "mclogiora.php").read_text()
readme = (root / "readme.txt").read_text()
header = re.search(r"(?m)^\s*\*\s*Version:\s*([^\s*]+)", plugin)
stable = re.search(r"(?m)^Stable tag:\s*([^\s]+)", readme)
if not header or not stable or header.group(1) != stable.group(1):
    raise SystemExit("Validated plugin header and stable tag do not agree.")
print(header.group(1))
PYV
)"
printf '%s\n' "$current_version" >"$results/current-version.txt"

git -C "$repo_root" cat-file -e "$historical_101_commit^{commit}"
actual_tree="$(git -C "$repo_root" rev-parse "$historical_101_commit^{tree}")"
if [[ "$actual_tree" != "$historical_101_tree" ]]; then
  echo "The historical 1.0.1 source tree differs from the verified immutable tree." >&2
  exit 1
fi
git -C "$repo_root" archive --format=tar --prefix=mclogiora/ "$historical_101_commit" >"$results/mclogiora-1.0.1-source.tar"
sha256sum "$results/mclogiora-1.0.1-source.tar" >"$results/mclogiora-1.0.1-source.tar.sha256"
tar -xf "$results/mclogiora-1.0.1-source.tar" -C "$packages/historical-source-1.0.1"
python3 - "$historical_101" "1.0.1" <<'PYH1'
import re,sys
from pathlib import Path
root=Path(sys.argv[1]); expected=sys.argv[2]
plugin=(root/"mclogiora.php").read_text(); readme=(root/"readme.txt").read_text()
header=re.search(r"(?m)^\s*\*\s*Version:\s*([^\s*]+)",plugin)
stable=re.search(r"(?m)^Stable tag:\s*([^\s]+)",readme)
if not header or not stable or header.group(1)!=expected or stable.group(1)!=expected:
    raise SystemExit("The immutable historical source is not version "+expected)
print("verified historical source version",header.group(1),"stable tag",stable.group(1))
PYH1
(
  cd "$packages/historical-source-1.0.1/mclogiora"
  find . -type f -print0 | sort -z | xargs -0 sha256sum
) >"$results/mclogiora-1.0.1-files.sha256"

historical_102_zip="$results/mclogiora.1.0.2.official.zip"
curl --fail --location --retry 3 --silent --show-error "$official_102_url" --output "$historical_102_zip"
printf '%s  %s\n' "$historical_102_sha256" "$historical_102_zip" | sha256sum --check -
unzip -q "$historical_102_zip" -d "$packages/historical-package-1.0.2"
python3 - "$historical_102" "1.0.2" <<'PYH2'
import re,sys
from pathlib import Path
root=Path(sys.argv[1]); expected=sys.argv[2]
plugin=(root/"mclogiora.php").read_text(); readme=(root/"readme.txt").read_text()
header=re.search(r"(?m)^\s*\*\s*Version:\s*([^\s*]+)",plugin)
stable=re.search(r"(?m)^Stable tag:\s*([^\s]+)",readme)
if not header or not stable or header.group(1)!=expected or stable.group(1)!=expected:
    raise SystemExit("The downloaded official historical package is not version "+expected)
print("verified WordPress.org historical package version",header.group(1),"stable tag",stable.group(1))
PYH2
sha256sum "$historical_102_zip" >"$results/mclogiora.1.0.2.official.zip.sha256"
(
  cd "$packages/historical-package-1.0.2/mclogiora"
  find . -type f -print0 | sort -z | xargs -0 sha256sum
) >"$results/mclogiora-1.0.2-files.sha256"

git -C "$repo_root" archive --format=tar --prefix=mclogiora/ HEAD >"$results/current-source-package.tar"
tar -xf "$results/current-source-package.tar" -C "$packages/current-source-package"
sha256sum "$results/current-source-package.tar" >"$results/current-source-package.tar.sha256"
python3 - "$current_package" "$current_version" <<'PYC'
import re,sys
from pathlib import Path
root=Path(sys.argv[1]); expected=sys.argv[2]
plugin=(root/"mclogiora.php").read_text(); readme=(root/"readme.txt").read_text()
header=re.search(r"(?m)^\s*\*\s*Version:\s*([^\s*]+)",plugin)
stable=re.search(r"(?m)^Stable tag:\s*([^\s]+)",readme)
if not header or not stable or header.group(1)!=expected or stable.group(1)!=expected:
    raise SystemExit("The current source package does not match validated release metadata.")
print("verified current candidate package",header.group(1),"stable tag",stable.group(1))
PYC
(
  cd "$current_package"
  find . -type f -print0 | sort -z | xargs -0 sha256sum
) >"$results/current-source-package-files.sha256"

cp -a "$historical_101/." "$active_plugin/"
node - "$env_project/.wp-env.json" "$active_plugin" "$repo_root" "$wp_core_version" <<'NODE'
const fs = require("fs");
const path = require("path");
const [file, active, repo, coreVersion] = process.argv.slice(2);
const port = Number(process.env.MCL03C_WP_PORT || 28997);
const testsPort = Number(process.env.MCL03C_WP_TESTS_PORT || 28998);
const config = {
  core: "https://wordpress.org/wordpress-" + coreVersion + ".zip",
  port,
  testsPort,
  mappings: {
    "wp-content/plugins/mclogiora": active,
    "wp-content/mclogiora-ci-tests": path.join(repo, "tests", "Support")
  }
};
fs.writeFileSync(file, JSON.stringify(config, null, 2) + "\n", { mode: 0o600 });
NODE
chmod 600 "$env_project/.wp-env.json"

run_wp() {
  local name="$1"
  shift
  if ! ( cd "$env_project" && "$wp_env" run cli wp "$@" ) >"$results/$name.log" 2>&1; then
    echo "WP-CLI command failed: $name" >&2
    tail -n 80 "$results/$name.log" >&2
    return 1
  fi
}

core_version="$(cd "$env_project" && "$wp_env" start --update 2>&1 | tee "$results/wp-env-start.log" >/dev/null && "$wp_env" run cli wp core version)"
if [[ "$core_version" != "$wp_core_version" ]]; then
  echo "Expected WordPress $wp_core_version, received: $core_version" >&2
  exit 1
fi
printf '%s\n' "$core_version" >"$results/wordpress-core-version.txt"

assert_wp_plugin_version() {
  local label="$1"
  local expected="$2"
  local output_file="$results/wp-plugin-version-$label.log"
  if ! ( cd "$env_project" && "$wp_env" run cli wp plugin get mclogiora --field=version ) >"$output_file" 2>&1; then
    echo "Could not read the active plugin header version for $label." >&2
    tail -n 80 "$output_file" >&2
    return 1
  fi
  local match_count
  match_count="$(grep -Fxc "$expected" "$output_file" || true)"
  if [[ "$match_count" != "1" ]]; then
    echo "Expected active package $label to report exactly one version line $expected." >&2
    tail -n 30 "$output_file" >&2
    return 1
  fi
  printf '%s\n' "$expected" >"$results/wp-plugin-version-$label.txt"
}

run_wp activate-historical-1.0.1 plugin activate mclogiora
assert_wp_plugin_version historical-1.0.1 1.0.1
run_wp assert-historical-1.0.1 eval-file wp-content/mclogiora-ci-tests/mcl03c-upgrade-assertions.php

run_wp seed-legacy-fixtures option update mclogiora_suggestion_key_openai synthetic-openai-fixture --quiet
run_wp seed-legacy-fixtures-anthropic option update mclogiora_suggestion_key_anthropic synthetic-anthropic-fixture --quiet
run_wp seed-legacy-fixtures-gemini option update mclogiora_suggestion_key_gemini synthetic-gemini-fixture --quiet
run_wp seed-legacy-fixtures-model option update mclogiora_suggestion_model_openai synthetic-model-fixture --quiet
run_wp seed-legacy-fixtures-provider option update mclogiora_suggestions_provider synthetic-provider-fixture --quiet
run_wp seed-preserved-settings option update mclogiora_suggestion_key_deepl synthetic-preserved-value --quiet
run_wp seed-preservation-sentinel option update mclogiora_mcl03c_preservation_sentinel synthetic-preservation-sentinel --quiet
run_wp seed-current-version option update mclogiora_mcl03c_expected_current_version "$current_version" --quiet

find "$active_plugin" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
cp -a "$packages/historical-package-1.0.2/mclogiora/." "$active_plugin/"
assert_wp_plugin_version historical-1.0.2 1.0.2
run_wp assert-upgrade-to-1.0.2 eval-file wp-content/mclogiora-ci-tests/mcl03c-upgrade-assertions.php

find "$active_plugin" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
cp -a "$current_package/." "$active_plugin/"
assert_wp_plugin_version current-candidate "$current_version"
run_wp assert-current-upgrade eval-file wp-content/mclogiora-ci-tests/mcl03c-upgrade-assertions.php
run_wp deactivate-current plugin deactivate mclogiora --quiet
run_wp reactivate-current plugin activate mclogiora --quiet
run_wp assert-current-reactivation eval-file wp-content/mclogiora-ci-tests/mcl03c-upgrade-assertions.php

cat >"$results/qualification-summary.txt" <<EOF
WordPress core: $core_version
Historical source: 1.0.1 at commit $historical_101_commit (tree $historical_101_tree)
Official historical package: 1.0.2 at $official_102_url (SHA-256 $historical_102_sha256)
Validated current candidate: $current_version (derived from validated plugin header and stable tag)
Assertions: historical installation, legacy cleanup, settings preservation, current upgrade, activation, public API, schema version, and schema idempotency after reactivation
Results directory: $results
EOF
echo "Historical package upgrade qualification passed. Results: $results"
