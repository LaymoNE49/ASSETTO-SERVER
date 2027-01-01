-- server_menu-v3.lua
-- Серверне меню для AssettoServer / CSP
-- Відкриття/закриття: клавіша TAB

local menuOpen = false
local activeTab = 'players' -- 'players' або 'map'
local toggleKey = ui.KeyIndex.Tab

-- Стан меню
local statusMsg = ''
local statusTimer = 0
local hexInput = '#3889F0'
local selectedTimeHours = 14.0

-- Карта
local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil
local mapLoadTried = false

local presetColors = {
    {name = 'Білий', hex = '#FFFFFF', col = rgbm(1, 1, 1, 1)},
    {name = 'Сірий', hex = '#888888', col = rgbm(0.53, 0.53, 0.53, 1)},
    {name = 'Чорний', hex = '#141414', col = rgbm(0.08, 0.08, 0.08, 1)},
    {name = 'Червоний', hex = '#E53935', col = rgbm(0.90, 0.22, 0.21, 1)},
    {name = 'Помаранч', hex = '#FB8C00', col = rgbm(0.98, 0.55, 0.00, 1)},
    {name = 'Жовтий', hex = '#FDD835', col = rgbm(0.99, 0.85, 0.21, 1)},
    {name = 'Зелений', hex = '#43A047', col = rgbm(0.26, 0.63, 0.28, 1)},
    {name = 'Синій', hex = '#3889F0', col = rgbm(0.22, 0.54, 0.94, 1)},
    {name = 'Фіолет', hex = '#8E24AA', col = rgbm(0.56, 0.14, 0.67, 1)},
}

local function notify(msg)
    statusMsg = tostring(msg or '')
    statusTimer = 4.0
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
    local changed = false
    pcall(function()
        local car = ac.getCar(0)
        if car and car.setPaintColor then
            car:setPaintColor(col)
            changed = true
        end
    end)
    pcall(function()
        local node = ac.findNodes('carRoot:0')
        if node then
            local meshes = node:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body }')
            if meshes then
                meshes:setMaterialProperty('ksAmbient', 0.35)
                meshes:setMaterialProperty('ksDiffuse', 0.65)
                changed = true
            end
        end
    end)
    if changed then
        notify('Колір авто змінено (локально)')
    else
        notify('Цей мод авто не підтримує зміну кольору')
    end
end

local function applyLocalTime(hours)
    local h = math.max(0, math.min(23.99, tonumber(hours) or 12))
    selectedTimeHours = h
    local ok = pcall(function()
        local sim = ac.getSim()
        if ac.setWeatherTimeOffset and sim then
            ac.setWeatherTimeOffset((h * 3600) - (sim.timeHours * 3600))
        end
    end)
    if ok then
        local hh = math.floor(h) % 24
        local mm = math.floor((h - math.floor(h)) * 60)
        notify(string.format('Локальний час: %02d:%02d', hh, mm))
    else
        notify('Не вдалося змінити час')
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
        notify('Телепортація виконана')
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
        if statusTimer == 0 then statusMsg = '' end
    end
    pcall(function()
        if ui.keyboardButtonPressed(toggleKey) then
            menuOpen = not menuOpen
        end
    end)
end

