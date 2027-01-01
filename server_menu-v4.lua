-- server_menu-v4.lua
-- Серверне меню для AssettoServer / CSP (Glassmorphism дизайн)
-- Відкриття / закриття: клавіша TAB (або кнопка "Закрити [TAB]")

local menuOpen = false
local activeTab = 'map' -- 'map' або 'players'
local toggleKey = ui.KeyIndex.Tab

-- Для надійної обробки TAB без "пропусків" і подвійних спрацювань
local tabWasDown = false
local statusMsg = 'Готово • [TAB] для відкриття/закриття меню'
local statusTimer = 0

-- Колір авто
local presetColors = {
    {name = 'Білий',       hex = '#FFFFFF', col = rgbm(1.00, 1.00, 1.00, 1)},
    {name = 'Сірий',       hex = '#8E9299', col = rgbm(0.56, 0.57, 0.60, 1)},
    {name = 'Чорний',      hex = '#181A1F', col = rgbm(0.09, 0.10, 0.12, 1)},
    {name = 'Червоний',    hex = '#E53935', col = rgbm(0.90, 0.22, 0.21, 1)},
    {name = 'Помаранчевий',hex = '#FB8C00', col = rgbm(0.98, 0.55, 0.00, 1)},
    {name = 'Жовтий',      hex = '#FDD835', col = rgbm(0.99, 0.85, 0.21, 1)},
    {name = 'Зелений',     hex = '#43A047', col = rgbm(0.26, 0.63, 0.28, 1)},
    {name = 'Блакитний',   hex = '#00ACC1', col = rgbm(0.00, 0.67, 0.76, 1)},
    {name = 'Синій',       hex = '#3889F0', col = rgbm(0.22, 0.54, 0.94, 1)},
    {name = 'Фіолетовий',  hex = '#9C27B0', col = rgbm(0.61, 0.15, 0.69, 1)},
}
local hexInput = '#3889F0'
local defaultBodyColor = rgbm(1, 1, 1, 1)

-- Локальний час
local selectedTimeHours = 14.0

-- Карта та телепорт
local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil
local mapLoadTried = false

local function notify(msg)
    statusMsg = tostring(msg or '')
    statusTimer = 4.0
    pcall(function() ac.toast(statusMsg) end)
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

local function applyCarColor(col)
    if not col then return end
    local ok = false
    pcall(function()
        local car = ac.getCar(0)
        if car and car.setPaintColor then
            car:setPaintColor(col)
            ok = true
        end
    end)
    pcall(function()
        local node = ac.findNodes('carRoot:0')
        if node then
            local meshes = node:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body, material:CAR_PAINT }')
            if meshes then
                meshes:setMaterialProperty('ksAmbient', 0.35)
                meshes:setMaterialProperty('ksDiffuse', 0.65)
                ok = true
            end
        end
    end)
    if ok then
        notify('Колір авто оновлено (локально)')
    else
        notify('Цей мод авто не підтримує зміну кольору через Lua')
    end
end

local function resetCarColor()
    applyCarColor(defaultBodyColor)
    hexInput = '#FFFFFF'
    notify('Колір авто скинуто')
end

local function applyLocalTime(hours)
    local h = math.max(0, math.min(23.99, tonumber(hours) or 14.0))
    selectedTimeHours = h
    local ok = false
    pcall(function()
        local sim = ac.getSim()
        if ac.setWeatherTimeOffset and sim then
            ac.setWeatherTimeOffset((h * 3600) - (sim.timeHours * 3600))
            ok = true
        end
    end)
    if not ok then
        pcall(function()
            if ac.setSimTime then
                ac.setSimTime(h * 3600)
                ok = true
            end
        end)
    end
    local hh = math.floor(h) % 24
    local mm = math.floor((h - math.floor(h)) * 60)
    if ok then
        notify(string.format('Локальний час: %02d:%02d', hh, mm))
    else
        notify('Сервер обмежує зміну часу')
    end
end

local function resetLocalTime()
    pcall(function()
        if ac.setWeatherTimeOffset then
            ac.setWeatherTimeOffset(0)
        end
    end)
    notify('Час синхронізовано з сервером')
end

local function teleportTo(worldPos, lookDir)
    if not worldPos then return end
    local dir = lookDir or vec3(0, 0, 1)
    local safePos = vec3(worldPos.x, worldPos.y + 1.5, worldPos.z)
    local ok = false
    pcall(function()
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, safePos, -dir)
            ok = true
        end
    end)
    if not ok then
        pcall(function()
            if ac.teleportCarTo then
                ac.teleportCarTo(0, safePos, dir)
                ok = true
            end
        end)
    end
    if ok then
        notify('Телепортація виконана!')
    else
        notify('Телепорт заблоковано сервером')
    end
