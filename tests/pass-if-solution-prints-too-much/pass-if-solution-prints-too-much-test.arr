use context starter2024

include file("pass-if-solution-prints-too-much.arr")

check "prints too much":
  shout(600) is "done"
end

check "prints a little":
  shout(3) is "done"
end
