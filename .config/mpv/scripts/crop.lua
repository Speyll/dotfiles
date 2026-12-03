--[[
  crop.lua - lightweight visual crop tool for mpv (Lua + FFmpeg)

  Install:  ~/.config/mpv/scripts/crop.lua
  Toggle:   Ctrl+Shift+C

  While crop mode is active:
    mouse click     grab the selection / a handle (or start a new one) - it
                    follows the cursor (ratio-locked); click again to drop it
    Esc (grabbing)  undo the grab
    Ctrl+Shift+Arrows  move selection   Ctrl+Alt+Up/Down  resize selection
    0               free selection          1-9   ratio presets (see PRESETS)
    [  ]            previous / next ratio   R     reset selection
    Enter           export with FFmpeg      Esc   cancel

  Everything is drawn with mpv's own ASS OSD overlay. The export runs FFmpeg as
  an asynchronous subprocess (argument array, no shell).
]]

local mp    = require "mp"
local utils = require "mp.utils"
local msg   = require "mp.msg"

---------------------------------------------------------------------------
-- Configuration
---------------------------------------------------------------------------

local opts = {
    default_ratio   = "9:16",   -- preset name (see PRESETS) selected on entry
    ffmpeg          = "ffmpeg", -- executable name or absolute path
    container       = "mkv",    -- output extension (mkv takes any audio codec)
    suffix          = "_cropped",
    crf             = 18,
    preset          = "veryfast",
    copy_subtitles  = false,    -- also copy subtitle streams (can fail for mov_text)
    min_crop_px     = 16,       -- smallest selectable crop, in source pixels
    click_outside_draws = false, -- true: clicking empty video starts a new selection
    keyboard_step_px = 12,      -- keyboard move/resize increment, in source pixels
    strict_geometry = true,     -- refuse setups where crop coordinates could be wrong
    dim_alpha       = "70",     -- ASS alpha of the darkened area (00 opaque .. FF clear)
    accent          = "00D7FF", -- ASS colour (BGR) of the active preset
}

-- Aspect ratio presets. Add your own with R(w, h [, key]) - they are reachable
-- with [ and ]; give a key ("0".."9") to bind one of the number keys.
-- `free` = no constraint, `orig` = ratio of the source video.
local function R(a, b, key) return { name = a .. ":" .. b, r = a / b, key = key } end
local PRESETS = {
    { name = "Free",     free = true, key = "0" },
    { name = "Original", orig = true, key = "1" },
    R(16, 9, "2"), R(9, 16, "3"), R(4, 3, "4"), R(3, 4, "5"), R(1, 1, "6"),
    R(4, 5, "7"),  R(5, 4, "8"),  R(3, 2, "9"),
    R(2, 3), R(21, 9), R(9, 21), R(2, 1), R(1, 2),
}

---------------------------------------------------------------------------
-- State and small helpers
---------------------------------------------------------------------------

local S = {
    active = false, ri = 1,         -- crop mode on/off, current preset index
    sel = nil,                      -- selection, normalised to the video: {u1,v1,u2,v2}
    geo = nil,                      -- source geometry (see source_geometry)
    drag = nil, drag_timer = nil,
    was_paused = false,
    ov = nil,                       -- OSD overlay
    keys = {},                      -- temporary binding names
    job = nil,                      -- running export
    ffmpeg_ok = nil, ff_checking = false,
}

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function round(v) return math.floor(v + 0.5) end
local function even_floor(n) n = math.floor(n); return n - n % 2 end
local function even_round(n) return 2 * round(n / 2) end
local function osd(text, secs) mp.osd_message(text, secs or 3) end

local function find_preset(name)
    for i, p in ipairs(PRESETS) do if p.name == name then return i end end
    return 1
end

local leave_crop -- forward declaration

local function guarded(fn)  -- never leave mpv with half-working input state
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            msg.error("crop.lua: " .. tostring(err))
            if S.active then leave_crop("Crop: internal error (see mpv log)") end
        end
    end
end

---------------------------------------------------------------------------
-- Source file / track / geometry checks
---------------------------------------------------------------------------

local function source_path()
    local p = mp.get_property("path")
    if not p or p == "" then return nil, "no file loaded" end
    if p:find("^%a[%w+.-]*://") then
        return nil, "network streams and non-file sources are not supported"
    end
    local wd = mp.get_property("working-directory")
    if wd and wd ~= "" then p = utils.join_path(wd, p) end
    local info = utils.file_info(p)
    if not info or not info.is_file then return nil, "not a local file" end
    return p
end

local function video_track()
    local tl = mp.get_property_native("track-list")
    if type(tl) == "table" then
        for _, t in ipairs(tl) do
            if t.type == "video" and t.selected and not t.albumart then
                if t.external then return nil, "external video tracks are not supported" end
                return t
            end
        end
    end
    return nil, "no video track (audio-only file?)"
