#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_DIR="${ROOT_DIR}/.build/lint-tools/bin"

detect_lint_jobs() {
  if [[ -n "${CODEXBAR_LINT_JOBS:-}" ]]; then
    if [[ "${CODEXBAR_LINT_JOBS}" =~ ^[1-9][0-9]*$ ]]; then
      printf '%s\n' "${CODEXBAR_LINT_JOBS}"
      return 0
    fi
    printf 'ERROR: CODEXBAR_LINT_JOBS must be a positive integer (got %s)\n' "${CODEXBAR_LINT_JOBS}" >&2
    exit 2
  fi
  local cpus=4
  if command -v nproc >/dev/null 2>&1; then
    cpus="$(nproc 2>/dev/null || echo 4)"
  elif command -v sysctl >/dev/null 2>&1; then
    cpus="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
  fi
  if ! [[ "$cpus" =~ ^[1-9][0-9]*$ ]]; then
    cpus=4
  fi
  if ((cpus < 2)); then
    cpus=2
  elif ((cpus > 8)); then
    cpus=8
  fi
  printf '%s\n' "$cpus"
}

run_parallel_checks() {
  local max_jobs
  max_jobs="$(detect_lint_jobs)"

  if ((max_jobs == 1 || $# <= 1)); then
    local spec fn
    for spec in "$@"; do
      fn="${spec#*:}"
      "$fn"
    done
    return 0
  fi

  exec python3 -B - "${ROOT_DIR}/Scripts/lint.sh" "$max_jobs" "$@" <<'PY'
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import threading
import time

lint_script = sys.argv[1]
max_jobs = int(sys.argv[2])
specs = [tuple(item.split(":", 1)) for item in sys.argv[3:]]

lock = threading.Lock()
active: set[subprocess.Popen] = set()
cancel_event = threading.Event()
cancelled_signal: list[int] = []


def terminate_active() -> None:
    with lock:
        processes = list(active)
    for proc in processes:
        if proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
    deadline = time.monotonic() + 3.0
    for proc in processes:
        if proc.poll() is None:
            try:
                proc.wait(timeout=max(0.0, deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                proc.wait(timeout=2.0)


def on_signal(signum, _frame):
    cancelled_signal.append(signum)
    cancel_event.set()
    terminate_active()


# Catch INT/TERM (and HUP unless ignored, e.g. under nohup) so execve restores
# default signal dispositions in child checks instead of shell-background SIG_IGN.
catch_signals = [signal.SIGINT, signal.SIGTERM]
if signal.getsignal(signal.SIGHUP) != signal.SIG_IGN:
    catch_signals.append(signal.SIGHUP)
for sig in catch_signals:
    signal.signal(sig, on_signal)


with tempfile.TemporaryDirectory(prefix="codexbar-lint-") as scratch:
    scratch_root = Path(scratch)

    def run_one(index_and_spec):
        idx, (name, fn) = index_and_spec
        log_path = scratch_root / f"{idx}.log"
        if cancel_event.is_set():
            return idx, name, 130, log_path
        with log_path.open("w", encoding="utf-8") as log_fh:
            proc = subprocess.Popen(
                ["/usr/bin/env", "bash", lint_script, "--run-check", fn],
                stdout=log_fh,
                stderr=log_fh,
                start_new_session=True,
            )
            with lock:
                active.add(proc)
            try:
                if cancel_event.is_set():
                    terminate_active()
                rc = proc.wait()
            finally:
                with lock:
                    active.discard(proc)
        return idx, name, rc, log_path

    try:
        with ThreadPoolExecutor(max_workers=min(max_jobs, len(specs))) as pool:
            results = list(pool.map(run_one, enumerate(specs)))
    finally:
        terminate_active()

    if cancelled_signal:
        raise SystemExit(128 + cancelled_signal[-1])

    failed = False
    for _idx, name, rc, log_path in sorted(results, key=lambda item: item[0]):
        output = log_path.read_text(encoding="utf-8", errors="replace") if log_path.exists() else ""
        if rc != 0:
            sys.stderr.write(f"=== FAILED: {name} (exit {rc}) ===\n")
            if output:
                sys.stderr.write(output)
                if not output.endswith("\n"):
                    sys.stderr.write("\n")
            sys.stderr.flush()
            failed = True
        elif output:
            sys.stdout.write(output)
            if not output.endswith("\n"):
                sys.stdout.write("\n")
            sys.stdout.flush()

    raise SystemExit(1 if failed else 0)
PY
}

ensure_lint_tools() {
  "${ROOT_DIR}/Scripts/install_lint_tools.sh" "$@"
}

ensure_swiftformat() {
  ensure_lint_tools swiftformat
}

ensure_swiftlint() {
  ensure_lint_tools swiftlint
}

ensure_oxlint() {
  ensure_lint_tools oxlint
}

ensure_oxfmt() {
  ensure_lint_tools oxfmt
}

check_codex_parser_hash() {
  "${ROOT_DIR}/Scripts/regenerate-codex-parser-hash.sh" --check
}

check_provider_manifests() {
  "${ROOT_DIR}/Scripts/regenerate-provider-manifests.sh" --check
}

check_test_profiles() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_test_profiles.py"
}

check_package_product_paths() {
  "${ROOT_DIR}/Scripts/test_package_product_paths.sh"
}

check_package_strip() {
  "${ROOT_DIR}/Scripts/test_package_strip.sh"
}

check_package_signing() {
  "${ROOT_DIR}/Scripts/test_package_signing.sh"
}

check_package_info_plist() {
  "${ROOT_DIR}/Scripts/test_package_info_plist.sh"
}

check_jones_update_metadata() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_jones_update_metadata.py"
}

check_jones_candidate_artifact() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_jones_candidate_artifact.py"
}

check_jones_install_app() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_jones_install_app.py"
}

