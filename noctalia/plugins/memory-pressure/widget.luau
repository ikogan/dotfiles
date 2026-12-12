--!nonstrict
-- Bar widget for memory pressure. "Used" alone hides what causes stutter on
-- this machine: stalls happen with 10+ GiB available, when the kernel has to
-- reclaim or compact to find contiguous memory. PSI measures that waiting
-- directly, so the glyph color and text follow PSI, not used memory.

local GIB = 1024 * 1024 * 1024
local PAGE = 4096

local interval = tonumber(noctalia.getConfig("interval_ms")) or 2000
local glyph = noctalia.getConfig("glyph") or "container"

local prevTotal = nil
local prevMs = nil

local function gib(bytes)
    return string.format("%.1f", bytes / GIB)
end

local function readPsi()
    local raw = noctalia.readFile("/proc/pressure/memory")
    if not raw then
        return nil
    end
    local psi = {}
    for kind, a10, a60, a300, total in raw:gmatch("(%a+) avg10=([%d.]+) avg60=([%d.]+) avg300=([%d.]+) total=(%d+)") do
        psi[kind] = {
            avg10 = tonumber(a10),
            avg60 = tonumber(a60),
            avg300 = tonumber(a300),
            total = tonumber(total),
        }
    end
    return psi
end

local function readMeminfo()
    local raw = noctalia.readFile("/proc/meminfo") or ""
    local m = {}
    for key, kb in raw:gmatch("(%w+):%s+(%d+) kB") do
        m[key] = tonumber(kb) * 1024
    end
    return m
end

-- mm_stat: orig_data_size compr_data_size mem_used_total ...
local function readZram()
    local raw = noctalia.readFile("/sys/block/zram0/mm_stat")
    if not raw then
        return nil
    end
    local orig, compr, used = raw:match("^%s*(%d+)%s+(%d+)%s+(%d+)")
    if not orig then
        return nil
    end
    return { orig = tonumber(orig), compr = tonumber(compr), ram = tonumber(used) }
end

local function freeHugeBlocksMib()
    local raw = noctalia.readFile("/proc/buddyinfo") or ""
    local total = 0
    for line in raw:gmatch("[^\n]+") do
        if line:find("zone%s+Normal") then
            local order = 0
            for count in line:match("Normal%s+(.*)"):gmatch("%d+") do
                if order >= 9 then
                    total += tonumber(count) * (2 ^ order) * PAGE
                end
                order += 1
            end
        end
    end
    return total / (1024 * 1024)
end

local GAUGE_W, GAUGE_H = 4, 12

local function hexToRgb(hex)
    hex = string.gsub(hex or "#ffffff", "#", "")
    return tonumber(hex:sub(1, 2), 16) or 255, tonumber(hex:sub(3, 4), 16) or 255,
        tonumber(hex:sub(5, 6), 16) or 255
end

-- Blends on_surface toward error the way Noctalia's sysmon widgets tint:
-- untinted under 1% stall, a quarter of the way at 1%, fully error at 10%.
local function tint(stall)
    if stall < 1 then
        return nil
    end
    local f = stall >= 10 and 1 or 0.25 + 0.75 * (stall - 1) / 9
    local r1, g1, b1 = hexToRgb(noctalia.getColor("on_surface"))
    local r2, g2, b2 = hexToRgb(noctalia.getColor("error"))
    local function mix(a, b)
        return math.floor(a + (b - a) * f + 0.5)
    end
    return string.format("#%02x%02x%02x", mix(r1, r2), mix(g1, g2), mix(b1, b2))
end

local function gauge(fraction, color)
    local h = math.floor(GAUGE_H * math.clamp(fraction, 0, 1) + 0.5)
    return ui.column({
        key = "gauge", width = GAUGE_W, height = GAUGE_H, justify = "end",
        fill = color and (color .. "4d") or "on_surface/0.3", radius = GAUGE_W / 2,
    }, {
        ui.box({ height = math.max(h, 1), fill = color or "on_surface", radius = GAUGE_W / 2 }),
    })
end

local function pct3(a, b, c)
    return string.format("%.1f · %.1f · %.1f %%", a, b, c)
end

local function render()
    local psi = readPsi()
    local m = readMeminfo()
    local zram = readZram()
    local huge = freeHugeBlocksMib()

    local now = noctalia.nowMs()
    local stallNow = 0
    if psi and psi.some then
        if prevTotal and prevMs and now > prevMs then
            stallNow = (psi.some.total - prevTotal) / ((now - prevMs) * 1000) * 100
        end
        prevTotal = psi.some.total
        prevMs = now
    end

    local some = psi and psi.some or { avg10 = 0, avg60 = 0, avg300 = 0 }
    local full = psi and psi.full or { avg10 = 0, avg60 = 0, avg300 = 0 }
    local stall = math.max(stallNow, some.avg10, full.avg10 * 2)

    local total = m.MemTotal or 0
    local avail = m.MemAvailable or 0
    local used = total - avail
    local zramRam = zram and zram.ram or 0
    local zramOrig = zram and zram.orig or 0
    local footprint = used - zramRam + zramOrig

    local color = tint(stall)
    local text = stall >= 1 and string.format("%.0f%%", stall) or (gib(avail) .. "G")
    local vertical = barWidget.isVertical()
    local container = vertical and ui.column or ui.row
    barWidget.render(container({ key = color and "tinted" or "plain", gap = 4, align = "center" }, {
        ui.glyph({ key = "g", name = glyph, color = color }),
        gauge(total > 0 and avail / total or 0, color),
        ui.label({ key = "v", text = text, color = color }),
    }))

    local swapped = gib(zramOrig) .. " GiB"
    if zram and zram.compr > 0 then
        swapped ..= string.format(" (%.1f×)", zram.orig / zram.compr)
    end
    barWidget.setTooltip({
        { "Waiting on memory", "" },
        { "Right now", string.format("%.1f %%", stallNow) },
        { "10s · 1m · 5m", pct3(some.avg10, some.avg60, some.avg300) },
        { "Fully stalled", pct3(full.avg10, full.avg60, full.avg300) },
        { "", "" },
        { "Memory", "" },
        { "Available", string.format("%s / %s GiB", gib(avail), gib(total)) },
        { "In use", gib(used) .. " GiB" },
        { "  of which zram", gib(zramRam) .. " GiB" },
        { "Swapped to zram", swapped },
        { "Programs' total", gib(footprint) .. " GiB" },
        { "Free 2 MiB blocks", string.format("%.0f MiB", huge) },
    })
end

function update()
    noctalia.setUpdateInterval(interval)
    render()
end

render()
