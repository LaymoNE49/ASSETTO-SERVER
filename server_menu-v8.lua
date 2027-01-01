-- server_menu-v8.lua
-- Серверне меню для CSP / AssettoServer (Glassmorphism, надійний UI, M toggle)
-- Версія v8: виправлено рендер карток, контраст, інтерактивність та безпечні виклики CSP

local menuOpen = false
local activeTab = 'players' -- 'players' або 'map'
local toggleKey = ui.KeyIndex.M
local mWasDown = false

local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local statusText = 'Готово • M — відкрити / закрити меню'
local statusTimer = 0
local lastErrorText = ''

-- Карта траси
local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil
local mapLoadTried = false

local presetColors = {
    {name = 'Білий',       hex = '#FFFFFF', r = 1.00, g = 1.00, b = 1.00},
    {name = 'Сірий',       hex = '#9AA0A6', r = 0.60, g = 0.63, b = 0.65},
    {name = 'Чорний',      hex = '#181A1F', r = 0.09, g = 0.10, b = 0.12},
    {name = 'Червоний',    hex = '#EF4444', r = 0.94, g = 0.27, b = 0.27},
    {name = 'Помаранчевий',hex = '#F97316', r = 0.98, g = 0.45, b = 0.09},
    {name = 'Жовтий',      hex = '#FACC15', r = 0.98, g = 0.80, b = 0.08},
    {name = 'Зелений',     hex = '#22C55E', r = 0.13, g = 0.77, b = 0.37},
    {name = 'Блакитний',   hex = '#06B6D4', r = 0.02, g = 0.71, b = 0.83},
    {name = 'Синій',       hex = '#3B82F6', r = 0.23, g = 0.51, b = 0.96},
    {name = 'Фіолетовий',  hex = '#A855F7', r = 0.66, g = 0.33, b = 0.97},
}

local function notify(msg)
    statusText = tostring(msg or '')
    statusTimer = 4.5
    pcall(function() ac.toast(statusText) end)
end

local function hexToRgb(hex)
    hex = tostring(hex or ''):gsub('#', ''):gsub('%s+', '')
    if #hex ~= 6 then return nil end
    local r = tonumber(hex:sub(1, 2), 16)
    local g = tonumber(hex:sub(3, 4), 16)
    local b = tonumber(hex:sub(5, 6), 16)
    if not (r and g and b) then return nil end
    return r / 255, g / 255, b / 255
end

local function applyCarColor(r, g, b)
    local applied = false
    local method = ''

    pcall(function()
        if ac.setCarPaintColor then
            ac.setCarPaintColor(0, rgbm(r, g, b, 1))
            applied = true
            method = 'ac.setCarPaintColor'
        end
    end)

    if not applied then
        pcall(function()
            local car = ac.getCar(0)
            if car and car.setPaintColor then
                car:setPaintColor(rgbm(r, g, b, 1))
                applied = true
                method = 'car:setPaintColor'
            end
        end)
    end

    pcall(function()
        local root = ac.findNodes('carRoot:0')
        if root then
            local meshes = root:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body, material:CAR_PAINT, material:EXT_Body }')
            if meshes then
                meshes:setMaterialProperty('ksDiffuse', rgb(r, g, b))
                meshes:setMaterialProperty('ksAmbient', rgb(r * 0.35, g * 0.35, b * 0.35))
                applied = true
                method = method ~= '' and (method .. '+mat') or 'mat'
            end
        end
    end)

    if applied then
        notify('Колір застосовано (' .. method .. ')')
    else
        notify('Цей мод авто блокує зміну кольору')
    end
end

local function resetCarColor()
    hexInput = '#FFFFFF'
    applyCarColor(1, 1, 1)
    notify('Колір скинуто до базового')
end

local function applyLocalTime(hours)
    local h = math.max(0, math.min(23.99, tonumber(hours) or 14))
    selectedTimeHours = h
    local ok = false

    pcall(function()
        local sim = ac.getSim()
        if sim and ac.setWeatherTimeOffset then
            local targetSec = h * 3600
            local currentSec = (sim.timeHours or 0) * 3600
            ac.setWeatherTimeOffset(targetSec - currentSec)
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
    if ok then
        notify(string.format('Локальний час: %02d:%02d', hh, mm))
    else
        notify('Сервер заблокував зміну часу')
    end
end

local function resetLocalTime()
    local ok = pcall(function()
        if ac.setWeatherTimeOffset then ac.setWeatherTimeOffset(0) end
    end)
    notify(ok and 'Час синхронізовано з сервером' or 'Не вдалося скинути час')
end

local function teleportTo(worldPos, lookDir)
    if not worldPos then
        notify('Немає координат для телепорту')
        return
    end
    local dir = lookDir or vec3(0, 0, 1)
    local pos = vec3(worldPos.x, worldPos.y + 1.2, worldPos.z)
    local ok = false

    pcall(function()
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, pos, dir)
            ok = true
        end
    end)

    if not ok then
        pcall(function()
            if ac.setCarPosition then
                ac.setCarPosition(0, pos, dir)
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
        local contentTracks = ac.getFolder(ac.FolderID.ContentTracks)
        local base = contentTracks .. '/' .. tostring(trackId or '')
        local candidates = {}
        if layout and layout ~= '' then
            table.insert(candidates, base .. '/' .. layout)
        end
        table.insert(candidates, base)

        for _, dirPath in ipairs(candidates) do
            local iniPath = dirPath .. '/data/map.ini'
            local pngPath = dirPath .. '/map.png'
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
            local hit = physics.raycastTrack(vec3(wx, wy + 250, wz), vec3(0, -1, 0), 600)
            if hit and hit > 0 then
                wy = (wy + 250) - hit
            end
        end
    end)
    return vec3(wx, wy, wz)
