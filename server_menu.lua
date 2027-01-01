-- server_menu.lua (v2 - стабільний UI без обрізання + безпечні виклики CSP)
-- Сумісно з серверними скриптами CSP / AssettoServer (колір авто, локальний час, телепорт)

local menuOpen = false
local activeTab = 'map' -- 'map' або 'players'
local toggleKey = ui.KeyIndex.M

-- Безпечний стан
local statusMsg = ''
local statusTimer = 0
local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local localTimeActive = false

-- Карта та телепорт
local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil

local presetColors = {
    {name = 'Білий', hex = '#FFFFFF', col = rgbm(1, 1, 1, 1)},
    {name = 'Сірий', hex = '#888888', col = rgbm(0.53, 0.53, 0.53, 1)},
    {name = 'Чорний', hex = '#141414', col = rgbm(0.08, 0.08, 0.08, 1)},
    {name = 'Червоний', hex = '#E53935', col = rgbm(0.90, 0.22, 0.21, 1)},
    {name = 'Помаранчевий', hex = '#FB8C00', col = rgbm(0.98, 0.55, 0.00, 1)},
    {name = 'Жовтий', hex = '#FDD835', col = rgbm(0.99, 0.85, 0.21, 1)},
    {name = 'Зелений', hex = '#43A047', col = rgbm(0.26, 0.63, 0.28, 1)},
    {name = 'Блакитний', hex = '#00ACC1', col = rgbm(0.00, 0.67, 0.76, 1)},
    {name = 'Синій', hex = '#3889F0', col = rgbm(0.22, 0.54, 0.94, 1)},
    {name = 'Фіолетовий', hex = '#8E24AA', col = rgbm(0.56, 0.14, 0.67, 1)},
}

local function notify(msg)
    statusMsg = msg
    statusTimer = 4.0
    pcall(function() ac.toast(msg) end)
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
        local carNode = ac.findNodes('carRoot:0')
        if carNode then
            local meshes = carNode:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body }')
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
    applyCarColor(rgbm(1, 1, 1, 1))
    notify('Колір скинуто')
end

local function applyLocalTime(hours)
    local h = math.max(0, math.min(23.99, tonumber(hours) or 12))
    selectedTimeHours = h
    localTimeActive = true
    local applied = false
    pcall(function()
        local sim = ac.getSim()
        local offset = (h * 3600) - (sim.timeHours * 3600)
        if ac.setWeatherTimeOffset then
            ac.setWeatherTimeOffset(offset)
            applied = true
        end
    end)
    if not applied then
        pcall(function()
            if ac.setSimTime then
                ac.setSimTime(h * 3600)
                applied = true
            end
        end)
    end
    if applied then
        notify(string.format('Локальний час: %02d:%02d', math.floor(h), math.floor((h - math.floor(h)) * 60)))
    else
        notify('Сервер блокує зміну локального часу')
    end
end

local function resetLocalTime()
    localTimeActive = false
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
    local done = false

    pcall(function()
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, safePos, -dir)
            done = true
        end
    end)
    if not done then
        pcall(function()
            if ac.teleportCarTo then
                ac.teleportCarTo(0, safePos, dir)
                done = true
            end
        end)
    end
    if done then
        notify('Телепортація виконана')
    else
        notify('Телепорт заблоковано сервером або недоступний у цьому контексті')
    end
end

local function initTrackMap()
    if trackMapInfo then return end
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
            if menuOpen then initTrackMap() end
        end
    end)
end

