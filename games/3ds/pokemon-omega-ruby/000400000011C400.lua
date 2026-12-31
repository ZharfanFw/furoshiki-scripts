-- reader: title ポケットモンスター オメガルビー (Pokémon Omega Ruby)
-- reader: reads Top/bottom dialogue, narration, choices, Options, Bag, Summary, PC Menu, Mart, Starter Selection, and Pokédex (Japanese mode)
-- reader: version USA (En,Ja,Fr,De,Es,It,Ko) (Rev 2), Japanese language mode
--
-- ポケットモンスター オメガルビー / Pokémon Omega Ruby (USA Rev 2), title 000400000011C400.
-- Text is stored as UTF-16LE inside Game Freak StrBuf objects with 0x000A line breaks and
-- 0x0010 <argc> <tag> <args...> control codes (0xBE00 waits for input and scrolls, 0xBE01
-- waits for input and clears the window, 0xBE02 waits frames, 0xBE05 waits for a callback).
-- Variables (such as the player name) are already expanded before PrintSystem::SetText runs.
--
-- PrintSystem::SetText (0x003A6F10) receives the full multi-page message at once and stores
-- it in [ps + 0x08] (StrBuf*). Each visible row is an nw::lyt::TextBox pane in the array at
-- [ps + 0x04] (stride 104 bytes). Standalone UI descriptions (Bag, Summary, PC Menu, Mart Buy,
-- Starter Selection, Pokédex) and Mart-style bubble choices call nw::lyt::TextBox::SetString
-- (0x00326D14) directly, and nw::lyt::TextBox::DrawSelf (0x004BE5D0) tracks which panes were
-- actually drawn so hidden tab panes (such as Summary) are cleared immediately.
-- Every pane keeps its currently revealed UTF-16LE text at [pane + 0xD4], its global 3x4
-- transform at pane + 0x80 (tx at +0x8C, ty at +0x9C), visibility flag at pane + 0xB7 (bit 0),
-- alpha at pane + 0xB5, horizontal text alignment at pane + 0xFC, and per-glyph quads in
-- nw::font::DispStringBuffer at [pane + 0x104].
--
-- Not covered yet: MapNavi/DexNav touch-screen descriptions, nickname Yes/No right-screen
-- buttons after catching a wild Pokémon, Pokédex new-entry registration card layout,
-- Wally tutorial, Gyms, evolution, move forget, nickname keyboard, compact HUD labels,
-- and other language modes or game updates.

local SET_STR = 0x003A6F10         -- PrintSystem::SetText(this, StrBuf*)
local UPDATE_PRINT = 0x003A6844    -- PrintSystem::Update(this)
local START_PRINT = 0x003A68B0     -- PrintSystem::Start(this)
local ADVANCE_PRINT = 0x003A6988   -- PrintSystem::Advance(this, flag)
local FIELD_SET_MSG = 0x00419B08   -- bl 0x003A6F10 in FieldPrintSystem::SetMessage
local CHOICE_SETUP = 0x003505C4    -- ChoiceView::SetupItem(this, item*)
local CHOICE_GET_PANE = 0x00350678 -- inside ChoiceView::SetupItem: r0=TextBox*, r9=this, r6=item*
local TB_SETSTR = 0x00326D14       -- nw::lyt::TextBox::SetString(this, wchar*, start, len)
local TB_DRAWSELF = 0x004BE5D0     -- nw::lyt::TextBox::DrawSelf(this, DrawInfo&)
local BUBBLE_CALLER = 0x00357F24   -- return address for bubble/menu choice lists (Mart, Yes/No)
local LR_RES_INIT = 0x00327524     -- layout resource init placeholder strings
local LR_PRINT_SYS = 0x003A6014    -- PrintSystem internal TextBox update
local LR_CHOICE_VIEW = 0x003507E0  -- ChoiceView internal TextBox update

local EXPECTED_CODE = {
    [SET_STR] = 0xE92D47F0,         -- push {r4-r10, lr}
    [UPDATE_PRINT] = 0xE92D4038,    -- push {r3-r5, lr}
    [START_PRINT] = 0xE92D41F0,     -- push {r4-r8, lr}
    [ADVANCE_PRINT] = 0xE92D5FF0,   -- push {r4-r12, lr}
    [FIELD_SET_MSG] = 0xEBFE3500,   -- bl 0x003A6F10
    [CHOICE_SETUP] = 0xE92D4FF0,    -- push {r4-r11, lr}
    [CHOICE_GET_PANE] = 0xE1A01000, -- mov r1, r0
    [TB_SETSTR] = 0xE92D4070,       -- push {r4-r6, lr}
    [TB_DRAWSELF] = 0xE92D40F8,     -- push {r3-r7, lr}
    [0x00357F20] = 0xEB0304E5,      -- bl call before BUBBLE_CALLER
}
for address, word in pairs(EXPECTED_CODE) do
    if mem.u32(address) ~= word then
        error(string.format("this profile is for another build of the game (code at %08X differs)", address), 0)
    end
end

local TEXTBOX_VT = 0x005DBE58
local CHOICE_VT_1 = 0x005DCEF4
local CHOICE_VT_2 = 0x005DD174
local ROW_STRIDE = 104
local CHOICE_ITEM_STRIDE = 24
local CHOICE_ITEMS = 0x10
local CHOICE_COUNT = 0x190
local CHOICE_CTRL = 0x0C
local CHOICE_CTRL_ACTIVE = 0x11
local CHOICE_CTRL_GROUP = 0x14
local CHOICE_CTRL_IDX = 0x18

local PS_VT = 0x00
local PS_ROWS = 0x04
local PS_STRBUF = 0x08
local PS_ROW_COUNT = 0x1E
local PS_STATE = 0x2D
local PS_LINE_IDX = 0x34
local PS_ENABLED = 0x91

local PANE_PARENT = 0x0C
local PANE_SIZE_X = 0x48
local PANE_SIZE_Y = 0x4C
local PANE_MTX_TX = 0x8C
local PANE_MTX_TY = 0x9C
local PANE_GLB_ALPHA = 0xB5
local PANE_ORIGIN = 0xB6
local PANE_FLAGS = 0xB7
local PANE_TEXT = 0xD4
local PANE_LINE_H = 0xE8
local PANE_TEXT_ALIGN = 0xFC
local PANE_DISP_BUF = 0x104

