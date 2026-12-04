#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=tests/lint-tools.env
source tests/lint-tools.env

for tool in git python3 shellcheck actionlint yamllint; do
    command -v "$tool" >/dev/null || { printf 'Missing %s. See tests/README.md.\n' "$tool" >&2; exit 1; }
done

if [[ $(shellcheck --version | awk '$1 == "version:" { print $2 }') != "${SHELLCHECK_VERSION#v}" ]]; then
    printf 'ShellCheck %s is required.\n' "$SHELLCHECK_VERSION" >&2
    exit 1
fi
if [[ $(actionlint -version | sed -n '1p') != "${ACTIONLINT_VERSION#v}" ]]; then
    printf 'Actionlint %s is required.\n' "$ACTIONLINT_VERSION" >&2
    exit 1
fi

git diff --check
git diff --cached --check
if [[ ${BASE_SHA:-} =~ ^[[:xdigit:]]{40}$ ]] && git cat-file -e "${BASE_SHA}^{commit}" 2>/dev/null; then
    git diff --check "$BASE_SHA" HEAD
fi

shell_files=()
yaml_files=()
while IFS= read -r -d '' file; do
    [[ -f $file ]] || continue
    case "$file" in
        *.sh) shell_files+=("$file") ;;
        *.yml|*.yaml|*.yml.example|*.yaml.example) yaml_files+=("$file") ;;
    esac
done < <(git ls-files -z --cached --others --exclude-standard)

shellcheck --external-sources "${shell_files[@]}"
actionlint
yamllint "${yaml_files[@]}"
python3 tests/check-markdown.py
python3 -B tests/test_change_plan.py