check_verify_packaged_app_launch() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_verify_packaged_app_launch.py"
}

check_jones_update_harness() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_jones_update_harness.py"
}

check_jones_update_tools() {
  check_jones_update_metadata
  check_jones_candidate_artifact
  check_jones_install_app
  check_verify_packaged_app_launch
  check_jones_update_harness
}

check_cli_installer() {
  /bin/bash "${ROOT_DIR}/Scripts/test_install_codexbar_cli.sh"
}

check_release_dsym_paths() {
  "${ROOT_DIR}/Scripts/test_release_dsym_paths.sh"
}

check_release_checksum() {
  "${ROOT_DIR}/Scripts/test_release_checksum.sh"
}

check_sparkle_signing_paths() {
  "${ROOT_DIR}/Scripts/test_sparkle_signing_paths.sh"
}

check_mimo_usage_script() {
  python3 "${ROOT_DIR}/Scripts/test_mimo_usage.py"
}

check_build_jobs() {
  python3 -B "${ROOT_DIR}/Scripts/test_build_jobs.py"
}

check_mutation_probe_runner() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_run_mutation_probes.py"
}

check_ci_isolated_commands_core() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_ci_isolated_commands.py"
}

check_swift_test_artifact() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/Scripts/test_swift_test_artifact.py"
}

check_ci_nightly_dedupe() {
  python3 -B "${ROOT_DIR}/Scripts/test_ci_nightly_dedupe.py"
}

check_ci_macos_input_mtimes() {
  python3 -B "${ROOT_DIR}/Scripts/test_ci_macos_input_mtimes.py"
}

check_ci_isolated_commands() {
  check_ci_isolated_commands_core
  check_swift_test_artifact
  check_ci_nightly_dedupe
  check_ci_macos_input_mtimes
}

check_codexbar_skill() {
  "${ROOT_DIR}/Scripts/test.sh" --command python3 -B "${ROOT_DIR}/.agents/skills/codexbar/scripts/test_codexbar.py"
}

check_swift_test_sharding() {
  "${ROOT_DIR}/Scripts/test_swift_test_sharding.sh"
}

check_ci_path_gate() {
  "${ROOT_DIR}/Scripts/test_ci_path_gate.sh"
}

check_homebrew_tap_wait() {
  "${ROOT_DIR}/Scripts/test_wait_for_homebrew_tap_update.sh"
}

check_repository_size() {
  "${ROOT_DIR}/Scripts/check_repository_size.sh"
  "${ROOT_DIR}/Scripts/test_repository_size.sh"
}

