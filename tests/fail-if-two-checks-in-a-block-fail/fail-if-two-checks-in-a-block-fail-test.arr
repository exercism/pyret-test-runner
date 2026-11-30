use context starter2024

include file("fail-if-two-checks-in-a-block-fail.arr")

check "double doubles":
  double(1) is 2
  double(3) is 6
end