end

local function initTrackMap()
    if mapLoadTried then return end
    mapLoadTried = true
    pcall(function()
        local trackId = ac.getTrackID()
        local layout = ac.getTrackLayout()
        local base = ac.getFolder(ac.FolderID.ContentTracks) .. '/' .. trackId
        local candidates = {}
        if layout and layout ~= '' then
            table.insert(candidates, base .. '/' .. layout)
        end
        table.insert(candidates, base)

        for _, path in ipairs(candidates) do
            local iniPath = path .. '/data/map.ini'
            local pngPath = path .. '/map.png'
            local ini = ac.INIConfig.load(iniPath)
            if ini then
                trackMapInfo = {
                    width = tonumber(ini:get('PARAMETERS', 'WIDTH', 1000)) or 1000,
                    height = tonumber(ini:get('PARAMETERS', 'HEIGHT', 1000)) or 1000,
                    xOffset = tonumber(ini:get('PARAMETERS', 'X_OFFSET', 0)) or 0,
                    zOffset = tonumber(ini:get('PARAMETERS', 'Z_OFFSET', 0)) or 0,
                }
                trackMapImage = pngPath
                break
            end
        end
    end)
end

local function worldToMap(pos, drawPos, drawSize)
    if not trackMapInfo then return drawPos end
    local nx = (pos.x + trackMapInfo.xOffset) / math.max(1, trackMapInfo.width)
    local nz = (pos.z + trackMapInfo.zOffset) / math.max(1, trackMapInfo.height)
    return vec2(drawPos.x + nx * drawSize.x, drawPos.y + nz * drawSize.y)
end

local function mapToWorld(clickPos, drawPos, drawSize)
    if not trackMapInfo then return nil end
    local nx = (clickPos.x - drawPos.x) / math.max(1, drawSize.x)
    local nz = (clickPos.y - drawPos.y) / math.max(1, drawSize.y)
    local wx = nx * trackMapInfo.width - trackMapInfo.xOffset
    local wz = nz * trackMapInfo.height - trackMapInfo.zOffset
    local wy = 0
    pcall(function()
        local car = ac.getCar(0)
        if car then wy = car.position.y end
        if physics and physics.raycastTrack then
            local hit = physics.raycastTrack(vec3(wx, wy + 200, wz), vec3(0, -1, 0), 500)
            if hit and hit ~= -1 then
                wy = (wy + 200) - hit
            end
        end
    end)
    return vec3(wx, wy, wz)
end

local function formatTime(hours)
    local h = math.floor(hours) % 24
    local m = math.floor((hours - math.floor(hours)) * 60)
    return string.format('%02d:%02d', h, m)
end

function script.update(dt)
    if statusTimer > 0 then
        statusTimer = math.max(0, statusTimer - (dt or 0.016))
        if statusTimer == 0 then
            statusMsg = 'Готово • [TAB] для відкриття/закриття меню'
        end
    end

    -- Надійна перевірка натискання TAB через фронт (працює стабільніше, ніж pressed)
    pcall(function()
        local isDown = ui.keyboardButtonDown(toggleKey)
        if isDown and not tabWasDown then
            menuOpen = not menuOpen
            if menuOpen then
                initTrackMap()
            end
        end
        tabWasDown = isDown
    end)
end