check_shell_scripts() {
  local count=0
  local script
  for script in "${ROOT_DIR}"/Scripts/*.sh "${ROOT_DIR}"/Scripts/mac-release; do
    [[ -f "$script" ]] || continue
    bash -n "$script"
    count=$((count + 1))
  done
  printf 'shell scripts OK: %d files\n' "$count"
}

check_app_locales() {
  node "${ROOT_DIR}/Scripts/check-app-locales.mjs" --test
  node "${ROOT_DIR}/Scripts/check-app-locales.mjs"
}

check_site_locales() {
  node "${ROOT_DIR}/Scripts/check-site-locales.mjs"
  node --check "${ROOT_DIR}/docs/site.js"
}

check_documentation_links() {
  node "${ROOT_DIR}/Scripts/check-documentation-links.mjs"
}

check_llms_index() {
  node "${ROOT_DIR}/Scripts/generate-llms.mjs" --check
}

check_fast_package_and_release() {
  check_codex_parser_hash
  check_provider_manifests
  check_package_product_paths
  check_package_strip
  check_package_signing
  check_package_info_plist
  check_release_dsym_paths
  check_release_checksum
  check_sparkle_signing_paths
  check_ci_nightly_dedupe
  if [[ "${CODEXBAR_TEST_PROFILE:-normal}" == "full" ]]; then
    check_mimo_usage_script
  fi
}

check_fast_docs_and_shell() {
  check_shell_scripts
  check_documentation_links
  check_llms_index
  check_site_locales
}

PORTABLE_CHECKS=(
  "swift_test_sharding:check_swift_test_sharding"
  "swift_test_artifact:check_swift_test_artifact"
  "ci_path_gate:check_ci_path_gate"
  "jones_install_app:check_jones_install_app"
  "repository_size:check_repository_size"
  "ci_isolated_commands:check_ci_isolated_commands_core"
  "codexbar_skill:check_codexbar_skill"
  "build_jobs:check_build_jobs"
  "ci_macos_input_mtimes:check_ci_macos_input_mtimes"
  "verify_packaged_app_launch:check_verify_packaged_app_launch"
  "mutation_probe_runner:check_mutation_probe_runner"
  "homebrew_tap_wait:check_homebrew_tap_wait"
  "jones_candidate_artifact:check_jones_candidate_artifact"
  "test_profiles:check_test_profiles"
  "jones_update_harness:check_jones_update_harness"
  "jones_update_metadata:check_jones_update_metadata"
  "fast_package_and_release:check_fast_package_and_release"
  "fast_docs_and_shell:check_fast_docs_and_shell"
)

run_portable_checks() {
  run_parallel_checks "${PORTABLE_CHECKS[@]}"
}

run_swiftformat_lint_installed() {
  local args=(Sources Tests --lint)
  if [[ -n "${CODEXBAR_SWIFTFORMAT_CACHE:-}" ]]; then
    args+=(--cache "$CODEXBAR_SWIFTFORMAT_CACHE")
  fi
  "${BIN_DIR}/swiftformat" "${args[@]}"
}

run_swiftformat_lint() {
  ensure_swiftformat
  run_swiftformat_lint_installed
}

run_swiftlint_installed() {
  "${BIN_DIR}/swiftlint" --strict --no-cache
}

run_swiftlint() {
  ensure_swiftlint
  run_swiftlint_installed
}

collect_javascript_files() {
  JAVASCRIPT_FILES=("${ROOT_DIR}/docs/site.js")
  local file
  for file in "${ROOT_DIR}"/Scripts/*.mjs
  do
    [[ -f "$file" ]] || continue
    JAVASCRIPT_FILES+=("$file")
  done
}

run_oxfmt_check_installed() {
  collect_javascript_files
  "${BIN_DIR}/oxfmt" --config "${ROOT_DIR}/.oxfmtrc.json" --check "${JAVASCRIPT_FILES[@]}"
}

run_oxfmt_check() {
  ensure_oxfmt
  run_oxfmt_check_installed
}

run_oxlint_installed() {
  collect_javascript_files
  "${BIN_DIR}/oxlint" \
    --config "${ROOT_DIR}/.oxlintrc.json" \
    --deny-warnings \
    --report-unused-disable-directives \
    "${JAVASCRIPT_FILES[@]}"
}

run_oxlint() {
  ensure_oxlint
  run_oxlint_installed
}

run_javascript_checks_installed() {
  run_oxfmt_check_installed
  run_oxlint_installed
}

run_javascript_checks() {
  ensure_lint_tools oxfmt oxlint
  run_javascript_checks_installed
}

cmd="${1:-lint}"

if [[ "$cmd" == "--run-check" ]]; then
  check_fn="${2:?missing check function name}"
  case "$check_fn" in
    check_*|run_*)
      if declare -F "$check_fn" >/dev/null 2>&1; then
        "$check_fn"
        exit 0
      fi
      ;;
  esac
  printf 'ERROR: Unknown lint check function: %s\n' "$check_fn" >&2
  exit 2
fi

python3 "${ROOT_DIR}/Scripts/test_profiles.py" validate

case "$cmd" in
  lint)
    ensure_lint_tools swiftformat swiftlint oxlint oxfmt
    run_parallel_checks \
      "swiftlint:run_swiftlint_installed" \
      "swiftformat:run_swiftformat_lint_installed" \
      "${PORTABLE_CHECKS[@]}" \
      "javascript_checks:run_javascript_checks_installed" \
      "cli_installer:check_cli_installer" \
      "app_locales:check_app_locales"
    ;;
  lint-linux)
    ensure_lint_tools swiftlint oxlint oxfmt
    run_parallel_checks \
      "swiftlint:run_swiftlint_installed" \
      "${PORTABLE_CHECKS[@]}" \
      "javascript_checks:run_javascript_checks_installed"
    ;;
  lint-macos)
    ensure_lint_tools swiftformat
    run_parallel_checks \
      "swiftformat:run_swiftformat_lint_installed" \
      "cli_installer:check_cli_installer" \
      "app_locales:check_app_locales"
    ;;
  format)
    ensure_swiftformat
    "${BIN_DIR}/swiftformat" Sources Tests
    ensure_oxfmt
    collect_javascript_files
    "${BIN_DIR}/oxfmt" --config "${ROOT_DIR}/.oxfmtrc.json" --write "${JAVASCRIPT_FILES[@]}"
    ;;
  *)
    printf 'Usage: %s [lint|lint-linux|lint-macos|format]\n' "$(basename "$0")" >&2
    exit 2
    ;;
esac
