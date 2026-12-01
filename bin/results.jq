#!/usr/bin/jq -nf

# Turns the output of `pyret --checks-format json` into a version 3 results.json.
# Arguments: $stdout and $stderr (Pyret's output), $source (the test file's text),
# $dir (file:// URL of the folder Pyret ran in), $test_file, $exit_code,
# $marker (what each check block prints, followed by its line number and ">>", before it runs).

"\n[output truncated]" as $truncated
| "\nOutput was truncated. Please limit to 500 chars" as $output_truncated
| ($ENV.MAX_MESSAGE_BYTES // 65535 | tonumber) as $max

# Removes the folder from paths, and Pyret's trailing spaces and extra blank lines.
| def clean: split($dir) | join("") | gsub("[ \t]+\n"; "\n") | gsub("\n{3,}"; "\n\n") | trim;

  def cap:
    ($max - ($truncated | utf8bytelength)) as $limit
    | if utf8bytelength <= $max then .
      else (.[:$limit] | until(utf8bytelength <= $limit; .[:length - ((utf8bytelength - $limit) / 4 | ceil)]))
           + $truncated
      end;

  # The interface limits a test's output to 500 characters.
  def as_output:
    if . == null or (test("\\S") | not) then null
    elif length <= 500 then .
    else .[:500 - ($output_truncated | length)] + $output_truncated
    end;

  # A block's output, without the line number and ">>" that follow the marker.
  def after_marker: .[index(">>") + 2:];

  def start_line: capture(":(?<line>[0-9]+):[0-9]+-[0-9]+:[0-9]+$").line;

  # The lines of a check block between its header and its `end`.
  def body:
    (capture(":(?<first>[0-9]+):[0-9]+-(?<last>[0-9]+):[0-9]+$") | map_values(tonumber)) as $loc
    | $source | split("\n") | .[$loc.first:$loc.last - 1];

  def task: capture("^\\s*## task (?<id>[0-9]+)\\s*$").id | tonumber;

  def unindent:
    (map(select(test("\\S")) | match("^\\s*").length) | min) as $indent
    | map(.[$indent:]) | join("\n");

  # Drops blank lines at the start and end.
  def trim_blank_lines: sub("\\A\\s*\n"; "") | sub("\n\\s*\\z"; "");

  def test($outputs):
    (.loc | body) as $body
    | {
        name,
        status: (if .errored then "error" elif .failed > 0 then "fail" else "pass" end),
        message: ([(.results | reverse[] | select(.passed | not).message), (.errored | strings)]
                  | if . == [] then null else map(clean) | join("\n\n") | cap end),
        test_code: ($body | map(select(isempty(task))) | unindent | trim_blank_lines),
        task_id: (first($body[] | task) // null),
        output: ($outputs[.loc | start_line] | as_output)
      };

# Pyret prints its results last, after anything the solution printed.
# It exits with 0 if all checks passed and with 4 if some did not.
"{\"\($dir)\($test_file)\": " as $start
| ($stdout | split($start)) as $parts
# Without any check blocks, Pyret's results are just `{}`.
| (if ($parts | length) > 1 then $parts[:-1] | join($start) else $stdout | sub("\\{\\}\n?\\z"; "") end
   | split($marker)) as $printed
| if ($exit_code == 0 or $exit_code == 4) and ($parts | length) > 1 then
    ($start + $parts[-1] | fromjson | .[] | reverse) as $blocks
    # What each block printed, by its line number. What was printed while the
    # solution and test file were loading goes with the first block.
    | ($printed[1:] | map({key: .[:index(">>")], value: after_marker}) | from_entries
       | .[$blocks[0].loc | start_line] |= $printed[0] + (. // "")) as $outputs
    | ($blocks | map(test($outputs))) as $tests
    | {version: 3, status: (if all($tests[]; .status == "pass") then "pass" else "fail" end), tests: $tests}
  else
    {version: 3, status: "error",
     message: ([$printed[0] + ($printed[1:] | map(after_marker) | add // ""), (if $exit_code == 0 then "no check blocks were run" else $stderr end)]
               | map(clean | select(. != "")) | join("\n\n") | cap)}
  end
| del(.. | nulls)
