-- The `native` calls the contract cases inspect through N.calls / N.count / N.last. The mock records exactly these,
-- and the on-device runner (device_boot.lua) wraps the same names of the real engine, so a case reads the same
-- call log on both.
return {
    "origin", "reset_stack", "translate", "scale", "rotate", "shear",
    "tex_filter", "tex_wrap", "font_filter", "color_mask", "stencil", "set_stencil_test", "draw", "polygon", "line", "circle", "ellipse", "arc", "rectangle", "line_width", "line_join", "points", "point_size", "draw_mesh", "prep_draw", "begin_frame", "clear",
    "end_frame", "scissor", "blend", "font_draw", "font_printf", "cpu", "exit", "tex_mem", "palette", "canvas_set", "suppress",
    "set_color", "canvas_new", "image_load", "screen_rgba", "png_encode", "font_load", "hash",
    "audio_listener", "audio_new", "audio_place", "audio_play", "audio_queue", "audio_queueable", "audio_sound", "deflate", "file_write",
}
