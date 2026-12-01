#!/usr/bin/env bash

# Synopsis:
# Run the test runner on a solution.

# Arguments:
# $1: exercise slug
# $2: path to solution folder
# $3: path to output directory

# Output:
# Writes the test results to a results.json file in the passed-in output directory.
# The test results are formatted according to version 3 of the specification at
# https://exercism.org/docs/building/tooling/test-runners/interface

# Example:
# ./bin/run.sh two-fer path/to/solution/folder/ path/to/output/directory/

# If any required arguments is missing, print the usage and exit
if [[ -z "$1" || -z "$2" || -z "$3" ]]; then
    echo "usage: ./bin/run.sh exercise-slug path/to/solution/folder/ path/to/output/directory/"
    exit 1
fi

# The platform reads results.json as an unprivileged user, but this script runs
# as root in the container, so nothing it creates may be readable only by root.
umask 022

slug="$1"
solution_dir=$(realpath "${2%/}")
mkdir -p "$3"
results_file="$(realpath "${3%/}")/results.json"
test_file="${slug}-test.arr"
filter="$(dirname "$(realpath "$0")")/results.jq"
marker="<<exercism-check-block-at-line-"

echo "${slug}: testing..."

# Run in a copy with an unpredictable path, so that Pyret's build files stay out
# of the solution folder and a solution cannot print results that look like Pyret's.
work_dir=$(mktemp -d)
trap 'rm -rf "${work_dir}"' EXIT
cp -r "${solution_dir}" "${work_dir}/solution"
cd "${work_dir}/solution" || exit

if [[ -f "${test_file}" ]]; then
    # Make each check block print a marker with its line number before it runs,
    # so that results.jq can tell which block printed what. The marker goes on the
    # header line, so the line numbers that Pyret reports do not change.
    with_markers=$(gawk -v marker="${marker}" '
        /^check([ \t].*)?:[ \t]*$/ { sub(/[ \t]*$/, ""); $0 = $0 " print(\"" marker NR ">>\")" }
        { print }
    ' "${test_file}")
    cat > "${test_file}" <<< "${with_markers}"

    # Pyret seems to hang more often if stderr is redirected to stdout.
    pyret -q --checks main --checks-format json "${test_file}" > ../stdout 2> ../stderr
    exit_code=$?
else
    echo "no test file found (expected ${test_file})" > ../stderr
    touch ../stdout "${test_file}"
    exit_code=1
fi

jq -n -f "${filter}" \
    --rawfile stdout ../stdout \
    --rawfile stderr ../stderr \
    --rawfile source "${test_file}" \
    --arg dir "file://${PWD}/" \
    --arg test_file "${test_file}" \
    --arg marker "${marker}" \
    --argjson exit_code "${exit_code}" > "${results_file}"

echo "${slug}: done"