function script.drawUI()
    if not menuOpen then return end

    local ok, err = pcall(function()
        local sim = ac.getSim()
        local winW, winH = 560, 500
        local winPos = vec2((sim.windowWidth - winW) * 0.5, (sim.windowHeight - winH) * 0.5)
        local winSize = vec2(winW, winH)

        ui.beginTransparentWindow('serverPlayerMenuV3', winPos, winSize)

        -- Фон
        ui.drawRectFilled(winPos, winPos + winSize, rgbm(0.08, 0.09, 0.12, 0.88), 14)
        ui.drawRect(winPos, winPos + winSize, rgbm(1, 1, 1, 0.18), 14, 0, 1.2)

        ui.setCursor(vec2(16, 12))
        ui.text('МЕНЮ ГРАВЦЯ  [TAB]')
        ui.sameLine(winW - 110)
        if ui.button('Закрити', vec2(90, 24)) then
            menuOpen = false
        end

        ui.separator()

        -- === КОЛІР АВТО ===
        ui.setCursorX(16)
        ui.text('КОЛІР АВТОМОБІЛЯ:')
        ui.setCursorX(16)
        for i, p in ipairs(presetColors) do
            if i > 1 then ui.sameLine(0, 6) end
            ui.pushStyleColor(ui.StyleColor.Button, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonHovered, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonActive, p.col)
            if ui.button('##c' .. i, vec2(26, 26)) then
                hexInput = p.hex
                applyCarColor(p.col)
            end
            ui.popStyleColor(3)
        end

        ui.setCursorX(16)
        ui.setNextItemWidth(100)
        local newHex, hexChanged = ui.inputText('##hex', hexInput)
        if hexChanged then hexInput = newHex end
        ui.sameLine(0, 8)
        if ui.button('Застосувати HEX', vec2(125, 24)) then
            local c = hexToRgbm(hexInput)
            if c then applyCarColor(c) else notify('Невірний HEX (#RRGGBB)') end
        end
        ui.sameLine(0, 6)
        if ui.button('Скинути колір', vec2(110, 24)) then
            applyCarColor(rgbm(1, 1, 1, 1))
        end

        ui.separator()

        -- === ЛОКАЛЬНИЙ ЧАС ===
        ui.setCursorX(16)
        ui.text('ЧАС (ЛОКАЛЬНО): ' .. formatTime(selectedTimeHours))
        ui.setCursorX(16)
        ui.setNextItemWidth(220)
        local newTime, timeChanged = ui.slider('##time', selectedTimeHours, 0, 23.99, '')
        if timeChanged then
            applyLocalTime(newTime)
        end
        ui.sameLine(0, 8)
        if ui.button('День', vec2(54, 22)) then applyLocalTime(13.0) end
        ui.sameLine(0, 4)
        if ui.button('Захід', vec2(58, 22)) then applyLocalTime(19.5) end
        ui.sameLine(0, 4)
        if ui.button('Ніч', vec2(50, 22)) then applyLocalTime(23.5) end
        ui.sameLine(0, 4)
        if ui.button('Сервер', vec2(66, 22)) then resetLocalTime() end

        ui.separator()

        -- === ТЕЛЕПОРТ ===
        ui.setCursorX(16)
        if ui.button('До гравців', vec2(120, 26)) then
            activeTab = 'players'
        end
        ui.sameLine(0, 8)
        if ui.button('Карта траси', vec2(120, 26)) then
            activeTab = 'map'
            initTrackMap()
        end
        ui.sameLine(0, 8)
        if ui.button('Зум -', vec2(60, 26)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Зум +', vec2(60, 26)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Центр', vec2(64, 26)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

        ui.setCursorX(16)
        ui.beginChild('tpArea', vec2(winW - 32, 230), true)
        if activeTab == 'players' then
            local found = 0
            local count = (sim and sim.carsCount) or 0
            for i = 1, count - 1 do
                local other = ac.getCar(i)
                if other and other.isConnected then
                    found = found + 1
                    ui.text(ac.getDriverName(i))
                    ui.sameLine(winW - 160)
                    if ui.button('Телепорт##' .. i, vec2(110, 22)) then
                        teleportTo(other.position, other.look)
                    end
                end
            end
            if found == 0 then
                ui.text('Немає інших гравців на сервері.')
            end
        else
            if trackMapImage and trackMapInfo then
                local boxPos = ui.getCursorScreenPos()
                local boxSize = vec2(winW - 56, 200)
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
                    ui.drawCircleFilled(pMap, 5, rgbm(0.2, 0.95, 0.4, 1))
                end
                if targetWorldPos then
                    local tMap = worldToMap(targetWorldPos, drawPos, drawSize)
                    ui.drawCircleFilled(tMap, 6, rgbm(0.22, 0.54, 0.94, 1))
                    ui.drawCircle(tMap, 9, rgbm(1, 1, 1, 0.9), 12, 1.5)
                end

                ui.invisibleButton('mapBtn', boxSize)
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
                ui.text('Карта для цієї траси не знайдена (map.ini / map.png).')
            end
        end
        ui.endChild()

        ui.setCursorX(16)
        if ui.button('Телепортуватися сюди', vec2(winW - 32, 34)) then
            if targetWorldPos then
                teleportTo(targetWorldPos)
                menuOpen = false
            else
                notify('Спочатку натисни на карті, щоб обрати точку')
            end
        end

        if statusMsg ~= '' then
            ui.setCursorX(16)
            ui.text(statusMsg)
        end

        ui.endTransparentWindow()
    end)

    if not ok then
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu-v3 error: ' .. tostring(err)) end)
    end
end
