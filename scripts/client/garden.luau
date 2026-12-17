-- Draws the battle from what the server sends in view.data. Nothing here decides
-- anything. Client scripts have no loops, functions of their own or % operator, so a
-- listener that draws one hill, crater or gnome is registered once for each of them.
-- phase: 1 gather, 2 aim, 3 power meter, 4 shot in the air, 5 landing, 6 over
local phase = 0
local active = 0
local weapon = 1
local slot = 0
local wind = 0
local living = 8 -- gnomes drawn so far in this frame
local crowd = 8  -- and in the last one: the more there are, the plainer they look
local settled = 0 -- time since the gnomes were dealt out
local room = 0   -- craters that still fit within 64 draw calls
local round = 0
local power = 0
local me = 0

-- Land circles, still packed: h for hills, c for craters.
local h1 = 0
local h2 = 0
local h3 = 0
local h4 = 0
local c1 = 0
local c2 = 0
local c3 = 0
local c4 = 0
local c5 = 0
local c6 = 0
local c7 = 0
local c8 = 0
local c9 = 0
local c10 = 0
local c11 = 0
local c12 = 0
local c13 = 0
local c14 = 0
local c15 = 0
local c16 = 0

-- Gnomes: latest packed state, smoothed position (y is 0 once gone) and health.
local g1 = 0
local g2 = 0
local g3 = 0
local g4 = 0
local g5 = 0
local g6 = 0
local g7 = 0
local g8 = 0
local x1 = 0
local x2 = 0
local x3 = 0
local x4 = 0
local x5 = 0
local x6 = 0
local x7 = 0
local x8 = 0
local y1 = 0
local y2 = 0
local y3 = 0
local y4 = 0
local y5 = 0
local y6 = 0
local y7 = 0
local y8 = 0
local l1 = ""
local l2 = ""
local l3 = ""
local l4 = ""
local l5 = ""
local l6 = ""
local l7 = ""
local l8 = ""

-- The shot's curve, the last explosion and the last damage number.
local serial = 0
local sx = 0
local sy = 0
local vx = 0
local vy = 0
local flown = 0
local boom = 0
local kind = 0
local bx = 0
local by = 0
local burst = 9
local tag = ""
local popped = 0

local clock = 0
local ease = 1
local n = 0  -- which of its kind the current listener is drawing
local s = 1  -- pixels per world unit
local ox = 0 -- where world 0, 0 sits on the screen
local oy = 0
local x = 0
local y = 0
local q = 0
local r = 0
local f = 0
local color = ""
local lead = "5fae3f" -- whose turn it is
local mine = "5fae3f" -- this player's team

hook.Add("Update", "Gnomes.read", function(dt)
    local game = view.data
    ease = math.min(1, dt * 16)
    clock = clock + dt
    burst = burst + dt
    flown = flown + dt
    popped = popped + dt
    if not game.turn then
        phase = 0
        return
    end
    q = math.floor(game.turn / 8)
    phase = game.turn - q * 8
    r = math.floor(q / 8)
    active = q - r * 8
    q = math.floor(r / 4)
    weapon = r - q * 4
    r = math.floor(q / 8)
    slot = q - r * 8
    q = math.floor(r / 32)
    wind = r - q * 32 - 16
    r = math.floor(q / 2)
    f = q - r * 2
    me = math.floor(r / 64)
    power = (r - me * 64) / 50
    settled = settled + dt
    if phase == 1 or f ~= round then
        round = f
        settled = 0
    end

    r = math.floor(game.land / 32)
    q = game.land - r * 32
    if q == 0 then h1 = r
    elseif q == 1 then h2 = r
    elseif q == 2 then h3 = r
    elseif q == 3 then h4 = r
    elseif q == 4 then c1 = r
    elseif q == 5 then c2 = r
    elseif q == 6 then c3 = r
    elseif q == 7 then c4 = r
    elseif q == 8 then c5 = r
    elseif q == 9 then c6 = r
    elseif q == 10 then c7 = r
    elseif q == 11 then c8 = r
    elseif q == 12 then c9 = r
    elseif q == 13 then c10 = r
    elseif q == 14 then c11 = r
    elseif q == 15 then c12 = r
    elseif q == 16 then c13 = r
    elseif q == 17 then c14 = r
    elseif q == 18 then c15 = r
    else c16 = r end

    q = game.t1
    r = math.floor(q / 2)
    if q == r * 2 then g1 = r else g2 = r end
    q = game.t2
    r = math.floor(q / 2)
    if q == r * 2 then g3 = r else g4 = r end
    q = game.t3
    r = math.floor(q / 2)
    if q == r * 2 then g5 = r else g6 = r end
    q = game.t4
    r = math.floor(q / 2)
    if q == r * 2 then g7 = r else g8 = r end

    if game.tag ~= tag then
        tag = game.tag
        popped = 0
    end

    sy = math.floor(game.shot / 1024)
    sx = game.shot - sy * 1024
    q = math.floor(game.speed / 8)
    if game.speed - q * 8 ~= serial then
        serial = game.speed - q * 8
        flown = 0
    end
    vy = math.floor(q / 2048)
    vx = q - vy * 2048 - 1024
    vy = vy - 1024

    if game.boom ~= boom then
        boom = game.boom
        burst = 0
        q = math.floor(boom / 4)
        r = math.floor(q / 8)
        kind = q - r * 8
        by = math.floor(r / 1024)
        bx = r - by * 1024
    end
end)

