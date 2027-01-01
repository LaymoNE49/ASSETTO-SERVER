-- server_menu_video_tp.lua
-- Меню гравця (CSP / AssettoServer) з телепортом у будь-яку точку карти як на відео
-- Відкриття / закриття: M (резерв: Insert / F6)

local menuOpen = false
local activeTab = 'map' -- 'players' або 'map'
local prevM, prevIns, prevF6 = false, false, false

local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local statusText = 'M — меню • ЛКМ по карті: мітка • ПКМ: тягнути'
local statusTimer = 0
local lastError = ''

-- Карта та телепорт
local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local mapData = nil -- { w, h, xOff, zOff, imgPath, mode }
local mapInitTried = false

-- Кеш координат із map.ini / ai / spawn
local function fileExists(p)
    local ok = false
    pcall(function()
        if ac and ac.io and ac.io.fileExists then
            ok = ac.io.fileExists(p)
        elseif io and io.fileExists then
            ok = io.fileExists(p)
        end
    end)
    return ok
end

local function notify(msg)
    statusText = tostring(msg or '')
    statusTimer = 4.5
    pcall(function() ac.toast(statusText) end)
end

local function hexToRgbm(hex)
    hex = tostring(hex or ''):gsub('#', ''):gsub('%s+', '')
    if #hex ~= 6 then return nil end
    local r = tonumber(hex:sub(1, 2), 16)
    local g = tonumber(hex:sub(3, 4), 16)
    local b = tonumber(hex:sub(5, 6), 16)
    if not (r and g and b) then return nil end
    return rgbm(r / 255, g / 255, b / 255, 1)
end

local presetColors = {
    rgbm(1.00, 1.00, 1.00, 1),
    rgbm(0.60, 0.63, 0.65, 1),
    rgbm(0.12, 0.13, 0.16, 1),
    rgbm(0.94, 0.27, 0.27, 1),
    rgbm(0.98, 0.45, 0.09, 1),
    rgbm(0.98, 0.80, 0.08, 1),
    rgbm(0.13, 0.77, 0.37, 1),
    rgbm(0.02, 0.71, 0.83, 1),
    rgbm(0.23, 0.51, 0.96, 1),
    rgbm(0.66, 0.33, 0.97, 1),
}

local function applyCarColor(col)
    if not col then return end
    local applied = false
    pcall(function()
        if ac.setCarPaintColor then ac.setCarPaintColor(0, col); applied = true end
    end)
    pcall(function()
        local car = ac.getCar(0)
        if car and car.setPaintColor then car:setPaintColor(col); applied = true end
    end)
    pcall(function()
        local root = ac.findNodes('carRoot:0')
        if root then
            local m = root:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body, material:CAR_PAINT }')
            if m then
                m:setMaterialProperty('ksDiffuse', rgb(col.r, col.g, col.b))
                applied = true
            end
        end
    end)
    notify(applied and 'Колір застосовано (локально)' or 'Сервер/мод блокує зміну кольору')
end

local function applyLocalTime(h)
    selectedTimeHours = math.max(0, math.min(23.99, tonumber(h) or 14))
    local ok = false
    pcall(function()
        local sim = ac.getSim()
        if sim and ac.setWeatherTimeOffset then
            ac.setWeatherTimeOffset((selectedTimeHours * 3600) - ((sim.timeHours or 0) * 3600))
            ok = true
        end
    end)
    local hh = math.floor(selectedTimeHours) % 24
    local mm = math.floor((selectedTimeHours % 1) * 60)
    notify(ok and string.format('Час: %02d:%02d', hh, mm) or 'Сервер блокує зміну часу')
end

local function resetLocalTime()
    pcall(function() if ac.setWeatherTimeOffset then ac.setWeatherTimeOffset(0) end end)
    notify('Час синхронізовано з сервером')
end

-- Пошук map.ini та map.png (як у CSP/AssettoServer)
local function initMap()
    if mapInitTried then return end
    mapInitTried = true
    pcall(function()
        local trackId = tostring(ac.getTrackID() or '')
        local layout = tostring(ac.getTrackLayout() or '')
        local base = ac.getFolder(ac.FolderID.ContentTracks) .. '/' .. trackId
        local dirs = {}
        if layout ~= '' then table.insert(dirs, base .. '/' .. layout) end
        table.insert(dirs, base)

        for _, d in ipairs(dirs) do
            local iniPath = d .. '/data/map.ini'
            local pngPath = d .. '/map.png'
            local ini = ac.INIConfig.load(iniPath)
            if ini then
                local w = tonumber(ini:get('PARAMETERS', 'WIDTH', 0)) or 0
                local h = tonumber(ini:get('PARAMETERS', 'HEIGHT', 0)) or 0
                if w <= 0 then w = 1200 end
                if h <= 0 then h = 1200 end
                mapData = {
                    w = w,
                    h = h,
                    xOff = tonumber(ini:get('PARAMETERS', 'X_OFFSET', 0)) or 0,
                    zOff = tonumber(ini:get('PARAMETERS', 'Z_OFFSET', 0)) or 0,
                    imgPath = fileExists(pngPath) and pngPath or nil,
                    mode = fileExists(pngPath) and 'map.png' or 'grid',
                }
                return
            end
        end
        mapData = { w = 2400, h = 2400, xOff = 1200, zOff = 1200, imgPath = nil, mode = 'grid' }
    end)