local DISP_COUNT = 0x04
local DISP_GLYPHS = 0x28
local DISP_GLYPH_STRIDE = 0x2C

local TAG_WAIT_SCROLL = 0xBE00
local TAG_WAIT_CLEAR = 0xBE01

local MAX_STR_BYTES = 4096
local TYPING_REPORT_FRAMES = 6

local function valid_ptr(p)
    return p ~= nil and p >= 0x08000000 and p < 0x1C000000
end

local function read_gf_units(addr, max_units, known_len)
    if not valid_ptr(addr) then return nil end
    local raw = mem.read(addr, max_units * 2)
    if not raw or #raw < 2 then return nil end
    local units = {}
    local n = #raw // 2
    local limit = (known_len and known_len > 0) and math.min(n, known_len) or n
    local i = 1
    while i <= limit do
        local lo, hi = raw:byte(i * 2 - 1, i * 2)
        local u = lo | (hi << 8)
        if u == 0x0010 then
            -- Game Freak control codes (color, waits, etc.) are 0x0010 <argc> <tag> <args...>
            -- and may contain 0x0000 argument words, so skip by 2 + argc instead of stopping.
            local argc = 0
            if i + 1 <= n then
                local alo, ahi = raw:byte((i + 1) * 2 - 1, (i + 1) * 2)
                argc = alo | (ahi << 8)
            end
            if argc > 16 then argc = 0 end
            local span = math.min(2 + argc, n - i + 1)
            for j = 0, span - 1 do
                local slo, shi = raw:byte((i + j) * 2 - 1, (i + j) * 2)
                units[#units + 1] = slo | (shi << 8)
            end
            i = i + span
        elseif u == 0 then
            break
        else
            units[#units + 1] = u
            i = i + 1
        end
    end
    return units
end

local function utf16_units_to_utf8(units)
    local out = {}
    for i = 1, #units do
        local u = units[i]
        out[#out + 1] = string.char(u & 0xFF, (u >> 8) & 0xFF)
    end
    return text.utf16le(table.concat(out))
end

local function strip_control_units(units)
    local out = {}
    local i = 1
    local n = #units
    while i <= n do
        local u = units[i]
        if u == 0x0010 then
            local argc = units[i + 1] or 0
            if argc > 16 then argc = 0 end
            i = i + 2 + argc
        elseif u == 0x000A or u >= 0x0020 then
            out[#out + 1] = u
            i = i + 1
        else
            i = i + 1
        end
    end
    return out
end

local function read_pane_str(pane)
    local ptr = mem.u32(pane + PANE_TEXT)
    if not valid_ptr(ptr) then return "" end
    local units = read_gf_units(ptr, 512, nil)
    if not units or #units == 0 then return "" end
    local clean = strip_control_units(units)
    if #clean == 0 then return "" end
    return utf16_units_to_utf8(clean)
end

local function read_strbuf(ptr)
    if not valid_ptr(ptr) then return nil, nil end
    local buf = mem.u32(ptr + 4)
    local len = mem.u16(ptr + 10)
    if not valid_ptr(buf) or not len or len == 0 then return nil, nil end
    local max_units = math.min(len + 1, MAX_STR_BYTES // 2)
    local units = read_gf_units(buf, max_units, math.min(len, MAX_STR_BYTES // 2))
    if not units or #units == 0 then return nil, nil end
    local raw_sig = mem.read(buf, math.min(len * 2, MAX_STR_BYTES)) or ""
    return units, text.hash(raw_sig)
end

-- Parses UTF-16LE StrBuf into lines, stripping 0x0010 control codes while recording
-- page breaks (0xBE00 wait+scroll, 0xBE01 wait+clear).
local function parse_lines(units)
    local lines = {}
    local cur = {}
    local cur_wait = nil
    local i = 1
    local n = #units
    while i <= n do
        local u = units[i]
        if u == 0x000A then
            lines[#lines + 1] = { text = utf16_units_to_utf8(cur), wait = cur_wait }
            cur = {}
            cur_wait = nil
            i = i + 1
        elseif u == 0x0010 then
            local argc = units[i + 1] or 0
            local tag = units[i + 2] or 0
            if argc > 16 then argc = 0 end
            if tag == TAG_WAIT_SCROLL then
                cur_wait = "scroll"
            elseif tag == TAG_WAIT_CLEAR then
                cur_wait = "clear"
            end
            i = i + 2 + argc
        elseif u >= 0x0020 then
            cur[#cur + 1] = u
            i = i + 1
        else
            i = i + 1
        end
    end
    if #cur > 0 or #lines == 0 then
        lines[#lines + 1] = { text = utf16_units_to_utf8(cur), wait = cur_wait }
    end
    return lines
end

-- Splits parsed lines into pages emitted only as the game reaches each one.
-- Clears (0xBE01) and scroll pauses (0xBE00) start a new event so lines are
-- neither emitted early nor double-counted across scrolled rows.
local function build_pages(lines, row_count)
    local max_rows = (row_count and row_count > 0) and row_count or 2
    local pages = {}
    local start_idx = 0
    local batch = {}

    local function flush()
        if #batch == 0 then return end
        local strs = {}
        for i = 1, #batch do
            strs[i] = batch[i].text
        end
        local joined = table.concat(strs, "\n")
        if joined:gsub("[%s\u{3000}]", "") ~= "" then
            pages[#pages + 1] = {
                start_line = start_idx,
                lines = strs,
                text = joined,
                emitted = false,
            }
        end
        batch = {}
    end

    for idx = 1, #lines do
        local line = lines[idx]
        if #batch == 0 then
            start_idx = idx - 1
        end
        batch[#batch + 1] = line
        if line.wait == "clear" or line.wait == "scroll" or #batch >= max_rows then
            flush()
        end
    end
    flush()
    return pages
end

local function is_pane_visible(pane)
    if not valid_ptr(pane) then return false end
    local cur = pane
    for _ = 1, 8 do
        local flags = mem.u8(cur + PANE_FLAGS)
        if not flags or (flags & 1) == 0 then return false end
        local origin = mem.u8(cur + PANE_ORIGIN) or 0
        if (origin & 0x10) ~= 0 then
            local alpha = mem.u8(cur + PANE_GLB_ALPHA)
            if not alpha or alpha == 0 then return false end
        end
        local parent = mem.u32(cur + PANE_PARENT)
        if not valid_ptr(parent) then break end
        cur = parent
    end
    return true
end

local function root_screen_info(pane)
    local cur = pane
    local root_w = 400
    for _ = 1, 8 do
        local parent = mem.u32(cur + PANE_PARENT)
        if not valid_ptr(parent) then
            local w = mem.f32(cur + PANE_SIZE_X)
            if w and math.abs(w - 320) < 2 then
                root_w = 320
            end
            break
        end
        cur = parent
    end
    return root_w == 320 and "bottom" or "top", root_w
end

local function pane_top_left(pane, screen_w)
    local tx = mem.f32(pane + PANE_MTX_TX) or 0
    local ty = mem.f32(pane + PANE_MTX_TY) or 0
    local sx = mem.f32(pane + PANE_SIZE_X) or 0
    local sy = mem.f32(pane + PANE_SIZE_Y) or 0
    local base = (mem.u8(pane + PANE_ORIGIN) or 0) & 0x0F
    local ox = (base % 3) * 0.5
    local oy = (base // 3) * 0.5
    return (screen_w * 0.5) + tx - ox * sx, 120.0 - ty - oy * sy
end

local function read_disp_glyphs(pane)
    local disp = mem.u32(pane + PANE_DISP_BUF)
    if not valid_ptr(disp) then return nil end
    local count = mem.u16(disp + DISP_COUNT)
    if not count or count == 0 or count > 256 then return nil end
    local raw = mem.read(disp + DISP_GLYPHS, count * DISP_GLYPH_STRIDE)
    if not raw or #raw < DISP_GLYPH_STRIDE then return nil end
    local items = {}
    local n = #raw // DISP_GLYPH_STRIDE
    for i = 1, n do
        local off = (i - 1) * DISP_GLYPH_STRIDE + 1
        local w, y0, x0, y1 = string.unpack("<ffff", raw, off)
        items[i] = { x = x0, w = w, y0 = y0, y1 = y1 }
    end
    return items
end

-- Reads rows belonging to a PrintSystem.
local function read_rows(ps)
    local rows_ptr = mem.u32(ps + PS_ROWS)
    local row_cnt = mem.u8(ps + PS_ROW_COUNT) or 0
    if not valid_ptr(rows_ptr) or row_cnt == 0 or row_cnt > 8 then return {} end
    local rows = {}
    for i = 0, row_cnt - 1 do
        local pane = mem.u32(rows_ptr + i * ROW_STRIDE)
        if valid_ptr(pane) and mem.u32(pane) == TEXTBOX_VT then
            rows[#rows + 1] = {
                pane = pane,
                text = read_pane_str(pane),
                visible = is_pane_visible(pane),
            }
        end
    end
    return rows
end

local function split_lines(s)
    local out = {}
    local start = 1
    while true do
        local pos = s:find("\n", start, true)
        if not pos then
            out[#out + 1] = s:sub(start)
            break
        end
        out[#out + 1] = s:sub(start, pos - 1)
        start = pos + 1
    end
    return out
end

local function utf8_prefix_match(pane_text, line_text)
    if pane_text == "" or line_text == "" then return false end
    local first_cp = utf8.codepoint(line_text, 1)
    if not first_cp then return false end
    local first_ch = utf8.char(first_cp)
    if pane_text:sub(1, #first_ch) ~= first_ch then return false end
    return line_text:sub(1, #pane_text) == pane_text or pane_text:sub(1, #line_text) == line_text
end

-- Computes exact 400x240 (or 320x240) layout for the active page by matching each
-- page line to the nw::lyt::TextBox pane currently displaying it (either one pane
-- per row, or a single multi-line pane as on the Options screen).
local function compute_layout(entry, page)
    local rows = read_rows(entry.ps)
    if #rows == 0 then return nil end

    local screen, screen_w
    local line_panes = {}

    -- First check if one visible pane holds multiple lines separated by \n (Options).
    local single_pane = nil
    for _, r in ipairs(rows) do
        if r.visible and r.text ~= "" and (r.text == page.text or (page.text:sub(1, #r.text) == r.text and r.text:find("\n", 1, true))) then
            single_pane = r
            break
        end
    end

    local glyphs = {}
    local min_x, min_y, max_x, max_y
    local drawn_count = 0

    local function include_cell(x, y, w, h)
        if not min_x or x < min_x then min_x = x end
        if not min_y or y < min_y then min_y = y end
        if not max_x or x + w > max_x then max_x = x + w end
        if not max_y or y + h > max_y then max_y = y + h end
        drawn_count = drawn_count + 1
    end

    if single_pane then
        local pane = single_pane.pane
        screen, screen_w = root_screen_info(pane)
        local disp = read_disp_glyphs(pane)
        if not disp then return nil end
        local left, top = pane_top_left(pane, screen_w)
        local line_h = mem.f32(pane + PANE_LINE_H) or 19.0
        local base_y1 = disp[1] and disp[1].y1 or 0
        local pane_lines = split_lines(single_pane.text)
        local disp_idx = 1
        for li = 1, #page.lines do
            if li > 1 then
                glyphs[#glyphs + 1] = false
            end
            local expected_line = page.lines[li]
            local expected_len = text.len(expected_line)
            local shown_line = pane_lines[li]
            local shown_len = shown_line and text.len(shown_line) or 0
            local row_start = disp_idx
            local cps = {}
            for _, cp in utf8.codes(expected_line) do
                cps[#cps + 1] = utf8.char(cp)
            end
            for ci = 1, #cps do
                if ci <= shown_len and disp[disp_idx] then
                    local g = disp[disp_idx]
                    local next_g = (ci < shown_len) and disp[disp_idx + 1] or nil
                    if cps[ci] == " " or cps[ci] == "\u{3000}" then
                        glyphs[#glyphs + 1] = false
                    else
                        local gx = left + g.x
                        local gy = top + (g.y1 - base_y1)
                        local adv = (next_g and math.abs(next_g.y1 - g.y1) < 1.0 and next_g.x > g.x)
                            and (next_g.x - g.x) or g.w
                        local gw = (g.w > 0 and adv > g.w * 1.45) and g.w or math.max(adv, 4.0)
                        glyphs[#glyphs + 1] = { gx, gy, gw, line_h }
                        include_cell(gx, gy, gw, line_h)
                    end
                    disp_idx = disp_idx + 1
                else
                    glyphs[#glyphs + 1] = false
                end
            end
            -- Advance past any unmatched chars on that line if pane had more.
            if shown_len > expected_len then
                disp_idx = row_start + shown_len
            end
        end
    else
        -- Multi-pane mode: match each line of the page to a distinct visible pane.
        local used = {}
        for li = 1, #page.lines do
            local line_text = page.lines[li]
            for ri, r in ipairs(rows) do
                if not used[ri] and r.visible and r.text ~= "" and (r.text == line_text or utf8_prefix_match(r.text, line_text)) then
                    line_panes[li] = r
                    used[ri] = true
                    break
                end
            end
        end

        for li = 1, #page.lines do
            if li > 1 then
                glyphs[#glyphs + 1] = false
            end
            local expected_line = page.lines[li]
            local expected_len = text.len(expected_line)
            local r = line_panes[li]
            local disp = r and read_disp_glyphs(r.pane) or nil
            if r and disp then
                if not screen then
                    screen, screen_w = root_screen_info(r.pane)
                end
                local left, top = pane_top_left(r.pane, screen_w)
                local line_h = mem.f32(r.pane + PANE_LINE_H) or 19.0
                local shown_len = math.min(#disp, text.len(r.text), expected_len)
                local cps = {}
                for _, cp in utf8.codes(expected_line) do
                    cps[#cps + 1] = utf8.char(cp)
                end
                for ci = 1, #cps do
                    if ci <= shown_len then
                        local g = disp[ci]
                        local next_g = (ci < shown_len) and disp[ci + 1] or nil
                        if cps[ci] == " " or cps[ci] == "\u{3000}" then
                            glyphs[#glyphs + 1] = false
                        else
                            local gx = left + g.x
                            local gy = top
                            local adv = (next_g and next_g.x > g.x) and (next_g.x - g.x) or g.w
                            local gw = (g.w > 0 and adv > g.w * 1.45) and g.w or math.max(adv, 4.0)
                            glyphs[#glyphs + 1] = { gx, gy, gw, line_h }
                            include_cell(gx, gy, gw, line_h)
                        end
                    else
                        glyphs[#glyphs + 1] = false
                    end
                end
            else
                for _ = 1, expected_len do
                    glyphs[#glyphs + 1] = false
                end
            end
        end
    end

    if drawn_count == 0 or not screen then return nil end
    -- Battle slides hidden dialogue panes off-screen (e.g. ty = 896..1000) while keeping flags = 1.
    if not min_x or max_x <= 0 or min_x >= screen_w or max_y <= 0 or min_y >= 240 then
        return nil
    end
    local box_pad_x = 12
    local box_pad_y = 6
    local bx = math.max(0, min_x - box_pad_x)
    local by = math.max(0, min_y - box_pad_y)
    local bw = math.min(screen_w - bx, (max_x - min_x) + box_pad_x * 2)
    local bh = math.min(240 - by, (max_y - min_y) + box_pad_y * 2)
    return {
        screen = screen,
        space = { screen_w, 240 },
        box = { bx, by, bw, bh },
        glyphs = glyphs,
    }, drawn_count
end

local entries = {} -- keyed by PrintSystem address
local choices = {} -- keyed by ChoiceView address
local ui_panes = {} -- standalone TextBox descriptions/prompts keyed by pane address
local bubble_groups = {} -- LR=BUBBLE_CALLER choice panes grouped by parent pane address
local bubble_panes = {} -- flat set of tracked bubble panes for DrawSelf
local bubble_state = {} -- emitted/shown tracking keyed by parent pane address
local last_drawn_tick = {} -- on_frame tick when DrawSelf last drew a tracked pane
local frame_tick = 0
local active_choice_cursor = nil

local function was_pane_drawn(pane)
    local t = last_drawn_tick[pane]
    return t ~= nil and (frame_tick - t) <= 4
end

local function trim_newlines(s)
    s = s:gsub("^\n+", ""):gsub("\n+$", "")
    return s
end

local function is_jp_prose(s)
    if s == "" then return false end
    local has_jp = false
    local only_dummy = true
    for _, cp in utf8.codes(s) do
        if (cp >= 0x3041 and cp <= 0x30FF) or (cp >= 0x4E00 and cp <= 0x9FFF) then
            has_jp = true
        end
        -- Ignore layout dummy glyphs ("０１２３", "あああ", digits, currency, separators).
        if not (cp == 0x3042 or cp == 0x3000 or cp == 0x0A or cp == 0x20
            or (cp >= 0x30 and cp <= 0x39) or (cp >= 0xFF10 and cp <= 0xFF19)
            or cp == 0x5186 or cp == 0x25CB or cp == 0xFF0D or cp == 0x30FC or cp == 0x2E) then
            only_dummy = false
        end
    end
    return has_jp and not only_dummy
end

local function is_ui_desc_pane(pane, s)
    if not is_jp_prose(s) then return false end
    local sx = mem.f32(pane + PANE_SIZE_X) or 0
    local slen = text.len(s)
    if s:find("\n", 1, true) and sx >= 180 and slen >= 8 then
        return true
    end
    if sx >= 240 and slen >= 8 then
        if s:find("\u{3000}", 1, true) or s:find("？", 1, true)
            or s:find("。", 1, true) or s:find("！", 1, true)
            or s:find("ください", 1, true) then
            return true
        end
    end
    return false
end

local function clear_ui_pane(pane, u)
    if u and u.shown then
        reader.layout(pane, nil)
        u.shown = false
        u.last_sig = nil
    end
end

local function clear_bubble_group(parent)
    local bs = bubble_state[parent]
    if bs and bs.shown then
        reader.layout(parent, nil)
        bs.shown = false
        bs.last_sig = nil
    end
end

local function text_origin_x(pane, left)
    local align = mem.u8(pane + PANE_TEXT_ALIGN) or 0
    if align == 1 then
        return left + (mem.f32(pane + PANE_SIZE_X) or 0) * 0.5
    elseif align == 2 then
        return left + (mem.f32(pane + PANE_SIZE_X) or 0)
    end
    return left
end

local function compute_single_textbox_layout(pane, lines_list)
    local screen, screen_w = root_screen_info(pane)
    local disp = read_disp_glyphs(pane)
    if not disp then return nil, 0 end
    local pane_text = read_pane_str(pane)
    local pane_lines = split_lines(pane_text)
    local left, top = pane_top_left(pane, screen_w)
    left = text_origin_x(pane, left)
    local line_h = mem.f32(pane + PANE_LINE_H) or 19.0
    local base_y1 = disp[1] and disp[1].y1 or 0
    local glyphs = {}
    local min_x, min_y, max_x, max_y
    local drawn = 0
    local disp_idx = 1

    for li = 1, #lines_list do
        if li > 1 then
            glyphs[#glyphs + 1] = false
        end
        local expected_line = lines_list[li]
        local expected_len = text.len(expected_line)
        local shown_line = pane_lines[li]
        local shown_len = shown_line and text.len(shown_line) or 0
        local row_start = disp_idx
        local cps = {}
        for _, cp in utf8.codes(expected_line) do
            cps[#cps + 1] = utf8.char(cp)
        end
        for ci = 1, #cps do
            if ci <= shown_len and disp[disp_idx] then
                local g = disp[disp_idx]
                local next_g = (ci < shown_len) and disp[disp_idx + 1] or nil
                if cps[ci] == " " or cps[ci] == "\u{3000}" then
                    glyphs[#glyphs + 1] = false
                else
                    local gx = left + g.x
                    local gy = top + (g.y1 - base_y1)
                    local adv = (next_g and math.abs(next_g.y1 - g.y1) < 1.0 and next_g.x > g.x)
                        and (next_g.x - g.x) or g.w
                    local gw = (g.w > 0 and adv > g.w * 1.45) and g.w or math.max(adv, 4.0)
                    glyphs[#glyphs + 1] = { gx, gy, gw, line_h }
                    if not min_x or gx < min_x then min_x = gx end
                    if not min_y or gy < min_y then min_y = gy end
                    if not max_x or gx + gw > max_x then max_x = gx + gw end
                    if not max_y or gy + line_h > max_y then max_y = gy + line_h end
                    drawn = drawn + 1
                end
                disp_idx = disp_idx + 1
            else
                glyphs[#glyphs + 1] = false
            end
        end
        if shown_len > expected_len then
            disp_idx = row_start + shown_len
        end
    end

    if drawn == 0 or not min_x or max_x <= 0 or min_x >= screen_w or max_y <= 0 or min_y >= 240 then
        return nil, 0
    end
    local box_pad_x, box_pad_y = 10, 6
    local bx = math.max(0, min_x - box_pad_x)
    local by = math.max(0, min_y - box_pad_y)
    local bw = math.min(screen_w - bx, (max_x - min_x) + box_pad_x * 2)
    local bh = math.min(240 - by, (max_y - min_y) + box_pad_y * 2)
    return {
        screen = screen,
        space = { screen_w, 240 },
        box = { bx, by, bw, bh },
        glyphs = glyphs,
    }, drawn
end

local function compute_bubble_group_layout(group_panes, owned_panes)
    local items = {}
    for pane in pairs(group_panes) do
        if valid_ptr(pane) and mem.u32(pane) == TEXTBOX_VT and not owned_panes[pane] and is_pane_visible(pane) and was_pane_drawn(pane) then
            local s = trim_newlines(read_pane_str(pane))
            local disp = s ~= "" and read_disp_glyphs(pane) or nil
            if s ~= "" and disp then
                local screen, screen_w = root_screen_info(pane)
                local left, top = pane_top_left(pane, screen_w)
                local sy = mem.f32(pane + PANE_SIZE_Y) or 19.0
                local line_h = mem.f32(pane + PANE_LINE_H) or 19.0
                local gy = top + math.max(0, (sy - line_h) * 0.5)
                if gy + line_h > 0 and gy < 240 and left < screen_w then
                    items[#items + 1] = {
                        pane = pane,
                        text = s,
                        screen = screen,
                        screen_w = screen_w,
                        left = left,
                        gy = gy,
                        line_h = line_h,
                        disp = disp,
                    }
                end
            end
        end
    end
    if #items == 0 then return nil, nil end
    table.sort(items, function(a, b) return a.gy < b.gy end)

    local screen = items[1].screen
    local screen_w = items[1].screen_w
    local lines, glyphs = {}, {}
    local min_x, min_y, max_x, max_y
    local drawn = 0
    for idx, it in ipairs(items) do
        if idx > 1 then glyphs[#glyphs + 1] = false end
        lines[#lines + 1] = it.text
        local cps = {}
        for _, cp in utf8.codes(it.text) do cps[#cps + 1] = utf8.char(cp) end
        local shown_len = math.min(#it.disp, #cps)
        for ci = 1, #cps do
            if ci <= shown_len and cps[ci] ~= " " and cps[ci] ~= "\u{3000}" then
                local g = it.disp[ci]
                local next_g = (ci < shown_len) and it.disp[ci + 1] or nil
                local gx = it.left + g.x
                local adv = (next_g and next_g.x > g.x) and (next_g.x - g.x) or g.w
                local gw = (g.w > 0 and adv > g.w * 1.45) and g.w or math.max(adv, 4.0)
                glyphs[#glyphs + 1] = { gx, it.gy, gw, it.line_h }
                if not min_x or gx < min_x then min_x = gx end
                if not min_y or it.gy < min_y then min_y = it.gy end
                if not max_x or gx + gw > max_x then max_x = gx + gw end
                if not max_y or it.gy + it.line_h > max_y then max_y = it.gy + it.line_h end
                drawn = drawn + 1
            else
                glyphs[#glyphs + 1] = false
            end
        end
    end
    if drawn == 0 or not min_x or max_x <= 0 or min_x >= screen_w or max_y <= 0 or min_y >= 240 then
        return nil, nil
    end
    local box_pad_x, box_pad_y = 10, 6
    local bx = math.max(0, min_x - box_pad_x)
    local by = math.max(0, min_y - box_pad_y)
    local bw = math.min(screen_w - bx, (max_x - min_x) + box_pad_x * 2)
    local bh = math.min(240 - by, (max_y - min_y) + box_pad_y * 2)
    return table.concat(lines, "\n"), {
        screen = screen,
        space = { screen_w, 240 },
        box = { bx, by, bw, bh },
        glyphs = glyphs,
    }
end

local function clear_entry_layout(ps, entry)
    if entry.shown then
        reader.layout(ps, nil)
        entry.shown = false
        entry.last_drawn = -1
    end
end

local function clear_choice(co, c)
    if c.shown then
        reader.layout(co, nil)
        c.shown = false
    end
    if active_choice_cursor == co then
        reader.cursor(nil)
        active_choice_cursor = nil
    end
end

local function is_choice_vt(vt)
    return vt == CHOICE_VT_1 or vt == CHOICE_VT_2
end

local function read_choice_cursor(co, count)
    local ctrl = mem.u32(co + CHOICE_CTRL)
    local cur_active = valid_ptr(ctrl) and (mem.u8(ctrl + CHOICE_CTRL_ACTIVE) or 0) ~= 0
    local cur_group = cur_active and mem.u32(ctrl + CHOICE_CTRL_GROUP) or nil
    local cur_idx = cur_active and mem.u32(ctrl + CHOICE_CTRL_IDX) or nil
    for i = 0, count - 1 do
        local item = co + CHOICE_ITEMS + i * CHOICE_ITEM_STRIDE
        local st = mem.u8(item + 0x10) or 0
        if st == 2 then
            return i
        end
        if cur_active and mem.u32(item + 0x08) == cur_group and mem.u32(item + 0x0C) == cur_idx then
            return i
        end
    end
    return -1
end

local function compute_choice_layout(co, c)
    local count = mem.u32(co + CHOICE_COUNT) or 0
    if count == 0 or count > 16 then return nil, nil, nil end
    local lines = {}
    local glyphs = {}
    local min_x, min_y, max_x, max_y
    local drawn = 0
    -- ChoiceView's root pane can be 320px wide on both screens; choice_data+0x04
    -- reliably identifies the screen (0 = top 400x240, 1 = bottom 320x240).
    local cd = mem.u32(co + 0x08)
    local is_bottom = valid_ptr(cd) and (mem.u32(cd + 0x04) or 0) == 1
    local screen = is_bottom and "bottom" or "top"
    local screen_w = is_bottom and 320 or 400

    for i = 0, count - 1 do
        local item = co + CHOICE_ITEMS + i * CHOICE_ITEM_STRIDE
        local slot = mem.u32(item + 0x00)
        local enabled = mem.u8(item + 0x04) or 0
        local pane = slot and c.panes[slot] or nil
        if enabled == 0 or not valid_ptr(pane) or mem.u32(pane) ~= TEXTBOX_VT or not is_pane_visible(pane) then
            return nil, nil, nil
        end
        local s = read_pane_str(pane)
        if s == "" then return nil, nil, nil end
        local disp = read_disp_glyphs(pane)
        if not disp then return nil, nil, nil end
        if i > 0 then
            glyphs[#glyphs + 1] = false
        end
        lines[#lines + 1] = s
        local left, top = pane_top_left(pane, screen_w)
        local sy = mem.f32(pane + PANE_SIZE_Y) or 19.0
        local line_h = mem.f32(pane + PANE_LINE_H) or 19.0
        local gy = top + math.max(0, (sy - line_h) * 0.5)
        local cps = {}
        for _, cp in utf8.codes(s) do
            cps[#cps + 1] = utf8.char(cp)
        end
        local shown_len = math.min(#disp, #cps)
        for ci = 1, #cps do
            if ci <= shown_len and cps[ci] ~= " " and cps[ci] ~= "\u{3000}" then
                local g = disp[ci]
                local next_g = (ci < shown_len) and disp[ci + 1] or nil
                local gx = left + g.x
                local adv = (next_g and next_g.x > g.x) and (next_g.x - g.x) or g.w
                local gw = (g.w > 0 and adv > g.w * 1.45) and g.w or math.max(adv, 4.0)
                glyphs[#glyphs + 1] = { gx, gy, gw, line_h }
                if not min_x or gx < min_x then min_x = gx end
                if not min_y or gy < min_y then min_y = gy end
                if not max_x or gx + gw > max_x then max_x = gx + gw end
                if not max_y or gy + line_h > max_y then max_y = gy + line_h end
                drawn = drawn + 1
            else
                glyphs[#glyphs + 1] = false
            end
        end
    end

    if drawn == 0 then return nil, nil, nil end
    if not min_x or max_x <= 0 or min_x >= screen_w or max_y <= 0 or min_y >= 240 then
        return nil, nil, nil
    end
    local box_pad_x, box_pad_y = 10, 6
    local bx = math.max(0, min_x - box_pad_x)
    local by = math.max(0, min_y - box_pad_y)
    local bw = math.min(screen_w - bx, (max_x - min_x) + box_pad_x * 2)
    local bh = math.min(240 - by, (max_y - min_y) + box_pad_y * 2)
    return table.concat(lines, "\n"), {
        screen = screen,
        space = { screen_w, 240 },
        box = { bx, by, bw, bh },
        glyphs = glyphs,
    }, count
end

local function emit_page(ps, entry, page_idx)
    local page = entry.pages[page_idx]
    if not page or page.emitted then return end
    page.emitted = true
    local id = #entry.pages > 1 and (entry.id .. "." .. page_idx) or entry.id
    reader.emit{
        text = page.text,
        id = id,
        window = ps,
        meta = {
            page = page_idx,
            pages = #entry.pages,
            caller = string.format("%08X", entry.caller or 0),
        },
    }
    entry.current_page = page_idx
    entry.shown = false
    entry.last_drawn = -1
    entry.last_sig = nil
end

local function find_active_page_index(entry)
    local line_u32 = mem.u32(entry.ps + PS_LINE_IDX) or 0
    local state = mem.u8(entry.ps + PS_STATE) or 0
    local rows = read_rows(entry.ps)

    -- Advance sequentially so future pages past 0xBE00 / 0xBE01 are never emitted early.
    local cur = entry.current_page or 0
    if cur == 0 then
        -- First page is ready as soon as its first character appears in a visible pane,
        -- or right after PrintSystem starts displaying.
        local p1 = entry.pages[1]
        if not p1 then return 0 end
        for _, r in ipairs(rows) do
            if r.visible and r.text ~= "" and (r.text == p1.text or utf8_prefix_match(r.text, p1.lines[1])) then
                return 1
            end
        end
        if state == 2 or state == 0 then
            return 1
        end
        return 0
    end

    local next_idx = cur + 1
    local np = entry.pages[next_idx]
    if not np then return cur end
    if line_u32 >= np.start_line and (state == 4 or state == 6 or state == 0 or state == 2) then
        -- Require the pane to actually begin showing the next page's first line.
        for _, r in ipairs(rows) do
            if r.visible and r.text ~= "" and (r.text == np.text or utf8_prefix_match(r.text, np.lines[1])) then
                return next_idx
            end
        end
    end
    return cur
end

local function register_print_system(ps, strbuf_ptr, caller)
    if not valid_ptr(ps) then return end
    local enabled = mem.u8(ps + PS_ENABLED)
    if not enabled or enabled == 0 or enabled >= 128 then return end
    local units, hash = read_strbuf(strbuf_ptr)
    if not units or not hash then return end
    local row_cnt = mem.u8(ps + PS_ROW_COUNT) or 2
    local lines = parse_lines(units)
    local pages = build_pages(lines, row_cnt)
    if #pages == 0 then return end

    if entries[ps] then
        clear_entry_layout(ps, entries[ps])
    end
    entries[ps] = {
        ps = ps,
        vt = mem.u32(ps + PS_VT),
        strbuf = mem.u32(ps + PS_STRBUF),
        id = hash,
        caller = caller,
        pages = pages,
        current_page = 0,
        shown = false,
        last_drawn = -1,
        last_frame = 0,
        last_sig = nil,
    }
end

-- Wait until SetText finishes copying the StrBuf into [ps + 0x08] by reading cpu.r1 directly.
reader.hook(SET_STR, function(cpu)
    local ps = cpu.r0
    if not valid_ptr(ps) then return end
    register_print_system(ps, cpu.r1, cpu.lr or 0)
end)

reader.hook(CHOICE_SETUP, function(cpu)
    local co = cpu.r0
    local item = cpu.r1
    if not valid_ptr(co) or not valid_ptr(item) then return end
    local vt = mem.u32(co)
    if not is_choice_vt(vt) then return end
    local c = choices[co]
    if not c then
        c = { vt = vt, panes = {}, emitted_text = nil, shown = false, last_sig = nil, last_cursor = nil }
        choices[co] = c
    end
end)

reader.hook(CHOICE_GET_PANE, function(cpu)
    local co = cpu.r9
    local item = cpu.r6
    local pane = cpu.r0
    if not valid_ptr(co) or not valid_ptr(item) or not valid_ptr(pane) then return end
    local vt = mem.u32(co)
    if not is_choice_vt(vt) then return end
    local slot = cpu.r5
    if not slot or slot >= 16 then return end
    local c = choices[co]
    if not c then
        c = { vt = vt, panes = {}, emitted_text = nil, shown = false, last_sig = nil, last_cursor = nil }
        choices[co] = c
    end
    c.panes[slot] = pane
end)

reader.hook(TB_SETSTR, function(cpu)
    local pane = cpu.r0
    local str_ptr = cpu.r1
    local lr = cpu.lr or 0
    if lr == LR_RES_INIT or lr == LR_PRINT_SYS or lr == LR_CHOICE_VIEW then return end
    if not valid_ptr(pane) or not valid_ptr(str_ptr) then return end
    if mem.u32(pane) ~= TEXTBOX_VT then return end

    local units = read_gf_units(str_ptr, 512, nil)
    if not units or #units == 0 then
        if ui_panes[pane] then
            clear_ui_pane(pane, ui_panes[pane])
            ui_panes[pane] = nil
        end
        return
    end
    local clean = strip_control_units(units)
    local s = (#clean > 0) and trim_newlines(utf16_units_to_utf8(clean)) or ""

    if lr == BUBBLE_CALLER then
        local parent = mem.u32(pane + PANE_PARENT)
        if valid_ptr(parent) and s ~= "" then
            local g = bubble_groups[parent]
            if not g then
                g = {}
                bubble_groups[parent] = g
                bubble_state[parent] = { emitted_text = nil, shown = false, last_sig = nil }
            end
            g[pane] = true
            bubble_panes[pane] = true
        end
        return
    end

    if is_ui_desc_pane(pane, s) then
        local prev = ui_panes[pane]
        if prev and prev.text == s then return end
        if prev then clear_ui_pane(pane, prev) end
        ui_panes[pane] = {
            text = s,
            lines = split_lines(s),
            emitted_text = nil,
            shown = false,
            last_sig = nil,
        }
    elseif ui_panes[pane] then
        clear_ui_pane(pane, ui_panes[pane])
        ui_panes[pane] = nil
    end
end)

reader.hook(TB_DRAWSELF, function(cpu)
    local p = cpu.r0
    if ui_panes[p] or bubble_panes[p] then
        last_drawn_tick[p] = frame_tick
    end
end)

reader.on_frame(function(frame)
    frame_tick = frame_tick + 1
    local owned_panes = {}
    for ps, entry in pairs(entries) do
        local vt = mem.u32(ps + PS_VT)
        if not vt or vt ~= entry.vt then
            clear_entry_layout(ps, entry)
            entries[ps] = nil
        else
            local rows = read_rows(ps)
            for _, r in ipairs(rows) do
                owned_panes[r.pane] = true
            end
            local state = mem.u8(ps + PS_STATE) or 0
            -- Options (DllConfig) updates row 0's TextBox directly without calling SetText.
            if state == 0 and (entry.current_page or 0) >= #entry.pages then
                local vis_pane = nil
                local vis_count = 0
                for _, r in ipairs(rows) do
                    if r.visible and r.text ~= "" then
                        vis_pane = r
                        vis_count = vis_count + 1
                    end
                end
                local cur_page = entry.pages[entry.current_page or 0]
                if vis_count == 1 and vis_pane.text:find("\n", 1, true)
                    and (not cur_page or vis_pane.text ~= cur_page.text)
                    and vis_pane.text:gsub("[%s\u{3000}]", "") ~= "" then
                    entry.id = text.hash(vis_pane.text)
                    entry.pages = { {
                        start_line = 0,
                        lines = split_lines(vis_pane.text),
                        text = vis_pane.text,
                        emitted = false,
                    } }
                    entry.current_page = 0
                    clear_entry_layout(ps, entry)
                end
            end
            local target_page = find_active_page_index(entry)
            if target_page > (entry.current_page or 0) then
                emit_page(ps, entry, target_page)
            end
            local page_idx = entry.current_page or 0
            local page = entry.pages[page_idx]
            if page then
                local layout, drawn = compute_layout(entry, page)
                if not layout then
                    clear_entry_layout(ps, entry)
                else
                    local typing = (state == 4)
                    local sig = string.format("%d:%d:%d:%d:%d",
                        page_idx, drawn, math.floor(layout.box[1]), math.floor(layout.box[2]), math.floor(layout.box[3]))
                    local due = (not entry.shown)
                        or (not typing and sig ~= entry.last_sig)
                        or (typing and (frame - entry.last_frame) >= TYPING_REPORT_FRAMES and sig ~= entry.last_sig)
                    if due then
                        reader.layout(ps, layout)
                        entry.shown = true
                        entry.last_drawn = drawn
                        entry.last_sig = sig
                        entry.last_frame = frame
                    end
                end
            end
        end
    end

    for _, c in pairs(choices) do
        for _, p in pairs(c.panes) do
            owned_panes[p] = true
        end
    end

    -- Standalone TextBox descriptions/prompts (Bag, Summary, PC Menu, Mart Buy).
    for pane, u in pairs(ui_panes) do
        if mem.u32(pane) ~= TEXTBOX_VT then
            clear_ui_pane(pane, u)
            ui_panes[pane] = nil
            last_drawn_tick[pane] = nil
        elseif owned_panes[pane] or not is_pane_visible(pane) or not was_pane_drawn(pane) then
            clear_ui_pane(pane, u)
        else
            local live = trim_newlines(read_pane_str(pane))
            if live == "" or live ~= u.text then
                clear_ui_pane(pane, u)
            else
                local layout, drawn = compute_single_textbox_layout(pane, u.lines)
                if not layout then
                    clear_ui_pane(pane, u)
                else
                    if u.emitted_text ~= u.text then
                        reader.emit{
                            text = u.text,
                            id = text.hash(u.text),
                            window = pane,
                        }
                        u.emitted_text = u.text
                        u.shown = false
                        u.last_sig = nil
                    end
                    local sig = string.format("%d:%d:%d:%d",
                        drawn, math.floor(layout.box[1]), math.floor(layout.box[2]), math.floor(layout.box[3]))
                    if not u.shown or sig ~= u.last_sig then
                        reader.layout(pane, layout)
                        u.shown = true
                        u.last_sig = sig
                    end
                end
            end
        end
    end

    -- Bubble / menu choice lists (LR=BUBBLE_CALLER, e.g. Mart Buy/Sell/Cancel).
    for parent, g in pairs(bubble_groups) do
        local alive = false
        for pane in pairs(g) do
            if valid_ptr(pane) and mem.u32(pane) == TEXTBOX_VT then
                alive = true
            else
                g[pane] = nil
                bubble_panes[pane] = nil
                last_drawn_tick[pane] = nil
            end
        end
        if not alive then
            clear_bubble_group(parent)
            bubble_groups[parent] = nil
            bubble_state[parent] = nil
        else
            local choice_text, layout = compute_bubble_group_layout(g, owned_panes)
            if not choice_text or not layout then
                clear_bubble_group(parent)
            else
                local bs = bubble_state[parent]
                if bs.emitted_text ~= choice_text then
                    reader.emit{
                        text = choice_text,
                        channel = "choice",
                        id = text.hash(choice_text),
                        window = parent,
                    }
                    bs.emitted_text = choice_text
                    bs.shown = false
                    bs.last_sig = nil
                end
                local sig = string.format("%s:%d:%d:%d",
                    choice_text, math.floor(layout.box[1]), math.floor(layout.box[2]), math.floor(layout.box[3]))
                if not bs.shown or sig ~= bs.last_sig then
                    reader.layout(parent, layout)
                    bs.shown = true
                    bs.last_sig = sig
                end
            end
        end
    end

    -- Emit choices after dialogue so a dialogue line on the same frame never clears the choice.
    for co, c in pairs(choices) do
        local vt = mem.u32(co)
        if not vt or vt ~= c.vt then
            clear_choice(co, c)
            choices[co] = nil
        else
            local choice_text, layout, count = compute_choice_layout(co, c)
            if not choice_text or not layout then
                clear_choice(co, c)
            else
                if c.emitted_text ~= choice_text then
                    reader.emit{
                        text = choice_text,
                        channel = "choice",
                        id = text.hash(choice_text),
                        window = co,
                    }
                    c.emitted_text = choice_text
                    c.shown = false
                    c.last_sig = nil
                end
                local sig = string.format("%s:%d:%d:%d",
                    choice_text, math.floor(layout.box[1]), math.floor(layout.box[2]), math.floor(layout.box[3]))
                if not c.shown or sig ~= c.last_sig then
                    reader.layout(co, layout)
                    c.shown = true
                    c.last_sig = sig
                end
                local idx = read_choice_cursor(co, count)
                if active_choice_cursor ~= co or c.last_cursor ~= idx then
                    reader.cursor(idx)
                    active_choice_cursor = co
                    c.last_cursor = idx
                end
            end
        end
    end
end)

reader.on_state_loaded(function()
    for ps, entry in pairs(entries) do
        clear_entry_layout(ps, entry)
    end
    for co, c in pairs(choices) do
        clear_choice(co, c)
    end
    for pane, u in pairs(ui_panes) do
        clear_ui_pane(pane, u)
    end
    for parent in pairs(bubble_groups) do
        clear_bubble_group(parent)
    end
    entries = {}
    choices = {}
    ui_panes = {}
    bubble_groups = {}
    bubble_panes = {}
    bubble_state = {}
    last_drawn_tick = {}
    frame_tick = 0
    active_choice_cursor = nil
end)