hook.Add("Draw", "Gnomes.sky", function()
    n = 0
    crowd = settled < 1 and 8 or living
    room = 30 - 6 * crowd
    if crowd > 6 then room = 30 - 3 * crowd
    elseif crowd > 4 then room = 30 - 4 * crowd end
    if settled < 2 then room = 0 end -- the craters of the last battle are still being cleared
    living = 0
    local w = view.width
    local h = view.height
    if phase == 0 then
        settled = 0
        local target = view.target
        if view.data.lobby and target and target.WarTable and target.distance <= shared.REACH then
            draw.rect(w / 2 - 130, h / 2 + 30, 260, 38, "1d2b24ed")
            draw.text(w / 2 - 112, h / 2 + 55, view.data.lobby, 16, "ffe2ae")
        end
        return
    end
    s = w / 1000
    ox = 0
    oy = h
    if kind < 2 and burst < 0.45 then
        q = math.floor(clock * 45)
        r = math.floor(q / 2)
        ox = (q - r * 2 - 0.5) * (0.45 - burst) * 50
        oy = h + (r - math.floor(r / 2) * 2 - 0.5) * (0.45 - burst) * 50
    end
    x = w * 0.74
    y = h - 330 * s
    draw.rect(0, 0, w, h, "62bdec")
    draw.circle(x, y, 480 * s, "fff6d838")
    draw.circle(x, y, 60 * s, "fffbe6")
    if crowd < 5 then
        draw.circle(x, y, 230 * s, "fff0b858")
        x = w * 0.28 + wind * 4 * s + math.abs(clock / 60 - math.floor(clock / 60) - 0.5) * 120 * s
        y = h - 440 * s
        draw.circle(x, y, 24 * s, "fffaf0e0")
        draw.circle(x + 30 * s, y - 10 * s, 32 * s, "fffaf0e0")
    end
    draw.circle(w * 0.2, h + 560 * s, 900 * s, "74b48e")
    draw.circle(w * 0.8, h + 575 * s, 900 * s, "74b48e")
end)

-- Grass first, then soil a little smaller, so every hill keeps a green edge.
local function hill()
    if phase == 0 then return end
    q = h1
    if n == 1 or n == 5 then q = h2
    elseif n == 2 or n == 6 then q = h3
    elseif n == 3 or n == 7 then q = h4 end
    r = math.floor(q / 1024)
    x = ox + (q - r * 1024) * s
    f = math.floor(r / 512) * 8
    y = oy - (r - f * 64 - f) * s
    if n < 4 then
        draw.circle(x, y, f * s, "5fae3f")
    else
        draw.circle(x, y, math.max(0, f - 11) * s, "8a5a36")
    end
    n = n + 1
end
hook.Add("Draw", "Gnomes.h1", hill)
hook.Add("Draw", "Gnomes.h2", hill)
hook.Add("Draw", "Gnomes.h3", hill)
hook.Add("Draw", "Gnomes.h4", hill)
hook.Add("Draw", "Gnomes.h5", hill)
hook.Add("Draw", "Gnomes.h6", hill)
hook.Add("Draw", "Gnomes.h7", hill)
hook.Add("Draw", "Gnomes.h8", hill)

-- Craters, two at a time, painted in the color of the hedge behind the hills.
local function craters()
    if phase == 0 then return end
    q = c1
    r = c2
    if n == 9 then q = c3 r = c4
    elseif n == 10 then q = c5 r = c6
    elseif n == 11 then q = c7 r = c8
    elseif n == 12 then q = c9 r = c10
    elseif n == 13 then q = c11 r = c12
    elseif n == 14 then q = c13 r = c14
    elseif n == 15 then q = c15 r = c16
    end
    n = n + 1
    if q > 0 and room > 0 then
        room = room - 1
        y = math.floor(q / 1024)
        f = math.floor(y / 512)
        draw.circle(ox + (q - y * 1024) * s, oy - (y - f * 512) * s, f * s, "74b48e")
    end
    if r > 0 and room > 0 then
        room = room - 1
        y = math.floor(r / 1024)
        f = math.floor(y / 512)
        draw.circle(ox + (r - y * 1024) * s, oy - (y - f * 512) * s, f * s, "74b48e")
    end
