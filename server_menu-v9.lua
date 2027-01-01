-- server_menu-v9.lua
-- Серверне меню для CSP / AssettoServer (максимально сумісне з серверними CSP-скриптами)
-- Відкриття / закриття: M (або кнопка в меню)

local menuOpen = false
local activeTab = 'players' -- 'players' або 'map'
local mWasDown = false

local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local statusText = 'M — відкрити/закрити меню'
local statusTimer = 0
local lastErr = ''

local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil
local mapLoadTried = false

local presetColors = {
    {name = 'Білий',  hex = '#FFFFFF', col = rgbm(1.00, 1.00, 1.00, 1)},
    {name = 'Сірий',  hex = '#9AA0A6', col = rgbm(0.60, 0.63, 0.65, 1)},
    {name = 'Чорний', hex = '#181A1F', col = rgbm(0.09, 0.10, 0.12, 1)},
    {name = 'Червоний',hex = '#EF4444', col = rgbm(0.94, 0.27, 0.27, 1)},
    {name = 'Помаранч',hex = '#F97316', col = rgbm(0.98, 0.45, 0.09, 1)},
    {name = 'Жовтий', hex = '#FACC15', col = rgbm(0.98, 0.80, 0.08, 1)},
    {name = 'Зелений',hex = '#22C55E', col = rgbm(0.13, 0.77, 0.37, 1)},
    {name = 'Блакитний',hex = '#06B6D4', col = rgbm(0.02, 0.71, 0.83, 1)},
    {name = 'Синій',  hex = '#3B82F6', col = rgbm(0.23, 0.51, 0.96, 1)},
    {name = 'Фіолет', hex = '#A855F7', col = rgbm(0.66, 0.33, 0.97, 1)},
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
    local applied = false
    pcall(function()
        if ac.setCarPaintColor then
            ac.setCarPaintColor(0, col)
            applied = true
        end
    end)
    if not applied then
        pcall(function()
            local car = ac.getCar(0)
            if car and car.setPaintColor then
                car:setPaintColor(col)
                applied = true
            end
        end)
    end
    pcall(function()
        local root = ac.findNodes('carRoot:0')
        if root then
            local meshes = root:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body, material:CAR_PAINT }')
            if meshes then
                meshes:setMaterialProperty('ksDiffuse', rgb(col.r, col.g, col.b))
                applied = true
            end
        end
    end)
    notify(applied and 'Колір застосовано (локально)' or 'Мод авто блокує зміну кольору')
end

local function applyLocalTime(h)
    selectedTimeHours = math.max(0, math.min(23.99, tonumber(h) or 14))
    local ok = pcall(function()
        local sim = ac.getSim()
        if sim and ac.setWeatherTimeOffset then
            ac.setWeatherTimeOffset((selectedTimeHours * 3600) - ((sim.timeHours or 0) * 3600))
        end
    end)
    local hh = math.floor(selectedTimeHours) % 24
    local mm = math.floor((selectedTimeHours % 1) * 60)
    notify(ok and string.format('Час: %02d:%02d', hh, mm) or 'Сервер блокує зміну часу')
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
            physics.setCarPosition(0, vec3(pos.x, pos.y + 1.2, pos.z), look or vec3(0, 0, 1))
            ok = true
        end
    end)
    notify(ok and 'Телепорт виконано' or 'Телепорт заблоковано сервером')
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

local function pollToggleM()
    local pressed = false
    pcall(function()
        if ui.KeyIndex and ui.KeyIndex.M and ui.keyboardButtonDown then
            local d = ui.keyboardButtonDown(ui.KeyIndex.M)
            if d and not mWasDown then pressed = true end
            mWasDown = d
        end
    end)
    if pressed then
        menuOpen = not menuOpen
        if menuOpen then initTrackMap() end
    end
end

function script.update(dt)
    if statusTimer > 0 then
        statusTimer = math.max(0, statusTimer - (dt or 0.016))
        if statusTimer == 0 then statusText = 'M — відкрити/закрити меню' end
    end
    pollToggleM()
end

