-- server_menu-v11.lua
-- Серверне меню для CSP / AssettoServer
-- Відкриття / закриття: M (також Insert / F6)

local menuOpen = false
local toggleKey = ui.KeyIndex.M
local prevM, prevIns, prevF6 = false, false, false

local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local statusText = 'Готово • M — меню'
local statusTimer = 0
local lastError = ''

-- Карта та телепорт
local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil
local mapLoadTried = false
local mapDebug = ''

local presetColors = {
    {hex = '#FFFFFF', col = rgbm(1.00, 1.00, 1.00, 1)},
    {hex = '#9AA0A6', col = rgbm(0.60, 0.63, 0.65, 1)},
    {hex = '#181A1F', col = rgbm(0.09, 0.10, 0.12, 1)},
    {hex = '#EF4444', col = rgbm(0.94, 0.27, 0.27, 1)},
    {hex = '#F97316', col = rgbm(0.98, 0.45, 0.09, 1)},
    {hex = '#FACC15', col = rgbm(0.98, 0.80, 0.08, 1)},
    {hex = '#22C55E', col = rgbm(0.13, 0.77, 0.37, 1)},
    {hex = '#06B6D4', col = rgbm(0.02, 0.71, 0.83, 1)},
    {hex = '#3B82F6', col = rgbm(0.23, 0.51, 0.96, 1)},
    {hex = '#A855F7', col = rgbm(0.66, 0.33, 0.97, 1)},
}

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

local function applyCarColor(col)
    if not col then return end
    local methods = {}

    pcall(function()
        if ac.setCarPaintColor then
            ac.setCarPaintColor(0, col)
            table.insert(methods, 'setCarPaintColor')
        end
    end)

    pcall(function()
        local car = ac.getCar(0)
        if car and car.setPaintColor then
            car:setPaintColor(col)
            table.insert(methods, 'car:setPaintColor')
        end
    end)

    pcall(function()
        local root = ac.findNodes('carRoot:0')
        if root then
            local meshes = root:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body, material:CAR_PAINT, material:EXT_Body }')
            if meshes then
                meshes:setMaterialProperty('ksDiffuse', rgb(col.r, col.g, col.b))
                meshes:setMaterialProperty('ksAmbient', rgb(col.r * 0.35, col.g * 0.35, col.b * 0.35))
                table.insert(methods, 'matDiffuse')
            end
        end
    end)

    if #methods > 0 then
        notify('Колір: ' .. table.concat(methods, '+'))
    else
        notify('Колір заблоковано модом/сервером')
    end
end

local function applyLocalTime(hours)
    local h = math.max(0, math.min(23.99, tonumber(hours) or 14))
    selectedTimeHours = h
    local ok = false

    pcall(function()
        local sim = ac.getSim()
        if sim and ac.setWeatherTimeOffset then
            ac.setWeatherTimeOffset((h * 3600) - ((sim.timeHours or 0) * 3600))
            ok = true
        end
    end)

    if not ok then
        pcall(function()
            if ac.setSystemTimeOffset then
                ac.setSystemTimeOffset((h - 12) * 3600)
                ok = true
            end
        end)
    end

    local hh = math.floor(h) % 24
    local mm = math.floor((h - math.floor(h)) * 60)
    notify(ok and string.format('Час (локально): %02d:%02d', hh, mm) or 'Сервер блокує зміну часу')
end

local function resetLocalTime()
    local ok = pcall(function()
        if ac.setWeatherTimeOffset then ac.setWeatherTimeOffset(0) end
    end)
    notify(ok and 'Час синхронізовано з сервером' or 'Не вдалося скинути час')
end

local function teleportTo(worldPos, lookDir)
    if not worldPos then
        notify('Спочатку вибери точку на карті')
        return
    end
    local dir = lookDir or vec3(0, 0, 1)
    local safePos = vec3(worldPos.x, worldPos.y + 1.2, worldPos.z)
    local ok = false

    pcall(function()
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, safePos, dir)
            ok = true
        end
    end)

    if not ok then
        pcall(function()
            if ac.setCarPosition then
                ac.setCarPosition(0, safePos, dir)
                ok = true
            end
        end)
    end

    notify(ok and 'Телепорт виконано!' or 'Телепорт заблоковано сервером')
