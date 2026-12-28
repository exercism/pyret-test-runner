#!/usr/bin/env python3
"""Runs the tests of a Pyret solution and writes results.json.

Usage: run.py exercise-slug path/to/solution/folder/ path/to/output/directory/

The results follow the specification at
https://exercism.org/docs/building/tooling/test-runners/interface
"""

import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

FEATURES = {"tests": ["results_per_test", "task_ids"]}

# Each check block prints MARKER, its line number and MARKER_END before it runs,
# so that we can tell which block printed what. The random token stops a solution's
# own output from imitating a marker.
MARKER = f"<<exercism-check-block-at-line-{secrets.token_hex(8)}-"
MARKER_END = ">>"
CHECK_HEADER = re.compile(r"check([ \t].*)?:[ \t]*")
LEGACY_HARNESS = "data TestRun: test(run, active) end"
TASK = re.compile(r"\s*## task ([0-9]+)\s*")
# The end of a check block's location: its first and last line numbers.
LOCATION = re.compile(r":([0-9]+):[0-9]+-([0-9]+):[0-9]+$")

MAX_OUTPUT_CHARS = 500  # set by the interface
OUTPUT_TRUNCATED = "\nOutput was truncated. Please limit to 500 chars"
MAX_MESSAGE_BYTES = int(os.environ.get("MAX_MESSAGE_BYTES", 65535))
MESSAGE_TRUNCATED = "\n[output truncated]"
# Keep at most this many bytes from each end of captured stdout and stderr, so that
# a solution which prints without limit cannot use up memory.
MAX_CAPTURE_BYTES = 1024 * 1024


def read_captured(path, limit=MAX_CAPTURE_BYTES):
    """Reads a captured stream as text, decoded leniently and bounded to its first and last limit bytes."""
    size = path.stat().st_size
    with open(path, "rb") as captured:
        if size <= 2 * limit:
            data = captured.read()
        else:
            head = captured.read(limit)
            captured.seek(size - limit)
            data = head + b"\n[output truncated]\n" + captured.read(limit)
    return data.decode("utf-8", errors="replace")


def prepare_test_file(path):
    """Makes the test file run all its tests and mark its check blocks. Returns its lines."""
    text = path.read_text(encoding="utf-8")
    lines = text.split("\n")
    if LEGACY_HARNESS in text:
        # The legacy test harness skips all tests except the first one; run them all.
        lines = [re.sub(r"test\(([^)]*), false", r"test(\1, true", line, count=1) for line in lines]
    # The marker goes on the header line, so the line numbers that Pyret reports do not change.
    for number, line in enumerate(lines, start=1):
        if CHECK_HEADER.fullmatch(line):
            lines[number - 1] = f'{line.rstrip()} print("{MARKER}{number}{MARKER_END}")'
    path.write_text("\n".join(lines), encoding="utf-8")
    return lines


def run_pyret(test_file, solution_dir, work_dir):
    """Returns Pyret's exit code, stdout and stderr."""
    stdout, stderr = work_dir / "stdout", work_dir / "stderr"
    # Pyret seems to hang more often if stderr is redirected to stdout.
    with open(stdout, "w") as out, open(stderr, "w") as err:
        exit_code = subprocess.run(
            ["pyret", "-q", "--checks", "main", "--checks-format", "json", test_file],
            cwd=solution_dir, stdout=out, stderr=err, check=False,
        ).returncode
    return exit_code, read_captured(stdout), read_captured(stderr)


def clean(text, base_url):
    """Removes the folder from paths, and Pyret's trailing spaces and extra blank lines."""
    text = text.replace(base_url, "")
    text = re.sub(r"[ \t]+\n", "\n", text)
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def truncate_message(text):
    if len(text.encode()) <= MAX_MESSAGE_BYTES:
        return text
    limit = MAX_MESSAGE_BYTES - len(MESSAGE_TRUNCATED.encode())
    return text.encode()[:limit].decode(errors="ignore") + MESSAGE_TRUNCATED


def truncate_output(text):
    if len(text) <= MAX_OUTPUT_CHARS:
        return text
    return text[:MAX_OUTPUT_CHARS - len(OUTPUT_TRUNCATED)] + OUTPUT_TRUNCATED


def block_lines(block):
    """Returns a check block's first and last line numbers, or (0, 0) if its location is unusable."""
    match = LOCATION.search(block.get("loc", "")) if isinstance(block, dict) else None
    return (int(match.group(1)), int(match.group(2))) if match else (0, 0)


