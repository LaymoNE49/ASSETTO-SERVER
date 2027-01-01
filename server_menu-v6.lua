-- server_menu-v6.lua
-- Серверне меню для CSP / AssettoServer (Glassmorphism)
-- Відкриття / закриття: клавіша M

local menuOpen = false
local activeTab = 'players' -- 'players' або 'map'
local toggleKey = ui.KeyIndex.M
local mWasDown = false

local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local statusText = 'M — відкрити / закрити меню'
local statusTimer = 0

local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil
local mapLoadTried = false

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

local function notify(msg)
    statusText = tostring(msg or '')
    statusTimer = 4.0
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
        notify('Колір авто застосовано (локально)')
    else
        notify('Мод авто не підтримує зміну кольору')
    end
end

local function applyLocalTime(h)
    selectedTimeHours = math.max(0, math.min(23.99, tonumber(h) or 14))
    local ok = pcall(function()
        local sim = ac.getSim()
        if ac.setWeatherTimeOffset and sim then
            ac.setWeatherTimeOffset((selectedTimeHours * 3600) - (sim.timeHours * 3600))
        end
    end)
    if ok then
        notify(string.format('Час: %02d:%02d', math.floor(selectedTimeHours), math.floor((selectedTimeHours % 1) * 60)))
    else
        notify('Сервер блокує зміну часу')
    end
end

local function resetLocalTime()
    pcall(function()
        if ac.setWeatherTimeOffset then ac.setWeatherTimeOffset(0) end
    end)
    notify('Час синхронізовано з сервером')
end

local function teleportTo(pos, look)
    if not pos then return end
    local ok = false
    pcall(function()
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, vec3(pos.x, pos.y + 1.5, pos.z), -(look or vec3(0, 0, 1)))
            ok = true
        end
    end)
    if not ok then
        pcall(function()
            if ac.teleportCarTo then
                ac.teleportCarTo(0, vec3(pos.x, pos.y + 1.5, pos.z), look or vec3(0, 0, 1))
                ok = true
            end
        end)
    end
    if ok then
        notify('Телепорт виконано')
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
        local paths = {}
        if layout and layout ~= '' then table.insert(paths, base .. '/' .. layout) end
        table.insert(paths, base)
        for _, p in ipairs(paths) do
            local ini = ac.INIConfig.load(p .. '/data/map.ini')
            if ini then
                trackMapInfo = {
                    width = tonumber(ini:get('PARAMETERS', 'WIDTH', 1000)) or 1000,
                    height = tonumber(ini:get('PARAMETERS', 'HEIGHT', 1000)) or 1000,
                    xOffset = tonumber(ini:get('PARAMETERS', 'X_OFFSET', 0)) or 0,
                    zOffset = tonumber(ini:get('PARAMETERS', 'Z_OFFSET', 0)) or 0,
                }
                trackMapImage = p .. '/map.png'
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
            if hit and hit ~= -1 then wy = (wy + 200) - hit end
        end
    end)
    return vec3(wx, wy, wz)
end

local function toggleMenu()
    menuOpen = not menuOpen
    if menuOpen then initTrackMap() end
end

local function isKeyPressedSafe()
    local pressed = false
    pcall(function()
        if ui.keyboardButtonDown then
            local down = ui.keyboardButtonDown(toggleKey)
            if down and not mWasDown then pressed = true end
            mWasDown = down
        end
    end)
    if not pressed then
        pcall(function()
            if ui.keyboardButtonPressed and ui.keyboardButtonPressed(toggleKey) then
                pressed = true
            end
        end)
    end
    return pressed
end

function script.update(dt)
    if statusTimer > 0 then
        statusTimer = math.max(0, statusTimer - (dt or 0.016))
        if statusTimer == 0 then
            statusText = 'M — відкрити / закрити меню'
        end
    end
    if isKeyPressedSafe() then
        toggleMenu()
    end
end

local function drawGlassFrame(pos, size, alpha)
    pcall(function()
        ui.drawRectFilled(pos, pos + size, rgbm(0.06, 0.07, 0.10, alpha or 0.80), 14)
        ui.drawRect(pos, pos + size, rgbm(1, 1, 1, 0.25), 14, 0, 1.5)
    end)
end