end

-- Geometry of the decoded video in the orientation FFmpeg will see it
-- (FFmpeg auto-rotates by container rotation metadata before -vf filters).
-- Returns { rw, rh = frame size, par = pixel aspect, dar = display aspect }.
local function source_geometry()
    local dp = mp.get_property_native("video-dec-params")
    if type(dp) ~= "table" or not dp.w or not dp.h or dp.w < 2 or dp.h < 2 then
        return nil, "no decoded video frame yet"
    end
    local vr = mp.get_property_native("video-rotate")
    if type(vr) == "number" and vr % 360 ~= 0 then
        return nil, "video-rotate is set - reset it first (user rotation is not supported)"
    end
    for _, prop in ipairs({ "video-zoom", "video-pan-x", "video-pan-y", "panscan" }) do
        if math.abs(mp.get_property_number(prop, 0)) > 1e-6 then
            return nil, prop .. " is not 0 - reset zoom/pan/panscan first"
        end
    end
    local vc = mp.get_property("video-crop")
    if vc and vc ~= "" then return nil, "video-crop is set - reset it first" end
    local vf = mp.get_property_native("vf")
    if type(vf) == "table" and #vf > 0 then
        return nil, "video filters (vf) are active - crop coordinates could be wrong"
    end
    local op = mp.get_property_native("video-out-params")
    if type(op) == "table" and op.w and (op.w ~= dp.w or op.h ~= dp.h) then
        return nil, "video size is changed by filters - unsupported"
    end
    local rot = (dp.rotate or 0) % 360
    if rot ~= 0 and rot ~= 90 and rot ~= 180 and rot ~= 270 then
        return nil, "unsupported video rotation (" .. tostring(dp.rotate) .. ")"
    end
    local par = dp.par
    if type(par) ~= "number" or par <= 0 then par = 1 end
    local rw, rh = dp.w, dp.h
    if rot == 90 or rot == 270 then rw, rh, par = rh, rw, 1 / par end
    return { rw = rw, rh = rh, par = par, dar = rw * par / rh, rot = rot }
end

-- Where the video is drawn, in OSD/window coordinates (same space as mouse-pos).
local function osd_rect()
    local d = mp.get_property_native("osd-dimensions")
    if type(d) ~= "table" or not d.w or d.w < 2 or d.h < 2 then return nil end
    local ml, mr, mt, mb = d.ml or 0, d.mr or 0, d.mt or 0, d.mb or 0
    local vw, vh = d.w - ml - mr, d.h - mt - mb
    if vw < 2 or vh < 2 then return nil end
    return { ww = d.w, wh = d.h, vx = ml, vy = mt, vw = vw, vh = vh }
end

-- Is the on-screen video shaped like the source we think we are cropping?
local function geometry_matches(geo, R)
    if not opts.strict_geometry then return true end
    local ov = mp.get_property_native("video-aspect-override")
    if (type(ov) == "number" and ov > 0) or mp.get_property_native("keepaspect") == false then
        return true -- stretched on purpose; fractions still map correctly
    end
    local ar = R.vw / R.vh
    return math.abs(ar / geo.dar - 1) <= 0.02 + 3 / math.min(R.vw, R.vh)
end

---------------------------------------------------------------------------
-- Selection maths. The selection lives in normalised video coordinates
-- (0..1 in both axes), so it survives window resizes and fullscreen.
-- Ratio lock: with k = ratio / source-display-aspect, du = k * dv.
---------------------------------------------------------------------------

local function k_ratio()
    local p = PRESETS[S.ri]
    if p.free then return nil end
    local r = p.orig and S.geo.dar or p.r
    return r / S.geo.dar
end

local function min_sizes(R)
    local g = S.geo
    return math.max(opts.min_crop_px / g.rw, 14 / R.vw),
           math.max(opts.min_crop_px / g.rh, 14 / R.vh)
end

local function default_selection()
    local k = k_ratio()
    local du, dv = 0.8, 0.8
    if k then
        dv, du = 1, k
        if du > 1 then du, dv = 1, 1 / k end
    end
    return { u1 = (1 - du) / 2, v1 = (1 - dv) / 2, u2 = (1 + du) / 2, v2 = (1 + dv) / 2 }
end