end

local function fileExists(path)
    local exists = false
    pcall(function()
        if io and io.fileExists then
            exists = io.fileExists(path)
        end
    end)
    return exists
end

local function initTrackMap()
    if mapLoadTried then return end
    mapLoadTried = true

    pcall(function()
        local trackId = tostring(ac.getTrackID() or '')
        local layout = tostring(ac.getTrackLayout() or '')
        local base = ac.getFolder(ac.FolderID.ContentTracks) .. '/' .. trackId

        local dirs = {}
        if layout ~= '' then
            table.insert(dirs, base .. '/' .. layout)
        end
        table.insert(dirs, base)

        for _, dir in ipairs(dirs) do
            local iniPath = dir .. '/data/map.ini'
            local pngPath = dir .. '/map.png'
            local ini = ac.INIConfig.load(iniPath)
            if ini then
                local w = tonumber(ini:get('PARAMETERS', 'WIDTH', 0)) or 0
                local h = tonumber(ini:get('PARAMETERS', 'HEIGHT', 0)) or 0
                if w <= 0 then w = 1000 end
                if h <= 0 then h = 1000 end
                trackMapInfo = {
                    width = w,
                    height = h,
                    xOffset = tonumber(ini:get('PARAMETERS', 'X_OFFSET', 0)) or 0,
                    zOffset = tonumber(ini:get('PARAMETERS', 'Z_OFFSET', 0)) or 0,
                }
                if fileExists(pngPath) then
                    trackMapImage = pngPath
                    mapDebug = 'map.png знайдено'
                else
                    trackMapImage = nil
                    mapDebug = 'є map.ini, але немає map.png (режим сітки)'
                end
                return
            end
        end

        -- Запасний варіант без map.ini (вільний телепорт по координатах авто)
        trackMapInfo = { width = 2000, height = 2000, xOffset = 1000, zOffset = 1000 }
        mapDebug = 'map.ini не знайдено — вільна сітка телепорту'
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
            local hit = physics.raycastTrack(vec3(wx, wy + 250, wz), vec3(0, -1, 0), 600)
            if hit and hit > 0 then
                wy = (wy + 250) - hit
            end
        end
    end)

    return vec3(wx, wy, wz)
end

local function edgeKey(keyIndex, prevState)
    local down = false
    pcall(function()
        if keyIndex and ui.keyboardButtonDown then
            down = ui.keyboardButtonDown(keyIndex)
        end
    end)
    return down and not prevState, down
end

local function pollKeys()
    local ki = ui.KeyIndex or {}
    local pM, dM = edgeKey(toggleKey, prevM); prevM = dM
    local pI, dI = edgeKey(ki.Insert, prevIns); prevIns = dI
    local pF, dF = edgeKey(ki.F6, prevF6); prevF6 = dF
    if pM or pI or pF then
        menuOpen = not menuOpen
        if menuOpen then
            initTrackMap()
            pcall(function()
                if ac.setSystemMouseCursorVisible then
                    ac.setSystemMouseCursorVisible(true)
                end
            end)
        end
    end
end

function script.update(dt)
    if statusTimer > 0 then
        statusTimer = math.max(0, statusTimer - (dt or 0.016))
        if statusTimer == 0 then statusText = 'Готово • M — меню' end
    end
    pollKeys()
end

local function drawGlassCard(p0, p1, fillAlpha, borderAlpha)
    pcall(function()
        ui.drawRectFilled(p0, p1, rgbm(0.05, 0.06, 0.09, fillAlpha or 0.85), 12)
        ui.drawRect(p0, p1, rgbm(1, 1, 1, borderAlpha or 0.22), 12, 0, 1.2)
    end)
end

