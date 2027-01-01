-- server_menu-v10.lua
-- Повністю перероблене серверне меню для CSP / AssettoServer
-- Відкриття / закриття: M, Insert або F6 (на старті відкрите для перевірки)

local menuOpen = true
local activeTab = 'players' -- 'players' або 'map'

local prevM = false
local prevIns = false
local prevF6 = false

local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local statusText = 'Готово • M / Insert / F6 — меню'
local statusTimer = 0
local lastError = ''

local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil
local mapLoadTried = false

local presetColors = {
    {name = 'Білий',    hex = '#FFFFFF', col = rgbm(1.00, 1.00, 1.00, 1)},
    {name = 'Сірий',     hex = '#9AA0A6', col = rgbm(0.60, 0.63, 0.65, 1)},
    {name = 'Чорний',    hex = '#181A1F', col = rgbm(0.09, 0.10, 0.12, 1)},
    {name = 'Червоний',  hex = '#EF4444', col = rgbm(0.94, 0.27, 0.27, 1)},
    {name = 'Помаранч',  hex = '#F97316', col = rgbm(0.98, 0.45, 0.09, 1)},
    {name = 'Жовтий',    hex = '#FACC15', col = rgbm(0.98, 0.80, 0.08, 1)},
    {name = 'Зелений',   hex = '#22C55E', col = rgbm(0.13, 0.77, 0.37, 1)},
    {name = 'Блакитний', hex = '#06B6D4', col = rgbm(0.02, 0.71, 0.83, 1)},
    {name = 'Синій',     hex = '#3B82F6', col = rgbm(0.23, 0.51, 0.96, 1)},
    {name = 'Фіолетовий',hex = '#A855F7', col = rgbm(0.66, 0.33, 0.97, 1)},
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
    local okAny = false
    pcall(function()
        if ac.setCarPaintColor then
            ac.setCarPaintColor(0, col)
            okAny = true
        end
    end)
    if not okAny then
        pcall(function()
            local car = ac.getCar(0)
            if car and car.setPaintColor then
                car:setPaintColor(col)
                okAny = true
            end
        end)
    end
    pcall(function()
        local root = ac.findNodes('carRoot:0')
        if root then
            local meshes = root:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body, material:CAR_PAINT }')
            if meshes then
                meshes:setMaterialProperty('ksDiffuse', rgb(col.r, col.g, col.b))
                okAny = true
            end
        end
    end)
    notify(okAny and 'Колір застосовано (локально)' or 'Мод авто блокує зміну кольору')
end

local function applyLocalTime(hours)
    local h = math.max(0, math.min(23.99, tonumber(hours) or 14))
    selectedTimeHours = h
    local okAny = false
    pcall(function()
        local sim = ac.getSim()
        if sim and ac.setWeatherTimeOffset then
            ac.setWeatherTimeOffset((h * 3600) - ((sim.timeHours or 0) * 3600))
            okAny = true
        end
    end)
    local hh = math.floor(h) % 24
    local mm = math.floor((h - math.floor(h)) * 60)
    notify(okAny and string.format('Час: %02d:%02d', hh, mm) or 'Сервер блокує зміну часу')
end

local function resetLocalTime()
    pcall(function()
        if ac.setWeatherTimeOffset then ac.setWeatherTimeOffset(0) end
    end)
    notify('Час синхронізовано з сервером')
end

local function teleportTo(pos, look)
    if not pos then return end
    local okAny = false
    pcall(function()
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, vec3(pos.x, pos.y + 1.2, pos.z), look or vec3(0, 0, 1))
            okAny = true
        end
    end)
    notify(okAny and 'Телепорт виконано' or 'Телепорт заблоковано сервером')
end