end

local function worldToMap(pos, drawPos, drawSize)
    if not mapData then return drawPos end
    local nx = (pos.x + mapData.xOff) / math.max(1, mapData.w)
    local nz = (pos.z + mapData.zOff) / math.max(1, mapData.h)
    return vec2(drawPos.x + nx * drawSize.x, drawPos.y + nz * drawSize.y)
end

-- Переклад кліку на карті у світові координати + raycast по полотну/землі
local function mapToWorld(clickPos, drawPos, drawSize)
    if not mapData then return nil end
    local nx = (clickPos.x - drawPos.x) / math.max(1, drawSize.x)
    local nz = (clickPos.y - drawPos.y) / math.max(1, drawSize.y)
    local wx = nx * mapData.w - mapData.xOff
    local wz = nz * mapData.h - mapData.zOff
    local wy = 0

    pcall(function()
        local car = ac.getCar(0)
        if car then wy = car.position.y end
        if physics and physics.raycastTrack then
            local origin = vec3(wx, wy + 350, wz)
            local dist = physics.raycastTrack(origin, vec3(0, -1, 0), 800)
            if dist and dist > 0 and dist < 790 then
                wy = origin.y - dist
            end
        end
    end)
    return vec3(wx, wy, wz)
end

-- Телепорт у будь-яку точку з обходом блокування швидкості/фізики
local function teleportToWorld(pos)
    if not pos then
        notify('Спочатку клікни по карті')
        return
    end
    local target = vec3(pos.x, pos.y + 1.15, pos.z)
    local done = false

    -- 1. Стандартний physics.setCarPosition (якщо дозволено сервером)
    pcall(function()
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, target, vec3(0, 0, 1))
            if physics.setCarVelocity then
                physics.setCarVelocity(0, vec3(0, 0, 0))
            end
            done = true
        end
    end)

    -- 2. Запасний виклик ac.setCarPosition / ac.teleportCarTo
    if not done then
        pcall(function()
            if ac.teleportCarTo then
                ac.teleportCarTo(0, target, vec3(0, 0, 1))
                done = true
            elseif ac.setCarPosition then
                ac.setCarPosition(0, target, vec3(0, 0, 1))
                done = true
            end
        end)
    end

    if done then
        notify(string.format('Тп: %.0f, %.0f, %.0f', pos.x, pos.y, pos.z))
    else
        notify('Сервер блокує телепорт (потрібен серверний Lua/RPC)')
    end
end

local function edgeKey(keyIdx, prev)
    local down = false
    pcall(function()
        if keyIdx and ui.keyboardButtonDown then
            down = ui.keyboardButtonDown(keyIdx)
        end
    end)
    return down and not prev, down
end

local function pollKeys()
    local ki = ui.KeyIndex or {}
    local pM, dM = edgeKey(ki.M, prevM); prevM = dM
    local pI, dI = edgeKey(ki.Insert, prevIns); prevIns = dI
    local pF, dF = edgeKey(ki.F6, prevF6); prevF6 = dF
    if pM or pI or pF then
        menuOpen = not menuOpen
        if menuOpen then
            initMap()
            pcall(function()
                if ac.setSystemMouseCursorVisible then ac.setSystemMouseCursorVisible(true) end
            end)
        end
    end
end

function script.update(dt)
    if statusTimer > 0 then
        statusTimer = math.max(0, statusTimer - (dt or 0.016))
        if statusTimer == 0 then
            statusText = 'M — меню • ЛКМ по карті: мітка • ПКМ: тягнути'
        end
    end
    pollKeys()
end

local function drawGlass(p0, p1, alpha, borderAlpha)
    pcall(function()
        ui.drawRectFilled(p0, p1, rgbm(0.08, 0.10, 0.14, alpha or 0.72), 16)
        ui.drawRect(p0, p1, rgbm(1, 1, 1, borderAlpha or 0.28), 16, 0, 1.3)
    end)
end

