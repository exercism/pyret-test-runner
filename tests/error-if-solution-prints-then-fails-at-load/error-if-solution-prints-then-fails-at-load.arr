use context starter2024

provide: returns-true end

fun returns-true():
  true
end

print("about to fail\n")
raise("this solution fails while loading")
