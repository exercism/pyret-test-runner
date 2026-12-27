use context starter2024

include file("error-if-solution-prints-then-fails-at-load.arr")

check "returns-true returns true":
  returns-true() is true
end