function script.drawUI()
    local sim = ac.getSim()
    if not sim then return end
    local sw = sim.windowWidth or 1920
    local sh = sim.windowHeight or 1080

    -- Резервний перемикач M на випадок, якщо update не ловить клавішу
    if isKeyPressedSafe() then
        toggleMenu()
    end

    -- Верхня рамка-підказка (M)
    local pillW, pillH = 380, 34
    local pillPos = vec2((sw - pillW) * 0.5, 16)
    drawGlassFrame(pillPos, vec2(pillW, pillH), 0.72)
    pcall(function()
        ui.beginTransparentWindow('mHint', pillPos, vec2(pillW, pillH))
        ui.setCursor(vec2(18, 8))
        ui.text('M — відкрити / закрити меню')
        ui.endTransparentWindow()
    end)

    if not menuOpen then return end

    local winW, winH = 620, 520
    local winPos = vec2((sw - winW) * 0.5, (sh - winH) * 0.5 + 10)
    local winSize = vec2(winW, winH)

    drawGlassFrame(winPos, winSize, 0.86)
    local ok, err = pcall(function()
        ui.beginTransparentWindow('serverMenuV6', winPos, winSize)

        ui.setCursor(vec2(18, 14))
        ui.text('МЕНЮ ГРАВЦЯ  [M]')
        ui.sameLine(winW - 150)
        if ui.button('Закрити [M]', vec2(125, 26)) then menuOpen = false end

        ui.separator()

        -- Колір авто
        ui.setCursorX(18)
        ui.text('КОЛІР АВТОМОБІЛЯ')
        ui.setCursorX(18)
        for i, p in ipairs(presetColors) do
            if i > 1 then ui.sameLine(0, 6) end
            ui.pushStyleColor(ui.StyleColor.Button, p.col)
            if ui.button('##c' .. i, vec2(26, 24)) then
                hexInput = p.hex
                applyCarColor(p.col)
            end
            ui.popStyleColor(1)
        end

        ui.setCursorX(18)
        ui.setNextItemWidth(105)
        local newHex, hexCh = ui.inputText('##hex', hexInput)
        if hexCh then hexInput = newHex end
        ui.sameLine(0, 8)
        if ui.button('Застосувати', vec2(115, 24)) then
            local c = hexToRgbm(hexInput)
            if c then applyCarColor(c) else notify('Формат: #RRGGBB') end
        end
        ui.sameLine(0, 8)
        if ui.button('Скинути колір', vec2(115, 24)) then
            applyCarColor(rgbm(1, 1, 1, 1))
        end

        ui.separator()

        -- Час локально
        ui.setCursorX(18)
        ui.text(string.format('ЧАС (ЛОКАЛЬНО): %02d:%02d', math.floor(selectedTimeHours), math.floor((selectedTimeHours % 1) * 60)))
        ui.setCursorX(18)
        ui.setNextItemWidth(250)
        local newT, tCh = ui.slider('##t', selectedTimeHours, 0, 23.99, '')
        if tCh then applyLocalTime(newT) end
        ui.sameLine(0, 8)
        if ui.button('День', vec2(54, 24)) then applyLocalTime(13.0) end
        ui.sameLine(0, 4)
        if ui.button('Захід', vec2(58, 24)) then applyLocalTime(19.5) end
        ui.sameLine(0, 4)
        if ui.button('Ніч', vec2(48, 24)) then applyLocalTime(23.5) end
        ui.sameLine(0, 4)
        if ui.button('Сервер', vec2(66, 24)) then resetLocalTime() end

        ui.separator()

        -- Телепорт
        ui.setCursorX(18)
        if ui.button('До гравців', vec2(115, 26)) then activeTab = 'players' end
        ui.sameLine(0, 8)
        if ui.button('Карта траси', vec2(115, 26)) then activeTab = 'map'; initTrackMap() end
        ui.sameLine(0, 60)
        if ui.button('Зум -', vec2(60, 26)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Зум +', vec2(60, 26)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Центр', vec2(64, 26)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

        ui.setCursorX(18)
        ui.beginChild('tpBox', vec2(winW - 36, 175), true)
        if activeTab == 'players' then
            local found = 0
            for i = 1, (sim.carsCount or 1) - 1 do
                local other = ac.getCar(i)
                if other and other.isConnected then
                    found = found + 1
                    ui.text(ac.getDriverName(i))
                    ui.sameLine(winW - 180)
                    if ui.button('Телепорт##' .. i, vec2(110, 22)) then
                        teleportTo(other.position, other.look)
                    end
                end
            end
            if found == 0 then ui.text('Немає інших гравців на сервері.') end
        else
            if trackMapImage and trackMapInfo then
                local boxPos = ui.getCursorScreenPos()
                local boxSize = vec2(winW - 60, 155)
                local aspect = trackMapInfo.width / math.max(1, trackMapInfo.height)
                local drawH = boxSize.y * mapZoom
                local drawW = drawH * aspect
                local drawPos = vec2(boxPos.x + (boxSize.x - drawW) * 0.5 + mapOffset.x, boxPos.y + (boxSize.y - drawH) * 0.5 + mapOffset.y)
                ui.drawImage(trackMapImage, drawPos, drawPos + vec2(drawW, drawH), rgbm(1, 1, 1, 0.92))
                local car = ac.getCar(0)
                if car then ui.drawCircleFilled(worldToMap(car.position, drawPos, vec2(drawW, drawH)), 5, rgbm(0.2, 0.95, 0.4, 1)) end
                if targetWorldPos then
                    local tm = worldToMap(targetWorldPos, drawPos, vec2(drawW, drawH))
                    ui.drawCircleFilled(tm, 6, rgbm(0.22, 0.54, 0.94, 1))
                end
                ui.invisibleButton('mapArea', boxSize)
                if ui.itemHovered() then
                    if ui.mouseClicked(ui.MouseButton.Left) then
                        targetWorldPos = mapToWorld(ui.mousePos(), drawPos, vec2(drawW, drawH))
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
                ui.text('Карта траси не знайдена (map.ini / map.png).')
            end
        end
        ui.endChild()

        ui.setCursorX(18)
        if ui.button('Телепортуватися сюди', vec2(winW - 36, 34)) then
            if targetWorldPos then teleportTo(targetWorldPos); menuOpen = false
            else notify('Спочатку натисніть на карті') end
        end

        ui.setCursorX(18)
        ui.text(statusText)
        ui.endTransparentWindow()
    end)

    if not ok then
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu-v6 error: ' .. tostring(err)) end)
    end
end