def to_test(block, lines, outputs, base_url):
    """Turns Pyret's result for one check block into a test of results.json."""
    first, last = block_lines(block)
    # The lines between the block's header and its `end`.
    body = lines[first:last - 1] if first else []
    task_ids = [int(match.group(1)) for match in map(TASK.fullmatch, body) if match]
    code = [line for line in body if not TASK.fullmatch(line)]
    indent = min((len(line) - len(line.lstrip()) for line in code if line.strip()), default=0)
    test_code = "\n".join(line[indent:] for line in code)
    # Drop blank lines at the start and end.
    test_code = re.sub(r"\n\s*\Z", "", re.sub(r"\A\s*\n", "", test_code))

    messages = [result["message"] for result in reversed(block["results"]) if not result["passed"]]
    if isinstance(block["errored"], str):
        messages.append(block["errored"])
    output = outputs.get(str(first), "")

    test = {"name": block["name"]}
    test["status"] = "error" if block["errored"] else "fail" if block["failed"] > 0 else "pass"
    if messages:
        test["message"] = truncate_message("\n\n".join(clean(message, base_url) for message in messages))
    test["test_code"] = test_code
    if task_ids:
        test["task_id"] = task_ids[0]
    if output.strip():
        test["output"] = truncate_output(output)
    return test


def results(exit_code, stdout, stderr, lines, test_file, base_url):
    # Pyret prints its results last, after anything the solution printed.
    start = f'{{"{base_url}{test_file}": '
    *before, pyret_results = stdout.split(start)
    # What was printed before the first check block ran, then what each block printed.
    loading, *printed = (start.join(before) if before else stdout).split(MARKER)
    # A marker without its closing MARKER_END carries no output.
    outputs = {}
    for text in printed:
        number, _, output = text.partition(MARKER_END)
        outputs[number] = output

    # Pyret exits with 0 if all checks passed and with 4 if some did not.
    if exit_code not in (0, 4) or not before:
        # Without any check blocks Pyret prints an empty object instead of a file entry.
        if exit_code in (0, 4) and stdout.rstrip().endswith("{}"):
            return {"features": FEATURES, "status": "error", "message": f"No tests were found in {test_file}."}
        output = loading + "".join(outputs.values())
        messages = [clean(text, base_url) for text in (output, stderr)]
        message = "\n\n".join(text for text in messages if text)
        return {"features": FEATURES, "status": "error", "message": truncate_message(message)}

    try:
        parsed = json.loads(start + pyret_results)
        (blocks,) = parsed.values() if isinstance(parsed, dict) else ([],)
    except ValueError:
        blocks = []
    if not isinstance(blocks, list) or not blocks:
        return {"features": FEATURES, "status": "error", "message": f"No tests were found in {test_file}."}
    # List the tests in the order they appear in the test file (blocks without a location last).
    blocks.sort(key=lambda block: block_lines(block)[0] or sys.maxsize)
    # What was printed while the solution and test file were loading goes with the first block.
    first_line = str(block_lines(blocks[0])[0])
    outputs[first_line] = loading + outputs.get(first_line, "")
    tests = [to_test(block, lines, outputs, base_url) for block in blocks]
    status = "pass" if all(test["status"] == "pass" for test in tests) else "fail"
    return {"features": FEATURES, "status": status, "tests": tests}


def main(slug, solution_dir, output_dir):
    output_dir = Path(output_dir).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)
    test_file = f"{slug}-test.arr"
    print(f"{slug}: testing...", flush=True)

    # Run in a copy, so that Pyret's build files stay out of the solution folder.
    with tempfile.TemporaryDirectory() as work_dir:
        work_dir = Path(work_dir).resolve()
        solution = work_dir / "solution"
        shutil.copytree(Path(solution_dir).resolve(), solution)
        test_path = solution / test_file
        lines = prepare_test_file(test_path) if test_path.exists() else []
        exit_code, stdout, stderr = run_pyret(test_file, solution, work_dir)
        result = results(exit_code, stdout, stderr, lines, test_file, f"file://{solution}/")

    with open(output_dir / "results.json", "w", encoding="utf-8") as results_file:
        json.dump(result, results_file, indent=2, ensure_ascii=False)
        results_file.write("\n")
    print(f"{slug}: done")


if __name__ == "__main__":
    main(*sys.argv[1:4])