-- Keep centre and (approximately) area when switching to a locked ratio.
local function apply_ratio()
    local k = k_ratio()
    if not k then return end
    local R = osd_rect()
    local minu, minv = 0.02, 0.02
    if R then minu, minv = min_sizes(R) end
    local s = S.sel
    local cu, cv = (s.u1 + s.u2) / 2, (s.v1 + s.v2) / 2
    local dv = math.sqrt((s.u2 - s.u1) * (s.v2 - s.v1) / k)
    dv = math.max(dv, minv, minu / k)
    local du = k * dv
    if dv > 1 then dv, du = 1, k end
    if du > 1 then du, dv = 1, 1 / k end
    local u1, v1 = clamp(cu - du / 2, 0, 1 - du), clamp(cv - dv / 2, 0, 1 - dv)
    S.sel = { u1 = u1, v1 = v1, u2 = u1 + du, v2 = v1 + dv }
end

-- Rectangle spanned by a fixed anchor corner and the mouse; honours the ratio.
local function rect_from_anchor(ax, ay, mu, mv, k, minu, minv)
    local sx, sy = (mu < ax) and -1 or 1, (mv < ay) and -1 or 1
    local function room(a, s) return s > 0 and 1 - a or a end
    if room(ax, sx) < minu then sx = -sx end
    if room(ay, sy) < minv then sy = -sy end
    local ex, ey = room(ax, sx), room(ay, sy)
    local au, av = math.abs(mu - ax), math.abs(mv - ay)
    if k then
        local v = math.max(av, au / k, minv, minu / k)
        if k * v > ex then v = ex / k end
        if v > ey then v = ey end
        au, av = k * v, v
    else
        au = math.min(math.max(au, minu), ex)
        av = math.min(math.max(av, minv), ey)
    end
    local u2, v2 = ax + sx * au, ay + sy * av
    return { u1 = math.min(ax, u2), v1 = math.min(ay, v2),
             u2 = math.max(ax, u2), v2 = math.max(ay, v2) }
end

-- Drag one edge; with a locked ratio the other axis follows around its centre.
local function resize_edge(s0, hx, hy, mu, mv, k, minu, minv)
    local u1, v1, u2, v2 = s0.u1, s0.v1, s0.u2, s0.v2
    if hx ~= 0 then
        local mn = k and math.max(minu, k * minv) or minu
        if hx < 0 then u1 = clamp(mu, 0, u2 - mn) else u2 = clamp(mu, u1 + mn, 1) end
        if k then
            local cv = (s0.v1 + s0.v2) / 2
            local dv = (u2 - u1) / k
            local maxdv = 2 * math.min(cv, 1 - cv)
            if dv > maxdv then
                dv = maxdv
                if hx < 0 then u1 = u2 - k * dv else u2 = u1 + k * dv end
            end
            v1, v2 = cv - dv / 2, cv + dv / 2
        end
    else
        local mn = k and math.max(minv, minu / k) or minv
        if hy < 0 then v1 = clamp(mv, 0, v2 - mn) else v2 = clamp(mv, v1 + mn, 1) end
        if k then
            local cu = (s0.u1 + s0.u2) / 2
            local du = k * (v2 - v1)
            local maxdu = 2 * math.min(cu, 1 - cu)
            if du > maxdu then
                du = maxdu
                if hy < 0 then v1 = v2 - du / k else v2 = v1 + du / k end
            end
            u1, u2 = cu - du / 2, cu + du / 2
        end
    end
    return { u1 = u1, v1 = v1, u2 = u2, v2 = v2 }
end

-- Selection -> integer crop rectangle in source pixels (x, y, w, h).
-- Even sizes/offsets (yuv420p), inside the frame, ratio kept as exactly as the
-- pixel grid allows (searches nearby even heights for the smallest error).
local function source_rect()
    local g, s = S.geo, S.sel
    local k = k_ratio()
    local cx, cy = (s.u1 + s.u2) / 2 * g.rw, (s.v1 + s.v2) / 2 * g.rh
    local maxw, maxh = even_floor(g.rw), even_floor(g.rh)
    local W = clamp(even_round((s.u2 - s.u1) * g.rw), 2, maxw)
    local H = clamp(even_round((s.v2 - s.v1) * g.rh), 2, maxh)
    if k then
        local rp = k * g.rw / g.rh                    -- wanted pixel aspect w/h
        local bw, bh, berr, bd
        for dh = -32, 32, 2 do
            local hh = H + dh
            if hh >= 2 and hh <= maxh then
                local ww = even_round(hh * rp)
                if ww >= 2 and ww <= maxw then
                    local err = math.abs(ww / hh - rp) / rp
                    if not bw or err < berr - 1e-9
                       or (err <= berr + 1e-9 and math.abs(dh) < bd) then
                        bw, bh, berr, bd = ww, hh, err, math.abs(dh)
                    end
                end
            end
        end
        if bw then W, H = bw, bh end
    end
    local X = clamp(even_round(cx - W / 2), 0, even_floor(g.rw - W))
    local Y = clamp(even_round(cy - H / 2), 0, even_floor(g.rh - H))
    return X, Y, W, H
end