end

local function toggleMenu()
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

local function checkToggleKey()
    local pressed = false
    pcall(function()
        if ui.keyboardButtonDown then
            local down = ui.keyboardButtonDown(toggleKey)
            if down and not mWasDown then pressed = true end
            mWasDown = down
        elseif ui.keyboardButtonPressed then
            pressed = ui.keyboardButtonPressed(toggleKey)
        end
    end)
    return pressed
end

function script.update(dt)
    if statusTimer > 0 then
        statusTimer = math.max(0, statusTimer - (dt or 0.016))
        if statusTimer == 0 then
            statusText = 'Готово • M — відкрити / закрити меню'
        end
    end
    if checkToggleKey() then
        toggleMenu()
    end
end

-- Малює скляну рамку лише для фону/межі без перекриття тексту
local function drawGlassFrame(p0, p1, fillAlpha, borderAlpha)
    pcall(function()
        ui.drawRectFilled(p0, p1, rgbm(0.06, 0.07, 0.10, fillAlpha or 0.78), 14)
        ui.drawRect(p0, p1, rgbm(1, 1, 1, borderAlpha or 0.24), 14, 0, 1.2)
    end)
end

function script.drawUI()
    local sim = ac.getSim()
    if not sim then return end
    local sw = sim.windowWidth or 1920
    local sh = sim.windowHeight or 1080

    if checkToggleKey() then
        toggleMenu()
    end

    -- 1. Верхня скляна плашка-підказка
    local pillW, pillH = 380, 34
    local pillPos = vec2((sw - pillW) * 0.5, 16)
    pcall(function()
        ui.beginTransparentWindow('mHintV8', pillPos, vec2(pillW, pillH))
        local wp = ui.getWindowPos()
        drawGlassFrame(wp, wp + vec2(pillW, pillH), 0.76, 0.25)
        ui.setCursor(vec2(22, 8))
        ui.textColored('M — відкрити / закрити меню', rgbm(0.96, 0.97, 0.99, 1))
        ui.endTransparentWindow()
    end)

    if not menuOpen then return end

    -- 2. Головне вікно
    local winW, winH = 660, 560
    local winPos = vec2((sw - winW) * 0.5, (sh - winH) * 0.5 + 12)
    local winSize = vec2(winW, winH)

    local ok, err = pcall(function()
        ui.setNextWindowPos(winPos, ui.Cond.FirstUseEver)
        ui.setNextWindowSize(winSize, ui.Cond.FirstUseEver)
        ui.beginTransparentWindow('serverMenuV8', winPos, winSize)

        local wp = ui.getWindowPos()
        local ws = ui.getWindowSize()
        drawGlassFrame(wp, wp + ws, 0.86, 0.28)

        -- Стилі кнопок і полів
        ui.pushStyleColor(ui.StyleColor.Text, rgbm(0.96, 0.97, 0.99, 1))
        ui.pushStyleColor(ui.StyleColor.Button, rgbm(0.18, 0.21, 0.28, 0.95))
        ui.pushStyleColor(ui.StyleColor.ButtonHovered, rgbm(0.28, 0.34, 0.46, 1))
        ui.pushStyleColor(ui.StyleColor.ButtonActive, rgbm(0.23, 0.51, 0.96, 1))
        ui.pushStyleColor(ui.StyleColor.FrameBg, rgbm(0.12, 0.14, 0.19, 0.95))
        ui.pushStyleColor(ui.StyleColor.SliderGrab, rgbm(0.23, 0.51, 0.96, 1))
        ui.pushStyleColor(ui.StyleColor.SliderGrabActive, rgbm(0.38, 0.65, 1.0, 1))

        -- Шапка
        ui.setCursor(vec2(20, 16))
        ui.textColored('МЕНЮ ГРАВЦЯ', rgbm(1, 1, 1, 1))
        ui.sameLine(ws.x - 155)
        if ui.button('Закрити [M]', vec2(135, 28)) then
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
            ui.pushStyleColor(ui.StyleColor.Button, rgbm(p.r, p.g, p.b, 1))
            ui.pushStyleColor(ui.StyleColor.ButtonHovered, rgbm(p.r, p.g, p.b, 1))
            ui.pushStyleColor(ui.StyleColor.ButtonActive, rgbm(p.r, p.g, p.b, 1))
            if ui.button('##col_' .. i, vec2(30, 28)) then
                hexInput = p.hex
                applyCarColor(p.r, p.g, p.b)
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
            local r, g, b = hexToRgb(hexInput)
            if r then applyCarColor(r, g, b) else notify('Формат: #RRGGBB') end
        end
        ui.sameLine(0, 8)
        if ui.button('Скинути колір', vec2(125, 28)) then
            resetCarColor()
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

        -- 3. Телепорт
        ui.setCursorX(20)
        ui.textColored('ТЕЛЕПОРТ', rgbm(0.82, 0.86, 0.93, 1))
        ui.setCursorX(20)
        if ui.button('До гравців', vec2(125, 28)) then activeTab = 'players' end
        ui.sameLine(0, 8)
        if ui.button('Карта траси', vec2(125, 28)) then activeTab = 'map'; initTrackMap() end
        ui.sameLine(0, 72)
        if ui.button('Зум -', vec2(64, 28)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
        ui.sameLine(0, 6)
        if ui.button('Зум +', vec2(64, 28)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
        ui.sameLine(0, 6)
        if ui.button('Центр', vec2(70, 28)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

        ui.spacing()
        ui.setCursorX(20)
        ui.beginChild('tpBoxV8', vec2(ws.x - 40, 175), true)
        if activeTab == 'players' then
            local found = 0
            local count = sim.carsCount or 0
            for i = 1, count - 1 do
                local other = ac.getCar(i)
                if other and other.isConnected then
                    found = found + 1
                    local name = ac.getDriverName(i) or ('Car #' .. i)
                    ui.text(name)
                    ui.sameLine(ws.x - 210)
                    if ui.button('Телепорт##' .. i, vec2(120, 24)) then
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
                local boxSize = vec2(ws.x - 68, 152)
                local aspect = trackMapInfo.width / math.max(1, trackMapInfo.height)
                local drawH = boxSize.y * mapZoom
                local drawW = drawH * aspect
                local drawPos = vec2(
                    boxPos.x + (boxSize.x - drawW) * 0.5 + mapOffset.x,
                    boxPos.y + (boxSize.y - drawH) * 0.5 + mapOffset.y
                )
                ui.drawImage(trackMapImage, drawPos, drawPos + vec2(drawW, drawH), rgbm(1, 1, 1, 0.95))

                local car = ac.getCar(0)
                if car then
                    ui.drawCircleFilled(worldToMap(car.position, drawPos, vec2(drawW, drawH)), 5, rgbm(0.13, 0.95, 0.37, 1))
                end
                if targetWorldPos then
                    local tm = worldToMap(targetWorldPos, drawPos, vec2(drawW, drawH))
                    ui.drawCircleFilled(tm, 6, rgbm(0.23, 0.51, 0.96, 1))
                    ui.drawCircle(tm, 10, rgbm(1, 1, 1, 0.95), 14, 1.5)
                end

                ui.invisibleButton('mapAreaV8', boxSize)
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

        ui.spacing()
        ui.setCursorX(20)
        ui.pushStyleColor(ui.StyleColor.Button, rgbm(0.23, 0.51, 0.96, 1))
        ui.pushStyleColor(ui.StyleColor.ButtonHovered, rgbm(0.32, 0.60, 1.0, 1))
        ui.pushStyleColor(ui.StyleColor.ButtonActive, rgbm(0.16, 0.40, 0.80, 1))
        if ui.button('Телепортуватися сюди', vec2(ws.x - 40, 34)) then
            if targetWorldPos then
                teleportTo(targetWorldPos)
                menuOpen = false
            else
                notify('Спочатку натисніть на карті, щоб обрати точку')
            end
        end
        ui.popStyleColor(3)

        ui.spacing()
        ui.setCursorX(20)
        ui.textColored(statusText, rgbm(0.75, 0.85, 0.98, 1))
        if lastErrorText ~= '' then
            ui.setCursorX(20)
            ui.textColored('ERR: ' .. lastErrorText, rgbm(1.0, 0.45, 0.45, 1))
        end

        ui.popStyleColor(7)
        ui.endTransparentWindow()
    end)

    if not ok then
        lastErrorText = tostring(err)
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu-v8 error: ' .. lastErrorText) end)
    end
end