end
hook.Add("Draw", "Gnomes.c1", craters)
hook.Add("Draw", "Gnomes.c2", craters)
hook.Add("Draw", "Gnomes.c3", craters)
hook.Add("Draw", "Gnomes.c4", craters)
hook.Add("Draw", "Gnomes.c5", craters)
hook.Add("Draw", "Gnomes.c6", craters)
hook.Add("Draw", "Gnomes.c7", craters)
hook.Add("Draw", "Gnomes.c8", craters)

hook.Add("Draw", "Gnomes.pond", function()
    if phase == 0 then return end
    draw.rect(0, oy - 118 * s, view.width, 118 * s, "2a1a1028")
    y = oy - shared.WATER * s
    draw.rect(0, y, view.width, view.height, "3f9fc9d8")
    draw.rect(0, y, view.width, 3 * s, "c8f0f8c0")
end)

-- Draws the gnome in the first set of locals, then moves every set up by one, so
-- eight listeners draw all eight and leave the sets where they started.
local function gnome()
    if phase == 0 then return end
    local i = n - 16
    n = n + 1
    color = "e5484d"
    if i > 5 then color = "9b5de5"
    elseif i > 3 then color = "ffc233"
    elseif i > 1 then color = "2f7fd6" end
    if i == active then lead = color end
    if i == slot then l1 = view.data.label end
    if i == me * 2 - 2 then mine = color end
    q = math.floor(g1 / 1024)
    f = math.floor(q / 512)
    r = g1 - q * 1024
    q = q - f * 512
    if q * y1 == 0 then
        x1 = r
        y1 = q
    end
    x1 = x1 + (r - x1) * ease
    y1 = y1 + (q - y1) * ease
    if y1 > 0 then
        living = living + 1
        -- Breathing lifts the hat a little, each gnome in its own time.
        q = clock * 0.8 + i * 0.37
        q = math.abs(q - math.floor(q) - 0.5) * 3
        x = ox + x1 * s
        y = oy - y1 * s
        -- The tip of the hat leans with the wind.
        if crowd < 5 then draw.circle(x + wind * 0.5 * s, y - (50 + q) * s, 5 * s, color) end
        if crowd < 7 then draw.circle(x + wind * 0.2 * s, y - (41 + q) * s, 8 * s, color) end
        draw.circle(x, y - (29 + q) * s, 13 * s, color)
        draw.circle(x, y - 13 * s, 14 * s, "f7f1e3")
        y = y - q * s
        if crowd < 5 or i == active then draw.circle(x + (f * 8 - 4) * s, y - 20 * s, 5 * s, "f0a07c") end
        draw.text(x - 11 * s, y - 59 * s, l1, 13 * s, "ffffff")
        if i == active and phase == 2 then draw.text(x - 8 * s, y - (76 + q) * s, "V", 22 * s, color) end
        if i == slot and phase == 5 and tag ~= "" then
            draw.text(x - 18 * s, y - (72 + popped * 34) * s, tag, 26 * s, "ff3b30")
        end
    end
    q = g1
    x = x1
    y = y1
    local label = l1
    g1 = g2
    x1 = x2
    y1 = y2
    l1 = l2
    g2 = g3
    x2 = x3
    y2 = y3
    l2 = l3
    g3 = g4
    x3 = x4
    y3 = y4
    l3 = l4
    g4 = g5
    x4 = x5
    y4 = y5
    l4 = l5
    g5 = g6
    x5 = x6
    y5 = y6
    l5 = l6
    g6 = g7
    x6 = x7
    y6 = y7
    l6 = l7
    g7 = g8
    x7 = x8
    y7 = y8
    l7 = l8
    g8 = q
    x8 = x
    y8 = y
    l8 = label
end
hook.Add("Draw", "Gnomes.g1", gnome)
hook.Add("Draw", "Gnomes.g2", gnome)
hook.Add("Draw", "Gnomes.g3", gnome)
hook.Add("Draw", "Gnomes.g4", gnome)
hook.Add("Draw", "Gnomes.g5", gnome)
hook.Add("Draw", "Gnomes.g6", gnome)
hook.Add("Draw", "Gnomes.g7", gnome)
hook.Add("Draw", "Gnomes.g8", gnome)

