-- Runs tests/native_psp/language_cases.lua on the interpreter that runs this file, from the project root. `luajit tests/native_c/language.lua`
-- checks the cases themselves.
local passed, failed = 0, 0
dofile("tests/native_psp/language_cases.lua")(function(name, f)
    local good, why = pcall(f)
    if good then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(why)) end
end)
print(("language: %d passed, %d failed"):format(passed, failed))
