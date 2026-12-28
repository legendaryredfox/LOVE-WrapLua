-- Greedy word wrapping, shared by the backends' printf.
--
-- Width always comes from the caller's `measure(string)` callback, which is
-- backed by the native text-measuring call where the platform has one. Nothing
-- here assumes a fixed character width.

lv1lua.core = lv1lua.core or {}

-- LÖVE's coloured text is {color, string, color, string, ...}; the measuring and wrapping code works on
-- the strings alone.
function lv1lua.core.plainText(text)
    if type(text) ~= "table" then return text end
    local out, n = {}, 0
    for i = 1, #text do
        if type(text[i]) ~= "table" then n = n + 1; out[n] = tostring(text[i]) end
    end
    return table.concat(out)
end

-- Splits `text` into lines no wider than `wrapWidth`, as LÖVE does: at a newline, after the last blank, or
-- inside a word that is wider than the limit. A line keeps all its blanks, those at its end do not count in
-- its width, and a character that is wider than the limit by itself is left out. Returns the lines and
-- their widths. `measure` is called once per word, and per character only for a word that does not fit.
function lv1lua.core.wrapText(text, wrapWidth, measure)
    local lines, widths, n = {}, {}, 0
    local function push(line, width) n = n + 1; lines[n], widths[n] = line, width end
    for paragraph in (tostring(text):gsub("\r", "") .. "\n"):gmatch("(.-)\n") do
        local from, at, width = 1, 1, 0
        while at <= #paragraph do
            local blanksEnd = paragraph:match("^ +()", at)
            local wordEnd = not blanksEnd and paragraph:match("^[^ ]+()", at)
            local grown = wordEnd and measure(paragraph:sub(from, wordEnd - 1))
            if blanksEnd then
                at = blanksEnd
            elseif grown <= wrapWidth then
                at, width = wordEnd, grown
            elseif at > from then
                push(paragraph:sub(from, at - 1), width)
                from, width = at, 0
            else
                local first
                for after in paragraph:sub(from, wordEnd - 1):gmatch("[^\128-\191][\128-\191]*()") do
                    local charEnd = from + after - 1
                    first = first or charEnd
                    grown = measure(paragraph:sub(from, charEnd - 1))
                    if grown > wrapWidth then break end
                    at, width = charEnd, grown
                end
                push(paragraph:sub(from, at - 1), width)
                if at == from then at = first or wordEnd end
                from, width = at, 0
            end
        end
        push(paragraph:sub(from), width)
    end
    return lines, widths
end

-- Horizontal offset for one line inside the wrap box.
function lv1lua.core.alignOffset(align, lineWidth, wrapWidth)
    if align == "center" then return (wrapWidth - lineWidth) / 2 end
    if align == "right"  then return wrapWidth - lineWidth end
    return 0
end

-- Builds the measure callback for a font wrapper, falling back to a glyph-count
-- estimate when the platform exposes no real metrics.
function lv1lua.core.fontMeasure(fnt, fallbackGlyphWidth)
    if type(fnt) == "table" and fnt.getWidth then
        return function(s) return fnt:getWidth(s) end
    end
    local w = fallbackGlyphWidth or 8
    return function(s) return lv1lua.util.glyphCount(s) * w end
end