hook.Add("Draw", "Gnomes.shot", function()
    if phase == 0 then return end
    if phase == 3 then
        draw.rect(ox + (sx - 42) * s, oy - (sy - 44) * s, 84 * s, 12 * s, "1d2b24e0")
        draw.rect(ox + (sx - 40) * s, oy - (sy - 42) * s, 80 * power * s, 8 * s, power > 0.75 and "ff5a36" or "ffd24a")
    end
    if phase == 4 then
        q = flown
        if vx == 0 and vy == 0 then q = 0 end
        r = wind * shared.WIND / 2
        f = shared.GRAVITY / 2
        x = ox + (sx + vx * q + r * q * q) * s
        y = oy - (sy + vy * q - f * q * q) * s
        if weapon == 1 then
            q = math.max(0, q - 0.07)
            draw.circle(ox + (sx + vx * q + r * q * q) * s, oy - (sy + vy * q - f * q * q) * s, 6 * s, "ffffff70")
            draw.rect(x - 2 * s, y - 17 * s, 5 * s, 12 * s, "4f9d3a")
            draw.circle(x, y, 9 * s, "8e2457")
        else
            draw.rect(x - 2 * s, y - 18 * s, 5 * s, 12 * s, "4f9d3a")
            draw.circle(x, y, 10 * s, "b565c4")
            draw.circle(x, y + 3 * s, 8 * s, "fbf3e6")
            draw.text(x - 5 * s, y - 24 * s, tag, 18 * s, "ffffff")
        end
    end
    if phase > 4 and kind < 2 and burst < 0.5 then
        x = ox + bx * s
        y = oy - by * s
        r = (38 + kind * 10) * s
        draw.circle(x, y, r * (0.8 + burst), burst < 0.1 and "fff8e0" or burst < 0.25 and "ff9a2eee" or "d8573a70")
        draw.circle(x, y, r * (0.75 - burst), burst < 0.25 and "ffe68a" or "ffc04aa0")
    end
end)

-- Dots along the aim, or bits flying out of an explosion. Both follow the shot curve.
local function spark()
    if phase == 0 then return end
    local i = n - 24
    n = n + 1
    if phase == 2 or phase == 3 then
        if weapon > 2 or i > 3 then return end
        q = i * 0.1 + 0.1
        x = sx + vx * q
        y = sy + vy * q
        r = 5 - i * 0.5
        color = "ffffffe0"
    else
        if phase < 5 or burst > 0.8 then return end
        q = burst
        x = bx + (i - 2) * 90 * q
        y = by + (240 - math.abs(i - 2) * 50) * q
        r = 9 - q * 9
        color = "6b4226"
        if kind == 2 or kind == 5 then
            x = bx + (3.5 - kind) * (110 + i * 50) * q
            y = by + (i * 60 - 120 + 150 * q) * q
            color = "ffffffb0"
        elseif kind == 3 then color = "ff8fb8"
        elseif kind == 4 then color = "c8f0f8"
        elseif i == 1 or i == 4 then color = "c2417f" end
    end
    draw.circle(ox + x * s, oy - (y - shared.GRAVITY / 2 * q * q) * s, r * s, color)
end
hook.Add("Draw", "Gnomes.s1", spark)
hook.Add("Draw", "Gnomes.s2", spark)
hook.Add("Draw", "Gnomes.s3", spark)
hook.Add("Draw", "Gnomes.s4", spark)
hook.Add("Draw", "Gnomes.s5", spark)

hook.Add("Draw", "Gnomes.hud", function()
    if phase == 0 then return end
    local banner = view.data.banner
    local w = view.width / 2
    local h = view.height - 78
    local ink = "1d2b24e8"
    if phase > 1 and phase < 6 then
        draw.rect(w - 170, 12, 340, 62, ink)
        draw.text(w - 150, 38, banner, 18, lead)
        if phase == 2 or phase == 3 then draw.text(w + 126, 40, tag, 26, "ffd24a") end
        draw.text(w - 150, 62, wind < 0 and "Wind  <<<" or "Wind  >>>", 13, "a9d3b4")
        draw.rect(w + 24 + math.min(0, wind) * 7, 52, math.abs(wind) * 7 + 2, 10, "7cc4e6")
    end

    draw.rect(16, h, 470, 62, ink)
    if phase == 1 or phase == 6 then
        draw.text(w - 197, 163, banner, 48, "1d2b24")
        draw.text(w - 200, 160, banner, 48, "fff3cf")
        draw.text(36, h + 26, "[F]  Start the battle        [X]  Leave", 16, "ffe2ae")
        draw.text(36, h + 48, tag, 13, "a9d3b4")
    elseif phase < 4 and (me * 2 - 2 == active or me * 2 - 1 == active) then
        if phase == 3 then
            draw.text(36, h + 39, "Press [F] again to let go", 18, "ffffff")
            return
        end
        draw.text(36, h + 25, "[J][L] Walk   [I][K] Aim   [U] Hop   [F] Fire   [X] Leave", 15, "ffe2ae")
        draw.text(36, h + 49, "[1] Beetroot Bomb   [2] Turnip Timer   [3] Leaf Blower", 15, "a9d3b4")
    else
        draw.text(36, h + 37, me == 0 and "Just watching        [X] Leave" or "Your gnomes wear this color        [X] Leave", 15, mine)
    end
end)
