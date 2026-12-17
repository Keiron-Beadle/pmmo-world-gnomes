-- The server owns the whole battle. Clients only draw what `view` below sends them.
-- The land is a few big circles (hills) with smaller circles (craters) cut out.

-- Tuning. Distances are world units, times are seconds.
local TURN = 30
local HEALTH = 100
local PER_TEAM = 2
local STEPS = 16      -- walking steps per turn
local HOP_STEPS = 4   -- steps a hop uses up
local STRIDE = 9
local CLIMB = 11      -- tallest bump a gnome can walk over
local METER = 1.6     -- time for the power meter to fill
local SLOWEST = 120   -- shot speed at no power and at full power
local FASTEST = 590
local SAFE_FALL = 260 -- landing speed that starts to hurt
local FALL_HURT = 5   -- extra landing speed per point of damage
local BLAST = 1.7     -- damage reaches this many crater radii
local WEAPONS = {
    {name = "Beetroot Bomb", radius = 38, damage = 45, push = 260},
    {name = "Turnip Timer", radius = 48, damage = 60, push = 320, fuse = 3},
    {name = "Leaf Blower", reach = 95, damage = 15, push = 210},
}
local COMPUTER = "Old Mossbeard"
local THINKING = 90   -- shots the computer imagines, one per tick
local SLOPPY = 9      -- how far off its power can be, in total

-- Phases. The client script uses the same numbers.
local GATHER, AIM, CHARGE, FLY, SETTLE, OVER = 1, 2, 3, 4, 5, 6
local HILLS, SLOTS = 4, 20 -- the client draws 4 hills and up to 16 craters
local FREE = HZ * 6        -- a shot or a tumble never holds up the game longer
local AROUND = {{1, 0}, {0.7, 0.7}, {0, 1}, {-0.7, 0.7}, {-1, 0}, {-0.7, -0.7}, {0, -1}, {0.7, -0.7}}

local now = 0
local seats = {} -- {id, name}, in the order they sat down. The first four play.
local game       -- nil while nobody is at the table
local round, serial, blasts = 0, 0, 0

-- The guide does not promise math.random, so this is a small Lehmer generator.
local seed = 1
local function random(n)
    seed = seed * 48271 % 2147483647
    return seed % n + 1
end

local function nearest(v)
    return math.floor(v + 0.5)
end

local function solid(x, y)
    local inside = false
    for _, hill in ipairs(game.hills) do
        local dx, dy = x - hill.x, y - hill.y
        if dx * dx + dy * dy < hill.r * hill.r then inside = true end
    end
    if not inside then return false end
    for _, crater in ipairs(game.craters) do
        local dx, dy = x - crater.x, y - crater.y
        if dx * dx + dy * dy < crater.r * crater.r then return false end
    end
    return true
end

-- Reflects a body off the ground at x, y and returns how hard it hit.
local function bounce(body, x, y, keep)
    local nx, ny = 0, 0
    for _, way in ipairs(AROUND) do
        if not solid(x + way[1] * 8, y + way[2] * 8) then nx, ny = nx + way[1], ny + way[2] end
    end
    local size = (nx * nx + ny * ny) ^ 0.5
    if size < 0.1 then nx, ny, size = 0, 1, 1 end
    nx, ny = nx / size, ny / size
    local hit = -(body.vx * nx + body.vy * ny)
    if hit <= 0 then return 0 end
    body.vx = (body.vx + nx * hit) * 0.8 + nx * hit * keep
    body.vy = (body.vy + ny * hit) * 0.8 + ny * hit * keep
    return hit
end

-- Queues the whole landscape for sending, hills first.
local function resend()
    game.fresh = {}
    for slot = 0, SLOTS - 1 do game.fresh[slot + 1] = slot end
end

local function newGame()
    round = 1 - round
    game = {phase = GATHER, teams = {}, gnomes = {}, hills = {}, craters = {}, wind = 0, active = 1,
        weapon = 1, angle = 8, power = 0, tag = "", slot = 0, banner = "", boom = 0}
    for i = 1, HILLS do
        local top, size = 110 + random(135), 16 + random(9)
        game.hills[i] = {x = 130 + (i - 1) * 245 + random(61) - 31, y = top - size * 8, r = size * 8, top = top, size = size}
    end
    resend()