function script.drawUI()
    pollKeys()

    local sim = ac.getSim()
    if not sim then return end
    local sw = sim.windowWidth or 1920
    local sh = sim.windowHeight or 1080

    -- Компактна підказка зверху
    pcall(function()
        local w, h = 260, 28
        local pos = vec2((sw - w) * 0.5, 12)
        ui.beginTransparentWindow('tpHintBar', pos, vec2(w, h))
        local wp = ui.getWindowPos()
        drawGlass(wp, wp + vec2(w, h), 0.70, 0.25)
        ui.setCursor(vec2(14, 6))
        ui.textColored('M — меню гравця', rgbm(0.96, 0.98, 1, 1))
        ui.endTransparentWindow()
    end)

    if not menuOpen then return end

    local winW, winH = 680, 620
    local winPos = vec2((sw - winW) * 0.5, (sh - winH) * 0.5)

    local ok, err = pcall(function()
        ui.setNextWindowPos(winPos, ui.Cond.FirstUseEver)
        ui.setNextWindowSize(vec2(winW, winH), ui.Cond.FirstUseEver)
        ui.beginTransparentWindow('playerMenuVideoTP', winPos, vec2(winW, winH))

        local wp = ui.getWindowPos()
        local ws = ui.getWindowSize()
        drawGlass(wp, wp + ws, 0.80, 0.30)

        -- Заголовок
        ui.setCursor(vec2(20, 16))
        ui.textColored('Меню игрока', rgbm(1, 1, 1, 1))
        ui.sameLine(ws.x - 110)
        if ui.button('Закрити', vec2(90, 26)) then menuOpen = false end

        -- Колір авто (як на відео)
        ui.setCursor(vec2(20, 52))
        ui.textColored('Цвет автомобиля', rgbm(0.85, 0.90, 0.96, 1))
        ui.setCursor(vec2(20, 76))
        for i, col in ipairs(presetColors) do
            if i > 1 then ui.sameLine(0, 6) end
            ui.pushStyleColor(ui.StyleColor.Button, col)
            ui.pushStyleColor(ui.StyleColor.ButtonHovered, col)
            ui.pushStyleColor(ui.StyleColor.ButtonActive, col)
            if ui.button('##c' .. i, vec2(26, 26)) then applyCarColor(col) end
            ui.popStyleColor(3)
        end
        ui.sameLine(0, 12)
        ui.setNextItemWidth(95)
        local nh, ch = ui.inputText('##hex', hexInput)
        if ch then hexInput = nh end
        ui.sameLine(0, 6)
        if ui.button('Применить', vec2(92, 26)) then
            local c = hexToRgbm(hexInput)
            if c then applyCarColor(c) else notify('Формат: #RRGGBB') end
        end

        -- Локальний час
        local hh = math.floor(selectedTimeHours) % 24
        local mm = math.floor((selectedTimeHours % 1) * 60)
        ui.setCursor(vec2(20, 114))
        ui.textColored(string.format('Время (локально): %02d:%02d', hh, mm), rgbm(0.85, 0.90, 0.96, 1))
        ui.setCursor(vec2(20, 138))
        ui.setNextItemWidth(340)
        local nt, ct = ui.slider('##time', selectedTimeHours, 0, 23.99, '')
        if ct then applyLocalTime(nt) end
        ui.sameLine(0, 8)
        if ui.button('День', vec2(58, 24)) then applyLocalTime(13.0) end
        ui.sameLine(0, 4)
        if ui.button('Ніч', vec2(54, 24)) then applyLocalTime(23.5) end
        ui.sameLine(0, 4)
        if ui.button('Сервер', vec2(68, 24)) then resetLocalTime() end

        -- Вкладки телепорту (фокус на карті)
        ui.setCursor(vec2(20, 176))
        if ui.button('К игроку', vec2((ws.x - 48) * 0.5, 28)) then activeTab = 'players' end
        ui.sameLine(0, 8)
        if ui.button('К маркеру (карта)', vec2((ws.x - 48) * 0.5, 28)) then activeTab = 'map'; initMap() end

        -- Карта / гравці
        ui.setCursor(vec2(20, 214))
        ui.beginChild('tpMapArea', vec2(ws.x - 40, 315), true)

        if activeTab == 'players' then
            local found = 0
            for i = 1, (sim.carsCount or 1) - 1 do
                local other = ac.getCar(i)
                if other and other.isConnected then
                    found = found + 1
                    ui.text(ac.getDriverName(i) or ('Car #' .. i))
                    ui.sameLine(ws.x - 175)
                    if ui.button('Тп##' .. i, vec2(105, 22)) then
                        teleportToWorld(other.position)
                    end
                end
            end
            if found == 0 then
                ui.textColored('Сейчас нет других игроков на сервере.', rgbm(0.80, 0.84, 0.90, 1))
            end
        else
            initMap()
            local boxPos = ui.getCursorScreenPos()
            local boxSize = vec2(ws.x - 68, 292)

            -- Панель зуму поверх карти (як на відео)
            ui.setCursor(vec2(10, 8))
            ui.textColored('Карта ' .. tostring(ac.getTrackID() or ''), rgbm(0.95, 0.97, 1, 1))
            ui.sameLine(boxSize.x - 210)
            if ui.button('Зум -', vec2(52, 22)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
            ui.sameLine(0, 4)
            if ui.button('Зум +', vec2(52, 22)) then mapZoom = math.min(5.0, mapZoom + 0.25) end
            ui.sameLine(0, 4)
            if ui.button('Центр', vec2(60, 22)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

            local aspect = (mapData and mapData.w or 1200) / math.max(1, (mapData and mapData.h or 1200))
            local drawH = boxSize.y * mapZoom
            local drawW = drawH * aspect
            local drawPos = vec2(
                boxPos.x + (boxSize.x - drawW) * 0.5 + mapOffset.x,
                boxPos.y + (boxSize.y - drawH) * 0.5 + mapOffset.y
            )
            local drawSize = vec2(drawW, drawH)

            ui.drawRectFilled(boxPos, boxPos + boxSize, rgbm(0.05, 0.06, 0.09, 0.95), 10)
            if mapData and mapData.imgPath then
                ui.drawImage(mapData.imgPath, drawPos, drawPos + drawSize, rgbm(1, 1, 1, 0.95))
            else
                -- Сітка для вільного телепорту, якщо map.png відсутній
                for g = 1, 7 do
                    local gx = boxPos.x + (boxSize.x / 8) * g
                    local gy = boxPos.y + (boxSize.y / 8) * g
                    ui.drawLine(vec2(gx, boxPos.y), vec2(gx, boxPos.y + boxSize.y), rgbm(1, 1, 1, 0.08), 1)
                    ui.drawLine(vec2(boxPos.x, gy), vec2(boxPos.x + boxSize.x, gy), rgbm(1, 1, 1, 0.08), 1)
                end
            end

            -- Гравець (зелена точка) і мітка телепорту (синя/біла)
            local car = ac.getCar(0)
            if car then
                local cp = worldToMap(car.position, drawPos, drawSize)
                ui.drawCircleFilled(cp, 5, rgbm(0.16, 0.90, 0.40, 1))
            end
            if targetWorldPos then
                local tp = worldToMap(targetWorldPos, drawPos, drawSize)
                ui.drawCircleFilled(tp, 6, rgbm(0.23, 0.51, 0.96, 1))
                ui.drawCircle(tp, 11, rgbm(1, 1, 1, 0.95), 16, 1.8)
            end

            ui.setCursorScreenPos(boxPos)
            ui.invisibleButton('mapInteract', boxSize)
            if ui.itemHovered() then
                local wheel = ui.mouseWheel()
                if wheel ~= 0 then
                    mapZoom = math.max(0.5, math.min(5.0, mapZoom + wheel * 0.2))
                end
                if ui.mouseClicked(ui.MouseButton.Left) then
                    targetWorldPos = mapToWorld(ui.mousePos(), drawPos, drawSize)
                    if targetWorldPos then
                        notify(string.format('Мітка: %.0f, %.0f', targetWorldPos.x, targetWorldPos.z))
                    end
                end
                if ui.mouseDown(ui.MouseButton.Right) then
                    if not isDraggingMap then
                        isDraggingMap = true
                        lastMousePos = ui.mousePos()
                    else
                        mapOffset = mapOffset + (ui.mousePos() - lastMousePos)
                        lastMousePos = ui.mousePos()
                    end
                else
                    isDraggingMap = false
                end
            else
                isDraggingMap = false
            end
        end
        ui.endChild()

        -- Кнопка телепорту в обрану точку
        ui.setCursor(vec2(20, 540))
        ui.pushStyleColor(ui.StyleColor.Button, rgbm(0.20, 0.52, 0.96, 1))
        ui.pushStyleColor(ui.StyleColor.ButtonHovered, rgbm(0.30, 0.62, 1.0, 1))
        ui.pushStyleColor(ui.StyleColor.ButtonActive, rgbm(0.15, 0.40, 0.80, 1))
        if ui.button('Телепортироваться', vec2(ws.x - 40, 38)) then
            teleportToWorld(targetWorldPos)
            menuOpen = false
        end
        ui.popStyleColor(3)

        ui.setCursor(vec2(20, 586))
        ui.textColored(statusText, rgbm(0.85, 0.90, 0.96, 1))
        if lastError ~= '' then
            ui.setCursor(vec2(20, 603))
            ui.textColored('ERR: ' .. lastError, rgbm(1, 0.45, 0.45, 1))
        end

        ui.endTransparentWindow()
    end)

    if not ok then
        lastError = tostring(err)
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu_video_tp error: ' .. lastError) end)
    end
end