function script.drawUI()
    pollKeys()

    local sim = ac.getSim()
    if not sim then return end
    local sw = sim.windowWidth or 1920
    local sh = sim.windowHeight or 1080

    -- Верхня плашка
    pcall(function()
        local pillW, pillH = 340, 32
        local pillPos = vec2((sw - pillW) * 0.5, 14)
        ui.beginTransparentWindow('menuHintV11', pillPos, vec2(pillW, pillH))
        local wp = ui.getWindowPos()
        drawGlassCard(wp, wp + vec2(pillW, pillH), 0.80, 0.24)
        ui.setCursor(vec2(18, 7))
        ui.textColored('M — відкрити / закрити меню', rgbm(0.96, 0.97, 0.99, 1))
        ui.endTransparentWindow()
    end)

    if not menuOpen then return end

    local winW, winH = 660, 560
    local winPos = vec2((sw - winW) * 0.5, (sh - winH) * 0.5 + 10)

    local ok, err = pcall(function()
        ui.setNextWindowPos(winPos, ui.Cond.FirstUseEver)
        ui.setNextWindowSize(vec2(winW, winH), ui.Cond.FirstUseEver)
        ui.beginTransparentWindow('serverMenuV11', winPos, vec2(winW, winH))

        local wp = ui.getWindowPos()
        local ws = ui.getWindowSize()
        drawGlassCard(wp, wp + ws, 0.88, 0.28)

        -- Шапка
        ui.setCursor(vec2(20, 16))
        ui.textColored('МЕНЮ ГРАВЦЯ (v11)', rgbm(1, 1, 1, 1))
        ui.sameLine(ws.x - 145)
        if ui.button('Закрити [M]', vec2(125, 28)) then
            menuOpen = false
        end

        ui.spacing()
        ui.separator()
        ui.spacing()

        -- 1. Колір авто
        ui.setCursorX(20)
        ui.textColored('КОЛІР АВТОМОБІЛЯ', rgbm(0.82, 0.86, 0.93, 1))
        ui.setCursorX(20)
        for i, p in ipairs(presetColors) do
            if i > 1 then ui.sameLine(0, 8) end
            ui.pushStyleColor(ui.StyleColor.Button, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonHovered, p.col)
            ui.pushStyleColor(ui.StyleColor.ButtonActive, p.col)
            if ui.button('##col_' .. i, vec2(30, 28)) then
                hexInput = p.hex
                applyCarColor(p.col)
            end
            ui.popStyleColor(3)
        end

        ui.spacing()
        ui.setCursorX(20)
        ui.setNextItemWidth(120)
        local newHex, hexCh = ui.inputText('##hex', hexInput)
        if hexCh then hexInput = newHex end
        ui.sameLine(0, 10)
        if ui.button('Застосувати', vec2(125, 28)) then
            local c = hexToRgbm(hexInput)
            if c then applyCarColor(c) else notify('Формат: #RRGGBB') end
        end
        ui.sameLine(0, 8)
        if ui.button('Скинути', vec2(105, 28)) then
            applyCarColor(rgbm(1, 1, 1, 1))
        end

        ui.spacing()
        ui.separator()
        ui.spacing()

        -- 2. Локальний час
        local hh = math.floor(selectedTimeHours) % 24
        local mm = math.floor((selectedTimeHours % 1) * 60)
        ui.setCursorX(20)
        ui.textColored(string.format('ЧАС (ЛОКАЛЬНО): %02d:%02d', hh, mm), rgbm(0.82, 0.86, 0.93, 1))

        ui.setCursorX(20)
        ui.setNextItemWidth(250)
        local newT, tCh = ui.slider('##time', selectedTimeHours, 0, 23.99, '')
        if tCh then applyLocalTime(newT) end
        ui.sameLine(0, 10)
        if ui.button('День', vec2(62, 26)) then applyLocalTime(13.0) end
        ui.sameLine(0, 6)
        if ui.button('Захід', vec2(66, 26)) then applyLocalTime(19.5) end
        ui.sameLine(0, 6)
        if ui.button('Ніч', vec2(56, 26)) then applyLocalTime(23.5) end
        ui.sameLine(0, 6)
        if ui.button('Сервер', vec2(74, 26)) then resetLocalTime() end

        ui.spacing()
        ui.separator()
        ui.spacing()

        -- 3. Телепорт по карті (у будь-яку точку)
        ui.setCursorX(20)
        ui.textColored('ТЕЛЕПОРТ ПО КАРТІ', rgbm(0.82, 0.86, 0.93, 1))
        ui.sameLine(0, 14)
        if ui.button('Зум -', vec2(64, 26)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
        ui.sameLine(0, 6)
        if ui.button('Зум +', vec2(64, 26)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
        ui.sameLine(0, 6)
        if ui.button('Центр', vec2(70, 26)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end
        ui.sameLine(0, 10)
        if ui.button('До мого авто', vec2(115, 26)) then
            local car = ac.getCar(0)
            if car then
                targetWorldPos = car.position
                notify('Мітку поставлено на твоє авто')
            end
        end

        ui.spacing()
        ui.setCursorX(20)
        ui.beginChild('mapBoxV11', vec2(ws.x - 40, 210), true)

        local boxPos = ui.getCursorScreenPos()
        local boxSize = vec2(ws.x - 68, 192)
        local aspect = (trackMapInfo and trackMapInfo.width or 1000) / math.max(1, (trackMapInfo and trackMapInfo.height or 1000))
        local drawH = boxSize.y * mapZoom
        local drawW = drawH * aspect
        local drawPos = vec2(
            boxPos.x + (boxSize.x - drawW) * 0.5 + mapOffset.x,
            boxPos.y + (boxSize.y - drawH) * 0.5 + mapOffset.y
        )
        local drawSize = vec2(drawW, drawH)

        ui.drawRectFilled(boxPos, boxPos + boxSize, rgbm(0.03, 0.04, 0.06, 0.92), 8)
        if trackMapImage then
            ui.drawImage(trackMapImage, drawPos, drawPos + drawSize, rgbm(1, 1, 1, 0.95))
        else
            ui.drawRect(drawPos, drawPos + drawSize, rgbm(1, 1, 1, 0.14), 6, 0, 1.0)
        end

        local car = ac.getCar(0)
        if car then
            local pMap = worldToMap(car.position, drawPos, drawSize)
            ui.drawCircleFilled(pMap, 5, rgbm(0.13, 0.95, 0.37, 1))
        end
        if targetWorldPos then
            local tMap = worldToMap(targetWorldPos, drawPos, drawSize)
            ui.drawCircleFilled(tMap, 6, rgbm(0.23, 0.51, 0.96, 1))
            ui.drawCircle(tMap, 10, rgbm(1, 1, 1, 0.95), 14, 1.5)
        end

        ui.invisibleButton('mapClickV11', boxSize)
        if ui.itemHovered() then
            local wheel = ui.mouseWheel()
            if wheel ~= 0 then
                mapZoom = math.max(0.5, math.min(4.0, mapZoom + wheel * 0.15))
            end
            if ui.mouseClicked(ui.MouseButton.Left) then
                targetWorldPos = mapToWorld(ui.mousePos(), drawPos, drawSize)
                notify('Точку обрано на карті')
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

        ui.endChild()

        ui.spacing()
        ui.setCursorX(20)
        if ui.button('Телепортуватися сюди', vec2(ws.x - 40, 36)) then
            teleportTo(targetWorldPos)
            menuOpen = false
        end

        ui.spacing()
        ui.setCursorX(20)
        ui.textColored(statusText .. (mapDebug ~= '' and (' • ' .. mapDebug) or ''), rgbm(0.75, 0.85, 0.98, 1))
        if lastError ~= '' then
            ui.setCursorX(20)
            ui.textColored('ERR: ' .. lastError, rgbm(1.0, 0.45, 0.45, 1))
        end

        ui.endTransparentWindow()
    end)

    if not ok then
        lastError = tostring(err)
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu-v11 error: ' .. lastError) end)
    end
end
