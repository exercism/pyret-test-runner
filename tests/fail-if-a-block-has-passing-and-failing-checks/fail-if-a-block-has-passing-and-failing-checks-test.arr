use context starter2024

include file("fail-if-a-block-has-passing-and-failing-checks.arr")

check "double doubles":
  double(2) is 4
  double(3) is 6
  double(0) is 0
end