---------------------------------------------------------------------------
-- Drawing (ASS overlay)
---------------------------------------------------------------------------

local function sel_screen(R)
    local s = S.sel
    return R.vx + s.u1 * R.vw, R.vy + s.v1 * R.vh, R.vx + s.u2 * R.vw, R.vy + s.v2 * R.vh
end

local function rect_path(x0, y0, x1, y1)
    return string.format("m %d %d l %d %d %d %d %d %d", round(x0), round(y0), round(x1),
        round(y0), round(x1), round(y1), round(x0), round(y1))
end

local function shape(path, color, alpha, border)
    return string.format([[{\an7\pos(0,0)\bord%d\3c&H000000&\shad0\1c&H%s&\1a&H%s&\p1}%s{\p0}]],
        border or 0, color, alpha or "00", path)
end

local function legend()
    local t = {}
    for i, p in ipairs(PRESETS) do
        if p.key then
            local s = p.key .. " " .. p.name
            if i == S.ri then
                s = string.format([[{\1c&H%s&\b1}%s{\b0\1c&HFFFFFF&}]], opts.accent, s)
            end
            t[#t + 1] = s
        end
    end
    return table.concat(t, "   ")
end

-- Handle positions (corners first, then edge midpoints when there is room).
-- Each entry: { x, y, hx, hy } with hx/hy in -1/0/1 = which edge(s) it drags.
local function handle_half(R) return clamp(round(R.wh / 100), 5, 10) end

local function handles(R)
    local x0, y0, x1, y1 = sel_screen(R)
    local hs = handle_half(R)
    local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
    local hl = { { x0, y0, -1, -1 }, { x1, y0, 1, -1 }, { x0, y1, -1, 1 }, { x1, y1, 1, 1 } }
    if x1 - x0 > 8 * hs then hl[#hl + 1] = { mx, y0, 0, -1 }; hl[#hl + 1] = { mx, y1, 0, 1 } end
    if y1 - y0 > 8 * hs then hl[#hl + 1] = { x0, my, -1, 0 }; hl[#hl + 1] = { x1, my, 1, 0 } end
    return hl, hs
end

local function redraw(R)
    if not S.active or not S.ov then return end
    R = R or osd_rect()
    if not R then S.ov.data = ""; S.ov:update(); return end
    local x0, y0, x1, y1 = sel_screen(R)
    local vx0, vy0 = math.max(0, R.vx), math.max(0, R.vy)
    local vx1, vy1 = math.min(R.ww, R.vx + R.vw), math.min(R.wh, R.vy + R.vh)

    -- darken everything in the video outside the selection (4 bands)
    local dim = table.concat({
        rect_path(vx0, vy0, vx1, y0), rect_path(vx0, y1, vx1, vy1),
        rect_path(vx0, y0, x0, y1),   rect_path(x1, y0, vx1, y1),
    }, " ")

    -- border
    local bw = 2
    local border = table.concat({
        rect_path(x0, y0, x1, y0 + bw),       rect_path(x0, y1 - bw, x1, y1),
        rect_path(x0, y0 + bw, x0 + bw, y1 - bw), rect_path(x1 - bw, y0 + bw, x1, y1 - bw),
    }, " ")

    -- handles
    local hl, hs = handles(R)
    local hp = {}
    for _, h in ipairs(hl) do
        hp[#hp + 1] = rect_path(h[1] - hs, h[2] - hs, h[1] + hs, h[2] + hs)
    end

    -- text
    local X, Y, W, H = source_rect()
    local fs = clamp(round(math.min(R.ww / 60, R.wh / 26)), 12, 26)
    local pad = round(fs * 0.7)
    local lines = {
        string.format([[{\b1}CROP{\b0}   %s   %d×%d px   at %d,%d]], PRESETS[S.ri].name, W, H, X, Y)
            .. (S.drag and string.format([[   {\1c&H%s&\b1}HOLDING - click to drop{\b0\1c&HFFFFFF&}]], opts.accent) or ""),
        legend(),
        [[Click a handle: resize   Click inside: move   Click again: drop   Esc: undo]],
        [[Ctrl+Shift+Arrows: move   Ctrl+Alt+Up/Down: size]],
        [[ [ ] ratio   R reset   Enter export   Esc cancel]],
    }
    local text = string.format([[{\an7\pos(%d,%d)\fs%d\bord2\3c&H000000&\shad0\1c&HFFFFFF&}%s]],
        round(vx0 + pad), round(vy0 + pad), fs, table.concat(lines, "\\N"))

    S.ov.res_x, S.ov.res_y = R.ww, R.wh
    S.ov.data = table.concat({
        shape(dim, "000000", opts.dim_alpha),
        shape(border, S.drag and opts.accent or "FFFFFF"),
        shape(table.concat(hp, " "), "FFFFFF", "00", 1),
        text,
    }, "\n")
    S.ov:update()
end

---------------------------------------------------------------------------
-- Mouse handling
---------------------------------------------------------------------------

local function get_mouse()
    local m = mp.get_property_native("mouse-pos")
    if type(m) ~= "table" or not m.x then return nil end
    return m.x, m.y, m.hover
end

local function to_uv(R, mx, my)
    return clamp((mx - R.vx) / R.vw, 0, 1), clamp((my - R.vy) / R.vh, 0, 1)
end

local function hit_test(R, mx, my)
    local x0, y0, x1, y1 = sel_screen(R)
    local hl, hs = handles(R)
    -- 1) resize ONLY by the drawn handle points (corners are listed first, so they win)
    local reach = math.min(hs * 2.5, math.max(4, math.min(x1 - x0, y1 - y0) / 3))
    for _, h in ipairs(hl) do
        if math.abs(mx - h[1]) <= reach and math.abs(my - h[2]) <= reach then
            return "resize", h[3], h[4]
        end
    end
    -- 2) anywhere else inside the box moves it; outside is "new" (see on_mouse_button)
    if mx > x0 and mx < x1 and my > y0 and my < y1 then return "move" end
    return "new"
end

-- Called for every mouse-move event and by a 60 Hz fallback timer. Raw events can
-- arrive at 1000 Hz, so work is rate-limited (~60/s); `force` (button release)
-- always applies the final pointer position.
local function drag_update(force)
    local d = S.drag
    if not d then return end
    local now = mp.get_time()
    if force ~= true and d.t and now - d.t < 0.016 then return end
    local mx, my = get_mouse()
    if not mx or (mx == d.lx and my == d.ly) then return end
    d.t, d.lx, d.ly = now, mx, my
    local R = osd_rect()
    if not R then return end
    local mu, mv = to_uv(R, mx, my)
    local minu, minv = min_sizes(R)
    local k = k_ratio()
    if d.mode == "move" then
        local du, dv = d.start.u2 - d.start.u1, d.start.v2 - d.start.v1
        local u1 = clamp(mu - d.gu, 0, 1 - du)
        local v1 = clamp(mv - d.gv, 0, 1 - dv)
        S.sel = { u1 = u1, v1 = v1, u2 = u1 + du, v2 = v1 + dv }
    elseif d.mode == "new" then
        if not d.started then
            if math.abs(mx - d.x0) < 4 and math.abs(my - d.y0) < 4 then return end
            d.started = true
        end
        S.sel = rect_from_anchor(d.au, d.av, mu, mv, k, minu, minv)
    else -- resize
        mu, mv = clamp(mu + d.ou, 0, 1), clamp(mv + d.ov, 0, 1)
        if d.hx ~= 0 and d.hy ~= 0 then
            S.sel = rect_from_anchor(d.au, d.av, mu, mv, k, minu, minv)
        else
            S.sel = resize_edge(d.start, d.hx, d.hy, mu, mv, k, minu, minv)
        end
    end
    redraw(R)
end

local function end_drag()
    if not S.drag then return end
    drag_update(true)
    S.drag = nil
    if S.drag_timer then S.drag_timer:stop() end
    redraw()
end

local function on_mouse_button(e)
    if not S.active then return end
    -- Click to grab, click again to drop. Only button *presses* matter: release
    -- and "canceled" events are ignored on purpose (they can fire mid-drag).
    if e.event ~= "down" and e.event ~= "press" then return end
    if S.drag then end_drag(); return end
    local mx, my, hover = get_mouse()
    local R = osd_rect()
    if not mx or not R or hover == false then return end
    local mode, hx, hy = hit_test(R, mx, my)
    local inside = mx >= R.vx and mx <= R.vx + R.vw and my >= R.vy and my <= R.vy + R.vh
    if mode == "new" and (not inside or not opts.click_outside_draws) then return end
    local mu, mv = to_uv(R, mx, my)
    local s = S.sel
    local d = { mode = mode, hx = hx or 0, hy = hy or 0, x0 = mx, y0 = my, lx = mx, ly = my,
                start = { u1 = s.u1, v1 = s.v1, u2 = s.u2, v2 = s.v2 } }
    if mode == "move" then
        d.gu, d.gv = mu - s.u1, mv - s.v1
    elseif mode == "new" then
        d.au, d.av = mu, mv
    else
        d.ou = (hx < 0 and s.u1 or (hx > 0 and s.u2 or mu)) - mu
        d.ov = (hy < 0 and s.v1 or (hy > 0 and s.v2 or mv)) - mv
        if hx ~= 0 and hy ~= 0 then -- corner: the opposite corner stays put
            d.au = hx < 0 and s.u2 or s.u1
            d.av = hy < 0 and s.v2 or s.v1
        end
    end
    S.drag = d
    if S.drag_timer then S.drag_timer:resume() end
    redraw(R) -- immediate "grabbed" feedback (accent border + HOLDING)
end

---------------------------------------------------------------------------
-- FFmpeg export
---------------------------------------------------------------------------

local function unique_output(src)
    local dir, file = utils.split_path(src)
    local base = file:match("^(.+)%.[^.]+$") or file
    local n, out = 1, nil
    repeat
        local name = base .. opts.suffix .. (n > 1 and ("_" .. n) or "")
        out = utils.join_path(dir, name .. "." .. opts.container)
        n = n + 1
    until not utils.file_info(out)
    return out
end

local function fmt_time(sec)
    sec = math.max(0, math.floor(sec))
    return string.format("%02d:%02d:%02d", math.floor(sec / 3600), math.floor(sec % 3600 / 60), sec % 60)
end

local function check_ffmpeg() -- early, non-blocking warning only
    if S.ffmpeg_ok ~= nil or S.ff_checking then return end
    S.ff_checking = true
    mp.command_native_async({
        name = "subprocess", args = { opts.ffmpeg, "-hide_banner", "-version" },
        playback_only = false, capture_stdout = true, capture_stderr = true,
    }, function(ok, res)
        S.ff_checking = false
        S.ffmpeg_ok = (ok and res and res.status == 0) and true or false
        if not S.ffmpeg_ok then
            osd("Crop: FFmpeg ('" .. opts.ffmpeg .. "') was not found - install it or set opts.ffmpeg", 6)
        end
    end)
end

local function poll_progress(job)
    if S.job ~= job then return end
    local us, speed
    local f = io.open(job.prog, "rb")
    if f then
        local size = f:seek("end") or 0
        f:seek("set", math.max(0, size - 4096))
        local tail = f:read("*a") or ""
        f:close()
        for v in tail:gmatch("out_time_us=(-?%d+)") do us = tonumber(v) end
        for v in tail:gmatch("speed=%s*([%d.]+)x") do speed = v end
    end
    local text
    if us and job.duration and job.duration > 0 then
        text = string.format("Exporting %s: %d%%%s", job.name,
            math.floor(clamp(us / 1e6 / job.duration * 100, 0, 100)), speed and ("  (" .. speed .. "x)") or "")
    else
        text = string.format("Exporting %s: %s", job.name, fmt_time(us and us / 1e6 or mp.get_time() - job.t0))
    end
    osd(text .. "\nCtrl+Shift+C twice to cancel", 1.2)
end

local function finish_export(job, ok, res, err)
    if job.timer then job.timer:kill() end
    os.remove(job.prog)
    if S.job == job then S.job = nil end
    res = res or {}
    local stderr = type(res.stderr) == "string" and res.stderr or ""
    if job.cancelled then
        os.remove(job.out)
        osd("Export cancelled", 3)
    elseif ok and res.status == 0 then
        osd("Export finished:\n" .. job.out, 7)
    else
        local reason
        if res.error_string == "init" then
            reason = "could not start '" .. opts.ffmpeg .. "' (installed and in PATH?)"
        else
            local last
            for l in stderr:gmatch("[^\r\n]+") do last = l end
            reason = last or err or ("exit status " .. tostring(res.status))
        end
        if stderr ~= "" then msg.error("ffmpeg: " .. stderr) end
        if not stderr:find("already exists", 1, true) then os.remove(job.out) end
        osd("Export failed: " .. reason:sub(1, 200), 8)
    end
end

local function cancel_export()
    local job = S.job
    if not job then return end
    job.cancelled = true
    osd("Cancelling export...", 2)
    if job.handle then mp.abort_async_command(job.handle) end
end

local function start_export(src, out, vmap, X, Y, W, H)
    local tmp = os.getenv("TMPDIR")
    if not tmp or tmp == "" then tmp = "/tmp" end
    local _, name = utils.split_path(out)
    local job = {
        out = out, name = name, t0 = mp.get_time(),
        duration = mp.get_property_number("duration"),
        prog = string.format("%s/mpv_crop_%d_%d.progress", tmp, utils.getpid() or 0, os.time()),
    }
    local args = {
        opts.ffmpeg, "-hide_banner", "-nostdin", "-nostats", "-loglevel", "error",
        "-n", "-progress", job.prog,
        "-i", src,
        "-map", vmap, "-map", "0:a?",
    }
    if opts.copy_subtitles then args[#args + 1] = "-map"; args[#args + 1] = "0:s?" end
    for _, a in ipairs({
        "-map_chapters", "0", "-map_metadata", "0",
        "-vf", string.format("crop=%d:%d:%d:%d", W, H, X, Y),
        "-c:v", "libx264", "-preset", opts.preset, "-crf", tostring(opts.crf),
        "-pix_fmt", "yuv420p", "-c:a", "copy",
    }) do args[#args + 1] = a end
    if opts.copy_subtitles then args[#args + 1] = "-c:s"; args[#args + 1] = "copy" end
    args[#args + 1] = out
    msg.verbose("ffmpeg: " .. table.concat(args, " "))

    S.job = job
    job.handle = mp.command_native_async({
        name = "subprocess", args = args,
        playback_only = false,          -- keep running when playback ends / file changes
        capture_stderr = true,
    }, function(ok, res, err) finish_export(job, ok, res, err) end)
    job.timer = mp.add_periodic_timer(0.5, function() poll_progress(job) end)
    osd("Exporting " .. name, 2)
end

---------------------------------------------------------------------------
-- Crop mode lifecycle
---------------------------------------------------------------------------

local function on_osd_change() if S.active then redraw() end end

local function settle() if S.drag then end_drag() end end

local function set_ratio(i)
    if not S.active or i == S.ri then return end
    settle()
    S.ri = i
    apply_ratio()
    redraw()
end

local function cycle_ratio(dir) set_ratio((S.ri - 1 + dir) % #PRESETS + 1) end

local function reset_selection()
    if not S.active then return end
    settle()
    S.sel = default_selection()
    redraw()
end

-- Precise keyboard adjustments. Distances are measured in source pixels, so
-- the controls remain consistent when the mpv window is resized.
local function move_selection(dx, dy)
    if not S.active then return end
    settle()
    local s, g = S.sel, S.geo
    local du, dv = s.u2 - s.u1, s.v2 - s.v1
    local step = opts.keyboard_step_px
    local u1 = clamp(s.u1 + dx * step / g.rw, 0, 1 - du)
    local v1 = clamp(s.v1 + dy * step / g.rh, 0, 1 - dv)
    S.sel = { u1 = u1, v1 = v1, u2 = u1 + du, v2 = v1 + dv }
    redraw()
end

local function resize_selection(direction)
    if not S.active then return end
    settle()
    local s, g = S.sel, S.geo
    local cu, cv = (s.u1 + s.u2) / 2, (s.v1 + s.v2) / 2
    local du, dv = s.u2 - s.u1, s.v2 - s.v1
    local k = k_ratio()
    local minu = opts.min_crop_px / g.rw
    local minv = opts.min_crop_px / g.rh

    if k then
        dv = clamp(dv + direction * 2 * opts.keyboard_step_px / g.rh,
                   math.max(minv, minu / k), math.min(1, 1 / k))
        du = k * dv
    else
        du = clamp(du + direction * 2 * opts.keyboard_step_px / g.rw, minu, 1)
        dv = clamp(dv + direction * 2 * opts.keyboard_step_px / g.rh, minv, 1)
    end

    -- grow/shrink around the centre, then slide back inside the frame if needed
    local u1, v1 = clamp(cu - du / 2, 0, 1 - du), clamp(cv - dv / 2, 0, 1 - dv)
    S.sel = { u1 = u1, v1 = v1, u2 = u1 + du, v2 = v1 + dv }
    redraw()
end

local function escape()
    if S.drag then -- undo the grab, stay in crop mode
        S.sel, S.drag = S.drag.start, nil
        if S.drag_timer then S.drag_timer:stop() end
        redraw()
    else
        leave_crop("Crop cancelled")
    end
end

local function bind(key, fn, flags, forced)
    local name = "crop-tmp-" .. (#S.keys + 1)
    local add = forced and mp.add_forced_key_binding or mp.add_key_binding
    add(key, name, guarded(fn), flags)
    S.keys[#S.keys + 1] = name
end

function leave_crop(notice, shutting_down)
    local was_active = S.active
    S.active, S.drag = false, nil
    if S.drag_timer then S.drag_timer:kill(); S.drag_timer = nil end
    for _, n in ipairs(S.keys) do mp.remove_key_binding(n) end
    S.keys = {}
    mp.unobserve_property(on_osd_change)
    if S.ov then S.ov:remove(); S.ov = nil end
    if was_active and not shutting_down then
        mp.set_property_bool("pause", S.was_paused)
    end
    if notice then osd(notice, 3) end
end

local function confirm()
    if not S.active then return end
    local X, Y, W, H = source_rect()
    if W < 8 or H < 8 then osd("Crop: selection is empty or too small"); return end
    local src, err = source_path()
    if not src then osd("Crop: " .. err, 4); return end
    local vt, err2 = video_track()
    if not vt then osd("Crop: " .. err2, 4); return end
    local geo = source_geometry()
    if not geo or geo.rw ~= S.geo.rw or geo.rh ~= S.geo.rh then
        osd("Crop: video geometry changed - restart crop mode", 4); return
    end
    local vmap = vt["ff-index"] and ("0:" .. vt["ff-index"]) or "0:v:0"
    local out = unique_output(src)
    leave_crop()
    start_export(src, out, vmap, X, Y, W, H)
end

local function enter_crop()
    local src, err = source_path()
    if not src then osd("Crop: " .. err, 4); return end
    local vt, err2 = video_track()
    if not vt then osd("Crop: " .. err2, 4); return end
    local geo, err3 = source_geometry()
    if not geo then osd("Crop: " .. err3, 5); return end
    local R = osd_rect()
    if not R then osd("Crop: no video window to draw on", 4); return end
    if not geometry_matches(geo, R) then
        osd("Crop: the displayed video does not match the file's geometry\n"
            .. "(stereo mode, odd aspect/rotation handling?) - refusing to avoid a wrong crop", 6)
        return
    end

    S.geo = geo
    S.ri = find_preset(opts.default_ratio)
    S.sel = default_selection()
    S.was_paused = mp.get_property_bool("pause", false)
    S.active = true

    local ok, e = pcall(function()
        mp.set_property_bool("pause", true)
        -- keyboard: normal-priority bindings only (user input.conf bindings win)
        for _, p in ipairs(PRESETS) do
            if p.key then
                local idx = find_preset(p.name)
                bind(p.key, function() set_ratio(idx) end)
            end
        end
        bind("[", function() cycle_ratio(-1) end)
        bind("]", function() cycle_ratio(1) end)
        bind("r", reset_selection)
        bind("Ctrl+Shift+LEFT", function() move_selection(-1, 0) end, { repeatable = true })
        bind("Ctrl+Shift+RIGHT", function() move_selection(1, 0) end, { repeatable = true })
        bind("Ctrl+Shift+UP", function() move_selection(0, -1) end, { repeatable = true })
        bind("Ctrl+Shift+DOWN", function() move_selection(0, 1) end, { repeatable = true })
        bind("Ctrl+Alt+UP", function() resize_selection(1) end, { repeatable = true })
        bind("Ctrl+Alt+DOWN", function() resize_selection(-1) end, { repeatable = true })
        bind("ENTER", confirm)
        bind("KP_ENTER", confirm)
        bind("ESC", escape)
        -- mouse: forced, only while crop mode is on
        bind("MOUSE_BTN0", on_mouse_button, { complex = true }, true)
        bind("MOUSE_BTN0_DBL", on_mouse_button, { complex = true }, true)
        bind("MOUSE_MOVE", function() drag_update() end, nil, true)
        for _, k in ipairs({ "MOUSE_BTN2", "WHEEL_UP", "WHEEL_DOWN" }) do
            bind(k, function() end, nil, true)  -- swallow: no fullscreen/pause/seek
        end
        S.drag_timer = mp.add_periodic_timer(1 / 60, guarded(function() drag_update() end), true)
        S.ov = mp.create_osd_overlay("ass-events")
        mp.observe_property("osd-dimensions", "native", on_osd_change)
        redraw()
    end)
    if not ok then
        msg.error("crop.lua: " .. tostring(e))
        leave_crop("Crop: could not start (see mpv log)")
        return
    end
    check_ffmpeg()
end

local function toggle()
    if S.job then -- an export is running: double-press to cancel it
        local now = mp.get_time()
        if S.job.cancel_until and now < S.job.cancel_until then
            cancel_export()
        else
            S.job.cancel_until = now + 3
            osd("Export in progress - press Ctrl+Shift+C again within 3 s to cancel it", 3)
        end
        return
    end
    if S.active then leave_crop("Crop closed") else enter_crop() end
end

---------------------------------------------------------------------------
-- Registration
---------------------------------------------------------------------------

-- One non-forced binding: respects higher-priority user input.conf bindings.
mp.add_key_binding("Ctrl+Shift+c", "crop-toggle", guarded(toggle))

mp.register_event("end-file", function()
    if S.active then leave_crop("Crop closed: video changed") end
end)

mp.register_event("video-reconfig", guarded(function()
    if not S.active then return end
    local geo = source_geometry()
    if not geo or geo.rw ~= S.geo.rw or geo.rh ~= S.geo.rh or math.abs(geo.dar - S.geo.dar) > 1e-6 then
        leave_crop("Crop closed: video format changed")
    else
        S.geo = geo
        redraw()
    end
end))

mp.register_event("shutdown", function()
    if S.job then
        S.job.cancelled = true
        if S.job.handle then mp.abort_async_command(S.job.handle) end
        os.remove(S.job.out)
        os.remove(S.job.prog)
    end
    leave_crop(nil, true)
end)
