-- Runs all unit tests and prints a combined summary.
-- Run from the project root: lua tests/run_all.lua

local test_files = {
    "tests/core_test.lua",
    "tests/bootstrap_test.lua",
    "tests/primitives_test.lua",
    "tests/quad_draw_test.lua",
    "tests/boot_modules_test.lua",
    "tests/review_fixes_test.lua",
    "tests/prim_transform_test.lua",
    "tests/transform_api_test.lua",
    "tests/draw_transform_test.lua",
    "tests/scissor_test.lua",
    "tests/noscale_test.lua",
    "tests/hotpath_test.lua",
    "tests/polyfill_runs_test.lua",
    "tests/polygon_cache_test.lua",
    "tests/draw_fast_test.lua",
    "tests/batch_compact_test.lua",
    "tests/particles_test.lua",
    "tests/object_methods_test.lua",
    "tests/keyboard_3ds_test.lua",
    "tests/vibration_test.lua",
    "tests/screenshot_test.lua",
    "tests/native_probe_test.lua",
    "tests/lppvita_draw_fast_test.lua",
    "tests/threeds_draw_fast_test.lua",
    "tests/fs_cache_test.lua",
    "tests/event_test.lua",
    "tests/math_test.lua",
    "tests/data_test.lua",
    "tests/thread_test.lua",
    "tests/window_test.lua",
    "tests/joystick_test.lua",
    "tests/system_test.lua",
    "tests/filesystem_test.lua",
    "tests/graphics_test.lua",
    "tests/capabilities_test.lua",
    "tests/objects_test.lua",
    "tests/state_test.lua",
    "tests/blend_test.lua",
    "tests/tint_test.lua",
    "tests/texture_limits_test.lua",
    "tests/quad_inset_test.lua",
    "tests/desanim8_test.lua",
    "tests/text_test.lua",
    "tests/coloured_text_test.lua",
    "tests/font_test.lua",
    "tests/keyboard_test.lua",
    "tests/input_test.lua",
    "tests/timer_test.lua",
    "tests/timestep_test.lua",
    "tests/mainloop_test.lua",
    "tests/globals_test.lua",
    "tests/audio_test.lua",
    "tests/sound_test.lua",
    "tests/loading_test.lua",
    "tests/kept_test.lua",
    "tests/glsl_test.lua",
    "tests/ps3_draw_test.lua",
    "tests/image_test.lua",
    "tests/native_psp_test.lua",
    "tests/native_lifecycle_test.lua",
    "tests/lovepsp_audio_test.lua",
    "tests/lovepsp_package_test.lua",
    "tests/place_test.lua",
    "tests/pngdiff_test.lua",
    "tests/mix_test.lua",
    "tests/quant_test.lua",
    "tests/lua_vm_test.lua",
}

local total_fail = 0

for _, path in ipairs(test_files) do
    local ok, result = pcall(dofile, path)
    if not ok then
        io.write(string.format("\n  ERROR loading %s:\n  %s\n", path, tostring(result)))
        total_fail = total_fail + 1
    else
        -- Each test file returns the number of failures from T.summary()
        total_fail = total_fail + (result or 0)
    end
end

io.write(string.rep("─", 50) .. "\n")
if total_fail == 0 then
    io.write("All tests passed.\n")
else
    io.write(string.format("%d test(s) failed.\n", total_fail))
end

os.exit(total_fail == 0 and 0 or 1)