function script.drawUI()
    if not menuOpen then return end

    local ok, err = pcall(function()
        local sim = ac.getSim()
        local winSize = vec2(660, 620)
        local winPos = vec2((sim.windowWidth - winSize.x) * 0.5, (sim.windowHeight - winSize.y) * 0.5)

        ui.setNextWindowPos(winPos, ui.Cond.FirstUseEver)
        ui.setNextWindowSize(winSize, ui.Cond.FirstUseEver)

        ui.beginTransparentWindow('serverPlayerMenuV2', winPos, winSize)
        local p0 = ui.getWindowPos()
        local p1 = p0 + ui.getWindowSize()
        ui.drawRectFilled(p0, p1, rgbm(0.07, 0.08, 0.11, 0.85), 16)
        ui.drawRect(p0, p1, rgbm(1, 1, 1, 0.18), 16, 0, 1.2)

        -- Шапка
        ui.textColored('Меню гравця (v2)', rgbm(1, 1, 1, 0.96))
        ui.sameLine(winSize.x - 120)
        if ui.button('Закрити [M]', vec2(100, 28)) then
            menuOpen = false
        end
        ui.separator()

        -- 1. Колір авто (безпечний grid без ламання курсора)
        ui.textColored('КОЛІР АВТОМОБІЛЯ', rgbm(0.72, 0.80, 0.92, 1))
        for i, p in ipairs(presetColors) do
            if i > 1 then ui.sameLine(0, 6) end
            ui.pushStyleColor(ui.StyleColor.Button, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonHovered, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonActive, p.col)
            if ui.button('##col_' .. i, vec2(26, 26)) then
                hexInput = p.hex
                applyCarColor(p.col)
            end
            ui.popStyleColor(3)
        end

        ui.spacing()
        ui.setNextItemWidth(110)
        local newHex, hexChanged = ui.inputText('##hexInput', hexInput)
        if hexChanged then hexInput = newHex end
        ui.sameLine(0, 8)
        if ui.button('Застосувати', vec2(110, 26)) then
            local c = hexToRgbm(hexInput)
            if c then applyCarColor(c) else notify('Формат HEX: #RRGGBB') end
        end
        ui.sameLine(0, 6)
        if ui.button('Скинути##c', vec2(80, 26)) then
            resetCarColor()
        end

        ui.spacing()
        ui.separator()

        -- 2. Локальний час
        ui.textColored('ЧАС (ЛОКАЛЬНО): ' .. formatTime(selectedTimeHours), rgbm(0.72, 0.80, 0.92, 1))
        ui.setNextItemWidth(260)
        local newTime, timeChanged = ui.slider('##timeSlider', selectedTimeHours, 0, 23.99, '')
        if timeChanged then applyLocalTime(newTime) end

        ui.sameLine(0, 8)
        if ui.button('День', vec2(52, 24)) then applyLocalTime(13.0) end
        ui.sameLine(0, 4)
        if ui.button('Захід', vec2(56, 24)) then applyLocalTime(19.5) end
        ui.sameLine(0, 4)
        if ui.button('Ніч', vec2(50, 24)) then applyLocalTime(23.5) end
        ui.sameLine(0, 4)
        if ui.button('Сервер', vec2(64, 24)) then resetLocalTime() end

        ui.spacing()
        ui.separator()

        -- 3. Телепорт
        ui.textColored('ТЕЛЕПОРТ', rgbm(0.72, 0.80, 0.92, 1))
        if ui.button('По карті', vec2(140, 28)) then
            activeTab = 'map'
            initTrackMap()
        end
        ui.sameLine(0, 8)
        if ui.button('До гравця', vec2(140, 28)) then
            activeTab = 'players'
        end
        ui.sameLine(0, 8)
        if ui.button('Зум -', vec2(64, 28)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Зум +', vec2(64, 28)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Центр', vec2(68, 28)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

        ui.spacing()
        ui.beginChild('teleportBox', vec2(winSize.x - 36, 285), true)
        if activeTab == 'players' then
            local found = 0
            for i = 1, (sim.carsCount or 1) - 1 do
                local other = ac.getCar(i)
                if other and other.isConnected then
                    found = found + 1
                    ui.text(ac.getDriverName(i))
                    ui.sameLine(winSize.x - 190)
                    if ui.button('Телепорт##' .. i, vec2(120, 24)) then
                        teleportTo(other.position, other.look)
                    end
                end
            end
            if found == 0 then
                ui.textColored('Немає інших гравців на сервері.', rgbm(0.7, 0.72, 0.78, 1))
            end
        else
            if trackMapImage and trackMapInfo then
                local boxPos = ui.getCursorScreenPos()
                local boxSize = vec2(winSize.x - 60, 250)
                local aspect = trackMapInfo.width / math.max(1, trackMapInfo.height)
                local drawH = boxSize.y * mapZoom
                local drawW = drawH * aspect
                local drawPos = vec2(
                    boxPos.x + (boxSize.x - drawW) * 0.5 + mapOffset.x,
                    boxPos.y + (boxSize.y - drawH) * 0.5 + mapOffset.y
                )
                local drawSize = vec2(drawW, drawH)

                ui.pushClipRect(boxPos, boxPos + boxSize)
                ui.drawImage(trackMapImage, drawPos, drawPos + drawSize, rgbm(1, 1, 1, 0.92))

                local car = ac.getCar(0)
                if car then
                    local pMap = worldToMap(car.position, drawPos, drawSize)
                    ui.drawCircleFilled(pMap, 5, rgbm(0.2, 0.95, 0.4, 1))
                end
                if targetWorldPos then
                    local tMap = worldToMap(targetWorldPos, drawPos, drawSize)
                    ui.drawCircleFilled(tMap, 6, rgbm(0.22, 0.54, 0.94, 1))
                    ui.drawCircle(tMap, 10, rgbm(1, 1, 1, 0.95), 14, 1.5)
                end
                ui.popClipRect()

                ui.invisibleButton('mapHitArea', boxSize)
                if ui.itemHovered() then
                    local wheel = ui.mouseWheel()
                    if wheel ~= 0 then
                        mapZoom = math.max(0.5, math.min(4.0, mapZoom + wheel * 0.15))
                    end
                    if ui.mouseClicked(ui.MouseButton.Left) then
                        targetWorldPos = mapToWorld(ui.mousePos(), drawPos, drawSize)
                        notify('Мітку встановлено')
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
                ui.textColored('Карта для траси не знайдена (немає map.ini / map.png).', rgbm(0.95, 0.55, 0.45, 1))
            end
        end
        ui.endChild()

        ui.spacing()
        if ui.button('Телепортуватися сюди', vec2(winSize.x - 36, 36)) then
            if targetWorldPos then
                teleportTo(targetWorldPos)
                menuOpen = false
            else
                notify('Спочатку клікни по карті, щоб обрати точку')
            end
        end

        if statusMsg ~= '' then
            ui.textColored(statusMsg, rgbm(0.45, 0.82, 1.0, 1))
        end

        ui.endTransparentWindow()
    end)

    if not ok then
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu.lua UI error: ' .. tostring(err)) end)
    end
end