end

-- Counts one team's gnomes, or everyone's.
local function livingIn(team)
    local count = 0
    for _, gnome in ipairs(game.gnomes) do
        if gnome.alive and (not team or gnome.team == team) then count = count + 1 end
    end
    return count
end

-- The oldest craters grow back, which keeps the screen within its 64 draw calls.
-- The client works out the same room from the gnomes it draws.
local function regrow(extra)
    local living = livingIn()
    local each = living > 6 and 3 or living > 4 and 4 or 6
    local room = math.min(SLOTS - HILLS, 30 - each * living) - extra
    local kept = {}
    for i, crater in ipairs(game.craters) do
        if i > #game.craters - room then
            kept[#kept + 1] = crater
        else
            game.fresh[#game.fresh + 1] = crater.slot
        end
    end
    game.craters = kept
end

-- kind: 0 beetroot, 1 turnip, 2 and 5 leaf blower to the right and left,
-- 3 gnome gone, 4 splash
local function boom(kind, x, y)
    blasts = (blasts + 1) % 4
    game.boom = blasts + 4 * (kind + 8 * (math.clamp(nearest(x), 0, 1023) + 1024 * math.clamp(nearest(y), 0, 1023)))
end

local function kill(gnome, kind)
    gnome.alive, gnome.hurt = false, 0
    boom(kind, gnome.x, math.max(gnome.y + 14, shared.WATER))
    regrow(0)
end

-- One tick of walking on, falling off or being stuck in the land.
local function move(gnome)
    if not gnome.air then
        if solid(gnome.x, gnome.y + 3) then
            gnome.y = gnome.y + 2 -- a crater grew back around them
        elseif not solid(gnome.x, gnome.y - 2) then
            gnome.air, gnome.vx, gnome.vy = true, 0, 0
        end
    else
        gnome.vy = gnome.vy - shared.GRAVITY / HZ
        local x, y = gnome.x + gnome.vx / HZ, gnome.y + gnome.vy / HZ
        if solid(x, y) then
            local hit = bounce(gnome, x, y, 0.3)
            if hit > SAFE_FALL then gnome.hurt = gnome.hurt + math.ceil((hit - SAFE_FALL) / FALL_HURT) end
            if gnome.vx * gnome.vx + gnome.vy * gnome.vy < 3600 then gnome.air = false end
        else
            gnome.x, gnome.y = x, y
        end
    end
    if gnome.y < shared.WATER - 8 or gnome.x < -15 or gnome.x > 1015 then kill(gnome, 4) end
end

-- Damage waits until everyone has landed, then is counted out one gnome at a time.
local function settle()
    game.phase = SETTLE
    game.waitFor = now + HZ / 2
    game.giveUp = now + FREE
    game.tag = ""
end

local function explode(x, y, weapon)
    boom(game.weapon - 1, x, y)
    regrow(1)
    local used, slot = {}, HILLS
    for _, crater in ipairs(game.craters) do used[crater.slot] = true end
    for s = SLOTS - 1, HILLS, -1 do
        if not used[s] then slot = s end
    end
    x, y = math.clamp(nearest(x), 0, 1023), math.clamp(nearest(y), 0, 511)
    game.craters[#game.craters + 1] = {x = x, y = y, r = weapon.radius, slot = slot}
    game.fresh[#game.fresh + 1] = slot
    local reach = weapon.radius * BLAST
    for _, gnome in ipairs(game.gnomes) do
        local dx, dy = gnome.x - x, gnome.y + 14 - y
        local far = (dx * dx + dy * dy) ^ 0.5
        if gnome.alive and far < reach then
            -- Full damage inside the first third, then less and less.
            local force = math.min(1, 1.5 * (1 - far / reach))
            gnome.hurt = gnome.hurt + math.ceil(weapon.damage * force)
            gnome.air = true
            gnome.vx = dx / math.max(far, 1) * weapon.push * force
            gnome.vy = (math.max(dy, 0) / math.max(far, 1) + 0.5) * weapon.push * force
        end
    end
    settle()
end

-- The aim as a direction, five degrees at a time. angle runs from -6 to 18.
local function direction(face, angle)
    local x, y = 1, 0
    local turn = angle < 0 and -0.0871557 or 0.0871557
    for _ = 1, math.abs(angle) do
        x, y = x * 0.9961947 - y * turn, y * 0.9961947 + x * turn
    end
    return {x = face == 1 and x or -x, y = y}
end

-- Shots follow a curve the client can work out too, from whole numbers only.
local function launch(x, y, vx, vy)
    serial = (serial + 1) % 8
    game.shot = {
        x = math.clamp(nearest(x), 0, 1023), y = math.clamp(nearest(y), 0, 1023),
        vx = math.clamp(nearest(vx), -1000, 1000), vy = math.clamp(nearest(vy), -1000, 1000), at = now,
    }
end

local function aim(gnome, face, angle, power)
    local way = direction(face, angle)
    local speed = SLOWEST + (FASTEST - SLOWEST) * power / 100
    launch(gnome.x + way.x * 18, gnome.y + 16 + way.y * 18, way.x * speed, way.y * speed)
end

local function teamsLeft()
    local left = 0
    for team in ipairs(game.teams) do
        if livingIn(team) > 0 then left = left + 1 end
    end
    return left
end

local function nextTurn()
    game.tag = ""
    if teamsLeft() < 2 then
        local winner
        for team, entry in ipairs(game.teams) do
            if livingIn(team) > 0 then winner = entry end
        end
        game.phase = OVER
        game.tag = "The next battle is on new land."
        game.banner = winner and winner.name .. " wins!" or "Nobody is left!"
        for i, gnome in ipairs(game.gnomes) do
            if gnome.alive then game.active = i end
        end
        return
    end
    local count = #game.teams
    local from = game.team
    for step = count, 1, -1 do
        local team = (from + step - 1) % count + 1
        if livingIn(team) > 0 then game.team = team end
    end
    -- Take turns within the team as well.
    local entry = game.teams[game.team]
    for step = PER_TEAM, 1, -1 do
        local i = (entry.last + step - 1) % PER_TEAM + 1
        if game.gnomes[(game.team - 1) * PER_TEAM + i].alive then entry.turn = i end
    end
    entry.last = entry.turn
    game.active = (game.team - 1) * PER_TEAM + entry.turn
    game.phase = AIM
    game.deadline = now + TURN * HZ
    game.steps = STEPS
    game.weapon, game.angle, game.power = 1, 8, 60
    game.wind = random(25) - 13
    game.tries, game.plan = 0, nil
end

local function start()
    if game.phase == OVER then newGame() end
    for i = 1, math.min(4, #seats) do
        game.teams[i] = {id = seats[i].id, name = seats[i].name, last = 0}
    end
    if #game.teams == 1 then game.teams[2] = {name = COMPUTER, last = 0} end
    -- Two places on every hill, dealt out at random.
    local places = {}
    for i = 1, HILLS * 2 do places[i] = i end
    for i = #places, 2, -1 do
        local j = random(i)
        places[i], places[j] = places[j], places[i]
    end
    for i = 1, #game.teams * PER_TEAM do
        local hill = game.hills[math.ceil(places[i] / 2)]
        game.gnomes[i] = {
            team = math.ceil(i / PER_TEAM), x = hill.x + (places[i] % 2 * 2 - 1) * (22 + random(26)), y = hill.top + 4,
            vx = 0, vy = 0, air = true, face = places[i] <= HILLS and 1 or 0, hp = HEALTH, hurt = 0, alive = true,
        }
    end
    game.team = random(#game.teams)
    nextTurn()
end

local function fire()
    local gnome, weapon = game.gnomes[game.active], WEAPONS[game.weapon]
    game.banner = weapon.name .. "!"
    game.tag = ""
    if not weapon.reach then
        game.phase = FLY
        game.fired = now
        aim(gnome, gnome.face, game.angle, game.power)
        return
    end
    local way = gnome.face * 2 - 1
    for _, other in ipairs(game.gnomes) do
        local ahead = (other.x - gnome.x) * way
        if other ~= gnome and other.alive and ahead > -5 and ahead < weapon.reach and math.abs(other.y - gnome.y) < 45 then
            other.hurt = other.hurt + weapon.damage
            other.air, other.vx, other.vy = true, way * weapon.push, weapon.push * 0.8
        end
    end
    boom(gnome.face == 1 and 2 or 5, gnome.x + way * 20, gnome.y + 14)
    settle()
end

-- Everything a player can do in a turn. The computer uses it as well.
local function act(key)
    local gnome = game.gnomes[game.active]
    if game.phase == CHARGE then
        if key == "F" then fire() end
        return
    end
    if game.phase ~= AIM or gnome.air then return end
    if key == "I" then
        game.angle = math.min(18, game.angle + 1)
    elseif key == "K" then
        game.angle = math.max(-6, game.angle - 1)
    elseif key == "1" or key == "2" or key == "3" then
        game.weapon = tonumber(key)
    elseif key == "F" then
        if WEAPONS[game.weapon].reach then
            fire()
        else
            game.phase = CHARGE
            game.chargedAt = now
            game.power = 0
        end
    elseif key == "U" and game.steps >= HOP_STEPS then
        game.steps = game.steps - HOP_STEPS
        gnome.air, gnome.vx, gnome.vy = true, (gnome.face * 2 - 1) * 90, 170
    elseif key == "J" or key == "L" then
        gnome.face = key == "L" and 1 or 0
        if game.steps < 1 then return end
        local x = gnome.x + (gnome.face * 2 - 1) * STRIDE
        if solid(x, gnome.y + CLIMB) then return end -- too steep
        game.steps = game.steps - 1
        gnome.x = x
        local floor
        for dy = -CLIMB, CLIMB - 1 do
            if solid(x, gnome.y + dy) then floor = gnome.y + dy + 1 end
        end
        if floor then gnome.y = floor else gnome.air, gnome.vx, gnome.vy = true, 0, 0 end
    end
end

-- How far from the nearest enemy a shot would land. Lower is better.
local function imagine(gnome, face, angle, power)
    local way = direction(face, angle)
    local speed = SLOWEST + (FASTEST - SLOWEST) * power / 100
    local x, y = gnome.x + way.x * 18, gnome.y + 16 + way.y * 18
    local vx, vy = way.x * speed, way.y * speed
    local landed = false
    for _ = 1, 100 do -- up to five seconds, 20 points a second
        if not landed then
            x, y = x + vx / 20, y + vy / 20
            vx, vy = vx + game.wind * shared.WIND / 20, vy - shared.GRAVITY / 20
            if x < 0 or x > 1000 or y < shared.WATER then return 9999 end
            landed = solid(x, y)
        end
    end
    local best = 9999
    for _, other in ipairs(game.gnomes) do
        if other.alive then
            local dx, dy = other.x - x, other.y + 14 - y
            local far = (dx * dx + dy * dy) ^ 0.5
            if other.team ~= gnome.team then
                best = math.min(best, far)
            elseif far < 75 then
                return 5000 - far
            end
        end
    end
    return best
end

local function think()
    local gnome = game.gnomes[game.active]
    game.tries = game.tries + 1
    if game.phase == CHARGE then
        if game.power >= game.plan.power then act("F") end
    elseif game.tries <= THINKING then
        local face, angle, power = random(2) - 1, random(13) + 3, 30 + random(70)
        local score = imagine(gnome, face, angle, power)
        if not game.plan or score < game.plan.score then
            game.plan = {score = score, face = face, angle = angle, power = math.min(99, power + random(SLOPPY) - math.ceil(SLOPPY / 2))}
        end
    elseif game.tries % 8 == 0 and not gnome.air then
        -- Turn to the target one key press at a time, so everyone can watch.
        gnome.face = game.plan.face
        if game.angle < game.plan.angle then
            act("I")
        elseif game.angle > game.plan.angle then
            act("K")
        else
            act("F")
        end
    end
end

local function fly()
    local shot, weapon = game.shot, WEAPONS[game.weapon]
    local t, drift = (now - shot.at) / HZ, game.wind * shared.WIND
    local x, y = shot.x, shot.y
    local resting = shot.vx == 0 and shot.vy == 0
    if not resting then
        x = shot.x + shot.vx * t + drift * t * t / 2
        y = shot.y + shot.vy * t - shared.GRAVITY * t * t / 2
    end
    local age = now - game.fired
    if weapon.fuse then
        local left = math.ceil(weapon.fuse - age / HZ)
        game.tag = "" .. left
        if left <= 0 then return explode(x, y, weapon) end
    end
    if y < shared.WATER or x < -60 or x > 1060 or age > FREE then
        if y < shared.WATER then boom(4, x, shared.WATER) end
        return settle()
    end
    if resting then return end
    if solid(x, y) then
        if not weapon.fuse then return explode(x, y, weapon) end
        local ball = {vx = shot.vx + drift * t, vy = shot.vy - shared.GRAVITY * t}
        bounce(ball, x, y, 0.5)
        if ball.vx * ball.vx + ball.vy * ball.vy < 1600 then ball.vx, ball.vy = 0, 0 end
        launch(shot.lastX or shot.x, shot.lastY or shot.y, ball.vx, ball.vy)
        return
    end
    shot.lastX, shot.lastY = x, y
    if weapon.fuse then return end
    for i, gnome in ipairs(game.gnomes) do
        local dx, dy = gnome.x - x, gnome.y + 16 - y
        if gnome.alive and dx * dx + dy * dy < 300 and (i ~= game.active or age > HZ / 2) then
            return explode(x, y, weapon)
        end
    end
end

local function tally()
    for i, gnome in ipairs(game.gnomes) do
        if gnome.alive and gnome.hp <= 0 then
            kill(gnome, 3)
            game.tag = ""
            game.waitFor = now + HZ / 2
            return
        end
        if gnome.alive and gnome.hurt > 0 then
            gnome.hp = math.max(0, gnome.hp - gnome.hurt)
            game.tag, game.slot = "-" .. gnome.hurt, i - 1
            gnome.hurt = 0
            game.waitFor = now + HZ
            return
        end
    end
    nextTurn()
end

local function play()
    local moving = false
    for _, gnome in ipairs(game.gnomes) do
        if gnome.alive then move(gnome) end
        if gnome.alive and gnome.air then moving = true end
    end
    if game.phase == AIM or game.phase == CHARGE then
        local gnome = game.gnomes[game.active]
        if not gnome.alive or teamsLeft() < 2 then return settle() end
        if game.phase == CHARGE then
            local level = (now - game.chargedAt) / HZ / METER * 100 % 200
            game.power = nearest(level > 100 and 200 - level or level)
        end
        if not game.teams[game.team].id then think() end
        if game.phase == AIM and now >= game.deadline then return settle() end
        if game.phase == CHARGE and now >= game.deadline then fire() end
        if game.phase == AIM or game.phase == CHARGE then
            game.tag = "" .. math.ceil((game.deadline - now) / HZ)
            game.banner = game.teams[game.team].name .. ":  " .. WEAPONS[game.weapon].name
            aim(gnome, gnome.face, game.angle, game.power) -- for the dotted line
        end
    elseif game.phase == FLY then
        fly()
    elseif game.phase == SETTLE then
        if moving and now < game.giveUp then
            game.waitFor = now + HZ / 3
        elseif now >= game.waitFor then
            tally()
        end
    end
end

input.bind("E", shared.REACH)
for _, key in ipairs({"J", "L", "I", "K", "U", "F", "X", "1", "2", "3"}) do input.bind(key) end

hook.Add("Start", "Gnomes.setup", function()
    seed = math.floor(ecs.now()) % 2147483646 + 1
    local entity = ecs.find("table") or ecs.spawn("table")
    entity:set("Position", {x = 0, z = 1})
    entity:set("Bounds", {width = 2.8, depth = 1.8, height = 1.7})
    entity:set("Model", {id = "table"})
    entity:set("WarTable", {open = true})
end)

local function seatOf(id)
    for i, seat in ipairs(seats) do
        if seat.id == id then return i end
    end
end

-- Their gnomes go home with them. An empty table ends the battle.
local function leave(id)
    local kept = {}
    for _, seat in ipairs(seats) do
        if seat.id ~= id then kept[#kept + 1] = seat end
    end
    seats = kept
    if #seats == 0 then
        game = nil
        return
    end
    for _, gnome in ipairs(game.gnomes) do
        if gnome.alive and game.teams[gnome.team].id == id and game.phase ~= OVER then kill(gnome, 3) end
    end
end

hook.Add("Input", "Gnomes.keys", function(player, key, entity)
    local id = player.id
    if key == "E" then
        if seatOf(id) or not entity or not entity:has("WarTable") then return end
        if not game then newGame() end
        seats[#seats + 1] = {id = id, name = #player.name <= 14 and player.name or "Player " .. id}
        resend()
        return
    end
    if not game or not seatOf(id) then return end
    if key == "X" then
        leave(id)
    elseif game.phase == GATHER or game.phase == OVER then
        if key == "F" then start() end
    elseif (game.phase == AIM or game.phase == CHARGE) and game.teams[game.team].id == id then
        act(key)
    end
end)

-- The land goes out one circle at a time, new ones first. Each stays up for a few
-- ticks so that no client misses it.
local function landPiece()
    if now % 5 == 0 or not game.sending then
        local slot = game.fresh[1]
        if slot then
            local rest = {}
            for i = 2, #game.fresh do rest[i - 1] = game.fresh[i] end
            game.fresh = rest
        else
            slot = math.floor(now / 5) % SLOTS
        end
        game.sending = slot
    end
    local slot = game.sending
    local x, y, r = 0, 0, 0
    if slot < HILLS then
        local hill = game.hills[slot + 1]
        x, y, r = hill.x, hill.top, hill.size
    end
    for _, crater in ipairs(game.craters) do
        if crater.slot == slot then x, y, r = crater.x, crater.y, crater.r end
    end
    return slot + 32 * (x + 1024 * (y + 512 * r))
end

-- Either gnome of a team, picked at random so that both keep arriving.
local function gnomePiece(team)
    local which = random(PER_TEAM)
    local gnome = game.gnomes[(team - 1) * PER_TEAM + which]
    if not gnome or not gnome.alive then return which - 1 end
    local x, y = math.clamp(nearest(gnome.x), 0, 1023), math.clamp(nearest(gnome.y), 1, 511)
    return which - 1 + 2 * (x + 1024 * (y + 512 * gnome.face))
end

local function names()
    local text = ""
    for i = 1, math.min(4, #seats) do text = text .. (i > 1 and ", " or "") .. seats[i].name end
    return text
end

hook.Add("Step", "Gnomes.battle", function(tick, players)
    now = tick
    random(2) -- keep the sequence moving so each battle depends on when it starts
    local present = {}
    for _, player in ipairs(players) do present[player.id] = true end
    for _, seat in ipairs(seats) do
        if not present[seat.id] then leave(seat.id) end
    end
    if not game then
        for _, player in ipairs(players) do player.view = {lobby = "[E]  Play Gnome Man's Land"} end
        return
    end

    local busy = game.phase ~= GATHER and game.phase ~= OVER
    if busy then play() end
    if game.phase == GATHER then
        game.banner = "Gnome Man's Land"
        game.tag = "Here: " .. names() .. (#seats > 1 and "" or ". Wait for rivals, or fight the computer.")
    end

    -- Health labels take turns too, except while a hit is being shown.
    local counting = game.phase == SETTLE and game.tag ~= ""
    if not counting then game.slot = random(8) - 1 end
    local labelled = game.gnomes[game.slot + 1]
    local shot = game.shot or {x = 0, y = 0, vx = 0, vy = 0}
    local turn = game.phase + 8 * (game.active - 1 + 8 * (game.weapon + 4 * (game.slot + 8 * (game.wind + 16
        + 32 * (round + 2 * math.floor(game.power / 2))))))
    local land, t1, t2, t3, t4 = landPiece(), gnomePiece(1), gnomePiece(2), gnomePiece(3), gnomePiece(4)
    for _, player in ipairs(players) do
        local seat = seatOf(player.id)
        if seat then
            local team = 0 -- just watching
            for i, entry in ipairs(game.teams) do
                if entry.id == player.id then team = i end
            end
            player.view = {
                turn = turn + team * 8388608, banner = game.banner, tag = game.tag,
                label = labelled and "" .. labelled.hp or "", boom = game.boom, land = land,
                shot = shot.x + 1024 * shot.y, speed = serial + 8 * (shot.vx + 1024 + 2048 * (shot.vy + 1024)),
                t1 = t1, t2 = t2, t3 = t3, t4 = t4,
            }
        else
            player.view = {lobby = busy and "[E]  Watch the battle" or "[E]  Join the battle"}
        end
    end
    return busy or nil -- a live update would cut the battle short
end)