local function initTrackMap()
    if mapLoadTried then return end
    mapLoadTried = true
    pcall(function()
        local trackId = ac.getTrackID()
        local layout = ac.getTrackLayout()
        local base = ac.getFolder(ac.FolderID.ContentTracks) .. '/' .. tostring(trackId or '')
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
            local hit = physics.raycastTrack(vec3(wx, wy + 250, wz), vec3(0, -1, 0), 600)
            if hit and hit > 0 then wy = (wy + 250) - hit end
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
    local pressed = down and not prevState
    return pressed, down
end

local function pollKeys()
    local ki = ui.KeyIndex or {}
    local pM, dM = edgeKey(ki.M, prevM); prevM = dM
    local pI, dI = edgeKey(ki.Insert, prevIns); prevIns = dI
    local pF, dF = edgeKey(ki.F6, prevF6); prevF6 = dF
    if pM or pI or pF then
        menuOpen = not menuOpen
        if menuOpen then initTrackMap() end
    end
end

function script.update(dt)
    if statusTimer > 0 then
        statusTimer = math.max(0, statusTimer - (dt or 0.016))
        if statusTimer == 0 then statusText = 'M / Insert / F6 — меню' end
    end
    pollKeys()
end

function script.drawUI()
    pollKeys()

    local sim = ac.getSim()
    local sw = (sim and sim.windowWidth) or 1920
    local sh = (sim and sim.windowHeight) or 1080

    -- Верхня плашка
    pcall(function()
        local pillPos = vec2((sw - 380) * 0.5, 14)
        ui.beginTransparentWindow('menuHintV10', pillPos, vec2(380, 32))
        ui.drawRectFilled(pillPos, pillPos + vec2(380, 32), rgbm(0.06, 0.07, 0.10, 0.85), 10)
        ui.drawRect(pillPos, pillPos + vec2(380, 32), rgbm(1, 1, 1, 0.25), 10, 0, 1.2)
        ui.setCursor(vec2(18, 7))
        ui.text('M / Insert / F6 — відкрити або закрити меню')
        ui.endTransparentWindow()
    end)

    if not menuOpen then return end

    local winW, winH = 620, 510
    local winPos = vec2((sw - winW) * 0.5, (sh - winH) * 0.5)

    local ok, err = pcall(function()
        ui.beginTransparentWindow('serverMenuV10', winPos, vec2(winW, winH))
        ui.drawRectFilled(winPos, winPos + vec2(winW, winH), rgbm(0.06, 0.07, 0.10, 0.90), 14)
        ui.drawRect(winPos, winPos + vec2(winW, winH), rgbm(1, 1, 1, 0.28), 14, 0, 1.4)

        ui.setCursor(vec2(18, 14))
        ui.text('МЕНЮ ГРАВЦЯ (v10)')
        ui.sameLine(winW - 125)
        if ui.button('Закрити', vec2(105, 26)) then
            menuOpen = false
        end

        ui.separator()

        -- Колір
        ui.setCursorX(18)
        ui.text('КОЛІР АВТОМОБІЛЯ')
        ui.setCursorX(18)
        for i, p in ipairs(presetColors) do
            if i > 1 then ui.sameLine(0, 6) end
            if ui.button(p.name:sub(1, 3) .. '##c' .. i, vec2(48, 24)) then
                hexInput = p.hex
                applyCarColor(p.col)
            end
        end

        ui.setCursorX(18)
        ui.setNextItemWidth(110)
        local newHex, hexCh = ui.inputText('##hex', hexInput)
        if hexCh then hexInput = newHex end
        ui.sameLine(0, 8)
        if ui.button('Застосувати HEX', vec2(130, 24)) then
            local c = hexToRgbm(hexInput)
            if c then applyCarColor(c) else notify('Формат: #RRGGBB') end
        end
        ui.sameLine(0, 8)
        if ui.button('Скинути', vec2(95, 24)) then
            applyCarColor(rgbm(1, 1, 1, 1))
        end

        ui.separator()

        -- Час
        local hh = math.floor(selectedTimeHours) % 24
        local mm = math.floor((selectedTimeHours % 1) * 60)
        ui.setCursorX(18)
        ui.text(string.format('ЧАС (ЛОКАЛЬНО): %02d:%02d', hh, mm))
        ui.setCursorX(18)
        ui.setNextItemWidth(240)
        local newT, tCh = ui.slider('##time', selectedTimeHours, 0, 23.99, '')
        if tCh then applyLocalTime(newT) end
        ui.sameLine(0, 8)
        if ui.button('День', vec2(58, 24)) then applyLocalTime(13.0) end
        ui.sameLine(0, 4)
        if ui.button('Захід', vec2(62, 24)) then applyLocalTime(19.5) end
        ui.sameLine(0, 4)
        if ui.button('Ніч', vec2(54, 24)) then applyLocalTime(23.5) end
        ui.sameLine(0, 4)
        if ui.button('Сервер', vec2(72, 24)) then resetLocalTime() end

        ui.separator()

        -- Телепорт
        ui.setCursorX(18)
        if ui.button('До гравців', vec2(120, 26)) then activeTab = 'players' end
        ui.sameLine(0, 8)
        if ui.button('Карта траси', vec2(120, 26)) then activeTab = 'map'; initTrackMap() end
        ui.sameLine(0, 56)
        if ui.button('Зум -', vec2(60, 26)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Зум +', vec2(60, 26)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
        ui.sameLine(0, 4)
        if ui.button('Центр', vec2(66, 26)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

        ui.setCursorX(18)
        ui.beginChild('tpBoxV10', vec2(winW - 36, 185), true)
        if activeTab == 'players' then
            local found = 0
            local cnt = (sim and sim.carsCount) or 0
            for i = 1, cnt - 1 do
                local other = ac.getCar(i)
                if other and other.isConnected then
                    found = found + 1
                    ui.text(ac.getDriverName(i) or ('Car #' .. i))
                    ui.sameLine(winW - 170)
                    if ui.button('Телепорт##' .. i, vec2(105, 22)) then
                        teleportTo(other.position, other.look)
                    end
                end
            end
            if found == 0 then ui.text('Немає інших гравців на сервері.') end
        else
            if trackMapImage and trackMapInfo then
                local boxPos = ui.getCursorScreenPos()
                local boxSize = vec2(winW - 64, 160)
                local aspect = trackMapInfo.width / math.max(1, trackMapInfo.height)
                local drawH = boxSize.y * mapZoom
                local drawW = drawH * aspect
                local drawPos = vec2(boxPos.x + (boxSize.x - drawW) * 0.5 + mapOffset.x, boxPos.y + (boxSize.y - drawH) * 0.5 + mapOffset.y)
                ui.drawImage(trackMapImage, drawPos, drawPos + vec2(drawW, drawH), rgbm(1, 1, 1, 0.95))
                local car = ac.getCar(0)
                if car then ui.drawCircleFilled(worldToMap(car.position, drawPos, vec2(drawW, drawH)), 5, rgbm(0.13, 0.95, 0.37, 1)) end
                if targetWorldPos then
                    local tm = worldToMap(targetWorldPos, drawPos, vec2(drawW, drawH))
                    ui.drawCircleFilled(tm, 6, rgbm(0.23, 0.51, 0.96, 1))
                end
                ui.invisibleButton('mapAreaV10', boxSize)
                if ui.itemHovered() and ui.mouseClicked(ui.MouseButton.Left) then
                    targetWorldPos = mapToWorld(ui.mousePos(), drawPos, vec2(drawW, drawH))
                    notify('Мітку встановлено')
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
        if lastError ~= '' then
            ui.setCursorX(18)
            ui.text('ERR: ' .. lastError)
        end

        ui.endTransparentWindow()
    end)

    if not ok then
        lastError = tostring(err)
        pcall(function() ui.endTransparentWindow() end)
        pcall(function() ac.log('server_menu-v10 error: ' .. lastError) end)
    end
end