function script.drawUI()
    pollToggleM()

    local ok, err = pcall(function()
        local sim = ac.getSim()
        local sw = (sim and sim.windowWidth) or 1920
        local sh = (sim and sim.windowHeight) or 1080

        -- Верхня плашка (мінімальний безпечний виклик)
        local pillPos = vec2((sw - 340) * 0.5, 14)
        ui.beginTransparentWindow('mHintV9', pillPos, vec2(340, 32))
        ui.text('M — відкрити / закрити меню')
        ui.endTransparentWindow()

        if not menuOpen then return end

        local winW, winH = 620, 500
        local winPos = vec2((sw - winW) * 0.5, (sh - winH) * 0.5)

        -- Використовуємо стандартне ui.window з callback (без setNextWindowPos/drawRect поза вікном)
        ui.window('serverMenuV9', winPos, vec2(winW, winH), function()
            if ui.button('Закрити [M]', vec2(120, 26)) then
                menuOpen = false
            end
            ui.sameLine()
            ui.text('МЕНЮ ГРАВЦЯ')
            ui.separator()

            -- Колір
            ui.text('КОЛІР АВТОМОБІЛЯ')
            for i, p in ipairs(presetColors) do
                if i > 1 then ui.sameLine(0, 6) end
                if ui.button(p.name:sub(1, 3) .. '##c' .. i, vec2(46, 24)) then
                    hexInput = p.hex
                    applyCarColor(p.col)
                end
            end
            local newHex, hexCh = ui.inputText('HEX', hexInput)
            if hexCh then hexInput = newHex end
            ui.sameLine()
            if ui.button('Застосувати', vec2(115, 24)) then
                local c = hexToRgbm(hexInput)
                if c then applyCarColor(c) else notify('Формат: #RRGGBB') end
            end
            ui.sameLine()
            if ui.button('Скинути', vec2(90, 24)) then
                applyCarColor(rgbm(1, 1, 1, 1))
            end

            ui.separator()

            -- Час
            local hh = math.floor(selectedTimeHours) % 24
            local mm = math.floor((selectedTimeHours % 1) * 60)
            ui.text(string.format('ЧАС (ЛОКАЛЬНО): %02d:%02d', hh, mm))
            local newT, tCh = ui.slider('##time', selectedTimeHours, 0, 23.99, '')
            if tCh then applyLocalTime(newT) end
            if ui.button('День', vec2(60, 24)) then applyLocalTime(13.0) end
            ui.sameLine()
            if ui.button('Захід', vec2(64, 24)) then applyLocalTime(19.5) end
            ui.sameLine()
            if ui.button('Ніч', vec2(56, 24)) then applyLocalTime(23.5) end
            ui.sameLine()
            if ui.button('Сервер', vec2(74, 24)) then resetLocalTime() end

            ui.separator()

            -- Телепорт
            if ui.button('До гравців', vec2(120, 26)) then activeTab = 'players' end
            ui.sameLine()
            if ui.button('Карта траси', vec2(120, 26)) then activeTab = 'map'; initTrackMap() end
            ui.sameLine()
            if ui.button('Зум -', vec2(60, 26)) then mapZoom = math.max(0.5, mapZoom - 0.25) end
            ui.sameLine()
            if ui.button('Зум +', vec2(60, 26)) then mapZoom = math.min(4.0, mapZoom + 0.25) end
            ui.sameLine()
            if ui.button('Центр', vec2(66, 26)) then mapZoom = 1.0; mapOffset = vec2(0, 0) end

            ui.beginChild('tpBoxV9', vec2(winW - 36, 175), true)
            if activeTab == 'players' then
                local found = 0
                local cnt = (sim and sim.carsCount) or 0
                for i = 1, cnt - 1 do
                    local other = ac.getCar(i)
                    if other and other.isConnected then
                        found = found + 1
                        ui.text(ac.getDriverName(i) or ('Car #' .. i))
                        ui.sameLine()
                        if ui.button('Телепорт##' .. i, vec2(100, 22)) then
                            teleportTo(other.position, other.look)
                        end
                    end
                end
                if found == 0 then ui.text('Немає інших гравців на сервері.') end
            else
                if trackMapImage and trackMapInfo then
                    local boxPos = ui.getCursorScreenPos()
                    local boxSize = vec2(winW - 64, 150)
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
                    ui.invisibleButton('mapAreaV9', boxSize)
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

            if ui.button('Телепортуватися сюди', vec2(winW - 36, 32)) then
                if targetWorldPos then teleportTo(targetWorldPos); menuOpen = false
                else notify('Спочатку натисніть на карті') end
            end

            ui.text(statusText)
            if lastErr ~= '' then
                ui.text('ERR: ' .. lastErr)
            end
        end)
    end)

    if not ok then
        lastErr = tostring(err)
        pcall(function() ac.log('server_menu-v9 error: ' .. lastErr) end)
    end
end
