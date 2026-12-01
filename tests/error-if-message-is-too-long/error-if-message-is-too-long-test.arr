use context starter2024

include file("error-if-message-is-too-long.arr")

check "returns-true returns true":
  returns-true() is true
end