function script.drawUI()
    local sim = ac.getSim()
    if not sim then return end
    local screenW = sim.windowWidth or 1920
    local screenH = sim.windowHeight or 1080

    -- === 1. ВЕРХНЯ СКЛЯНА ПІДКАЗКА (завжди видима) ===
    pcall(function()
        local pillW, pillH = 340, 36
        local pillPos = vec2((screenW - pillW) * 0.5, 18)
        ui.beginTransparentWindow('menuHintPill', pillPos, vec2(pillW, pillH))
        ui.drawRectFilled(pillPos, pillPos + vec2(pillW, pillH), rgbm(0.08, 0.09, 0.12, 0.72), 10)
        ui.drawRect(pillPos, pillPos + vec2(pillW, pillH), rgbm(1, 1, 1, 0.22), 10, 0, 1.0)
        ui.setCursor(vec2(16, 9))
        ui.textColored('Натисніть [TAB], щоб відкрити / закрити меню', rgbm(0.95, 0.96, 0.98, 0.95))
        ui.endTransparentWindow()
    end)

    if not menuOpen then return end

    -- === 2. ГОЛОВНЕ СКЛЯНЕ МЕНЮ ===
    local ok, err = pcall(function()
        local winW, winH = 600, 560
        local winPos = vec2((screenW - winW) * 0.5, (screenH - winH) * 0.5 + 16)
        local winSize = vec2(winW, winH)
        local pad = 20
        local cardW = winW - pad * 2

        ui.beginTransparentWindow('serverPlayerMenuV4', winPos, winSize)

        -- Скляний фон (Glassmorphism)
        ui.drawRectFilled(winPos, winPos + winSize, rgbm(0.09, 0.10, 0.13, 0.78), 16)
        ui.drawRect(winPos, winPos + winSize, rgbm(1, 1, 1, 0.22), 16, 0, 1.2)

        -- Заголовок
        ui.setCursor(vec2(pad, 16))
        ui.textColored('МЕНЮ ГРАВЦЯ', rgbm(1, 1, 1, 0.98))
        ui.setCursor(vec2(pad, 36))
        ui.textColored('[TAB] - Відкрити / Закрити меню', rgbm(0.75, 0.79, 0.86, 0.85))

        ui.setCursor(vec2(winW - 140, 20))
        if ui.button('X  Закрити [TAB]', vec2(120, 30)) then
            menuOpen = false
        end

        -- === КАРТКА 1: КОЛІР АВТОМОБІЛЯ ===
        local c1Y = 70
        local c1H = 104
        ui.drawRectFilled(winPos + vec2(pad, c1Y), winPos + vec2(pad + cardW, c1Y + c1H), rgbm(0.14, 0.15, 0.19, 0.62), 10)
        ui.drawRect(winPos + vec2(pad, c1Y), winPos + vec2(pad + cardW, c1Y + c1H), rgbm(1, 1, 1, 0.12), 10, 0, 1)

        ui.setCursor(vec2(pad + 14, c1Y + 10))
        ui.textColored('КОЛІР АВТОМОБІЛЯ', rgbm(0.86, 0.89, 0.94, 0.95))

        ui.setCursor(vec2(pad + 14, c1Y + 32))
        for i, p in ipairs(presetColors) do
            if i > 1 then ui.sameLine(0, 7) end
            ui.pushStyleColor(ui.StyleColor.Button, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonHovered, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonActive, p.col)
            if ui.button('##col_' .. i, vec2(26, 26)) then
                hexInput = p.hex
                applyCarColor(p.col)
            end
            ui.popStyleColor(3)
        end

        ui.setCursor(vec2(pad + 14, c1Y + 66))
        ui.setNextItemWidth(110)
        local newHex, hexChanged = ui.inputText('##hexInput', hexInput)
        if hexChanged then hexInput = newHex end
        ui.sameLine(0, 10)
        if ui.button('Застосувати', vec2(110, 26)) then
            local c = hexToRgbm(hexInput)
            if c then applyCarColor(c) else notify('Формат HEX: #RRGGBB') end
        end
        ui.sameLine(0, 8)
        if ui.button('Скинути колір', vec2(115, 26)) then
            resetCarColor()
        end

        -- === КАРТКА 2: ЧАС (ЛОКАЛЬНО) ===
        local c2Y = 186
        local c2H = 74
        ui.drawRectFilled(winPos + vec2(pad, c2Y), winPos + vec2(pad + cardW, c2Y + c2H), rgbm(0.14, 0.15, 0.19, 0.62), 10)
        ui.drawRect(winPos + vec2(pad, c2Y), winPos + vec2(pad + cardW, c2Y + c2H), rgbm(1, 1, 1, 0.12), 10, 0, 1)

        ui.setCursor(vec2(pad + 14, c2Y + 10))
        ui.textColored('ЧАС (ЛОКАЛЬНО): ' .. formatTime(selectedTimeHours), rgbm(0.86, 0.89, 0.94, 0.95))

        ui.setCursor(vec2(pad + 14, c2Y + 36))
        ui.setNextItemWidth(250)
        local newTime, timeChanged = ui.slider('##timeSlider', selectedTimeHours, 0, 23.99, '')
        if timeChanged then
            applyLocalTime(newTime)
        end
        ui.sameLine(0, 14)
        if ui.button('День', vec2(56, 24)) then applyLocalTime(13.0) end
        ui.sameLine(0, 6)
        if ui.button('Захід', vec2(58, 24)) then applyLocalTime(19.5) end
        ui.sameLine(0, 6)
        if ui.button('Ніч', vec2(48, 24)) then applyLocalTime(23.5) end
        ui.sameLine(0, 6)
        if ui.button('Сервер', vec2(66, 24)) then resetLocalTime() end

        -- === КАРТКА 3: ТЕЛЕПОРТ ===
        local c3Y = 272
        local c3H = 240
        ui.drawRectFilled(winPos + vec2(pad, c3Y), winPos + vec2(pad + cardW, c3Y + c3H), rgbm(0.14, 0.15, 0.19, 0.62), 10)
        ui.drawRect(winPos + vec2(pad, c3Y), winPos + vec2(pad + cardW, c3Y + c3H), rgbm(1, 1, 1, 0.12), 10, 0, 1)

        ui.setCursor(vec2(pad + 14, c3Y + 10))
        ui.textColored('ТЕЛЕПОРТ', rgbm(0.86, 0.89, 0.94, 0.95))

        ui.setCursor(vec2(pad + 14, c3Y + 34))
        if ui.button('До гравців', vec2(105, 26)) then
            activeTab = 'players'
        end
        ui.sameLine(0, 6)
        if ui.button('Карта траси', vec2(115, 26)) then
            activeTab = 'map'
            initTrackMap()
        end
        ui.sameLine(0, 82)
        if ui.button('Зум -', vec2(60, 26)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
        ui.sameLine(0, 6)
        if ui.button('Зум +', vec2(60, 26)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
        ui.sameLine(0, 6)
        if ui.button('Центр', vec2(64, 26)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

        ui.setCursor(vec2(pad + 14, c3Y + 68))
        ui.beginChild('tpContent', vec2(cardW - 28, 118), true)
        if activeTab == 'players' then
            local found = 0
            local count = sim.carsCount or 0
            for i = 1, count - 1 do
                local other = ac.getCar(i)
                if other and other.isConnected then
                    found = found + 1
                    ui.text(ac.getDriverName(i))
                    ui.sameLine(cardW - 150)
                    if ui.button('Телепорт##' .. i, vec2(100, 22)) then
                        teleportTo(other.position, other.look)
                    end
                end
            end
            if found == 0 then
                ui.textColored('Немає інших гравців на сервері.', rgbm(0.75, 0.78, 0.85, 0.9))
            end
        else
            if trackMapImage and trackMapInfo then
                local boxPos = ui.getCursorScreenPos()
                local boxSize = vec2(cardW - 44, 102)
                local aspect = trackMapInfo.width / math.max(1, trackMapInfo.height)
                local drawH = boxSize.y * mapZoom
                local drawW = drawH * aspect
                local drawPos = vec2(
                    boxPos.x + (boxSize.x - drawW) * 0.5 + mapOffset.x,
                    boxPos.y + (boxSize.y - drawH) * 0.5 + mapOffset.y
                )
                local drawSize = vec2(drawW, drawH)

                ui.drawImage(trackMapImage, drawPos, drawPos + drawSize, rgbm(1, 1, 1, 0.92))

                local car = ac.getCar(0)
                if car then
                    local pMap = worldToMap(car.position, drawPos, drawSize)
                    ui.drawCircleFilled(pMap, 5, rgbm(0.20, 0.95, 0.40, 1.0))
                end
                if targetWorldPos then
                    local tMap = worldToMap(targetWorldPos, drawPos, drawSize)
                    ui.drawCircleFilled(tMap, 6, rgbm(0.22, 0.54, 0.94, 1.0))
                    ui.drawCircle(tMap, 9, rgbm(1, 1, 1, 0.95), 12, 1.5)
                end

                ui.invisibleButton('mapHitArea', boxSize)
                if ui.itemHovered() then
                    if ui.mouseClicked(ui.MouseButton.Left) then
                        targetWorldPos = mapToWorld(ui.mousePos(), drawPos, drawSize)
                        notify('Мітку на карті встановлено')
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
            else
                ui.textColored('Карта для цієї траси не знайдена (map.ini / map.png).', rgbm(0.95, 0.60, 0.45, 1))
            end
        end
        ui.endChild()

        -- Синя кнопка "Телепортуватися сюди"
        ui.setCursor(vec2(pad + 14, c3Y + 194))
        ui.pushStyleColor(ui.StyleColor.Button, rgbm(0.18, 0.49, 0.96, 1.0))
        ui.pushStyleColor(ui.StyleColor.ButtonHovered, rgbm(0.26, 0.57, 1.00, 1.0))
        ui.pushStyleColor(ui.StyleColor.ButtonActive, rgbm(0.14, 0.42, 0.85, 1.0))
        if ui.button('Телепортуватися сюди', vec2(cardW - 28, 34)) then
            if targetWorldPos then
                teleportTo(targetWorldPos)
                menuOpen = false
            else
                notify('Спочатку натисніть на карті, щоб обрати точку')
            end
        end
        ui.popStyleColor(3)

        -- Нижній рядок статусу
        ui.setCursor(vec2(pad, winH - 34))
        ui.textColored(statusMsg, rgbm(0.82, 0.85, 0.90, 0.9))

        ui.endTransparentWindow()
    end)

    if not ok then
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu-v4 error: ' .. tostring(err)) end)
    end
end
