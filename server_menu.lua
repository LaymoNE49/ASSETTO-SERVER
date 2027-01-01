-- server_menu.lua
-- Серверне меню для AssettoServer / CSP (колір авто, локальний час, телепорт по карті)

local menuOpen = false
local activeTab = 'map' -- 'map' або 'players'
local toggleKey = ui.KeyIndex.M -- Клавіша відкриття/закриття меню (M)

-- Колір авто
local presetColors = {
    {name = 'Білий', hex = '#FFFFFF', col = rgbm(1, 1, 1, 1)},
    {name = 'Сірий', hex = '#888888', col = rgbm(0.53, 0.53, 0.53, 1)},
    {name = 'Чорний', hex = '#111111', col = rgbm(0.07, 0.07, 0.07, 1)},
    {name = 'Червоний', hex = '#E53935', col = rgbm(0.90, 0.22, 0.21, 1)},
    {name = 'Помаранчевий', hex = '#FB8C00', col = rgbm(0.98, 0.55, 0.0, 1)},
    {name = 'Жовтий', hex = '#FDD835', col = rgbm(0.99, 0.85, 0.21, 1)},
    {name = 'Зелений', hex = '#43A047', col = rgbm(0.26, 0.63, 0.28, 1)},
    {name = 'Блакитний', hex = '#00ACC1', col = rgbm(0.0, 0.67, 0.76, 1)},
    {name = 'Синій', hex = '#3889F0', col = rgbm(0.22, 0.54, 0.94, 1)},
    {name = 'Фіолетовий', hex = '#8E24AA', col = rgbm(0.56, 0.14, 0.67, 1)},
}
local hexInput = '#3889F0'
local defaultColor = nil

-- Локальний час (у секундах від півночі)
local localTimeEnabled = false
local selectedTimeHours = 14.0

-- Телепорт і карта
local targetWorldPos = nil
local mapZoom = 1.0
local mapOffset = vec2(0, 0)
local isDraggingMap = false
local lastMousePos = vec2(0, 0)
local trackMapInfo = nil
local trackMapImage = nil

-- Допоміжна функція: HEX -> rgbm
local function hexToRgbm(hex)
    hex = hex:gsub('#', '')
    if #hex == 6 then
        local r = tonumber(hex:sub(1, 2), 16) / 255
        local g = tonumber(hex:sub(3, 4), 16) / 255
        local b = tonumber(hex:sub(5, 6), 16) / 255
        if r and g and b then
            return rgbm(r, g, b, 1)
        end
    end
    return nil
end

-- Застосувати колір до власної машини
local function applyCarColor(col)
    local carNode = ac.findNodes('carRoot:0')
    if not carNode then return end
    if not defaultColor then
        defaultColor = rgbm(1, 1, 1, 1)
    end
    -- Міняє основний матеріал кузова (працює на більшості модів AC)
    carNode:setMaterialProperty('ksDiffuse', 1.0)
    carNode:findMeshes('{ material:Body, material:Paint, material:CarPaint, material:Ext_Body }')
        :setMaterialProperty('ksAmbient', 0.35)
        :setMaterialProperty('ksDiffuse', 0.65)
    pcall(function()
        ac.getCar(0):setPaintColor(col)
    end)
end

-- Скинути колір
local function resetCarColor()
    pcall(function()
        ac.getCar(0):setPaintColor(defaultColor or rgbm(1, 1, 1, 1))
    end)
    ac.toast('Колір авто скинуто')
end

-- Застосувати локальний час
local function applyLocalTime(hours)
    local seconds = hours * 3600
    local sim = ac.getSim()
    localTimeEnabled = true
    local offset = seconds - sim.timeHours * 3600
    ac.setWeatherTimeOffset(offset)
end

-- Телепортувати авто в точку світу
local function teleportTo(worldPos, lookDir)
    if not worldPos then return end
    local dir = lookDir or vec3(0, 0, 1)
    -- Піднімаємо трохи вище, щоб не провалитись під текстури
    local safePos = vec3(worldPos.x, worldPos.y + 1.5, worldPos.z)
    physics.setCarPosition(0, safePos, -dir)
    ac.toast('Телепортація виконана!')
end

-- Ініціалізація карти треку
local function initTrackMap()
    if trackMapInfo then return end
    local trackId = ac.getTrackID()
    local layout = ac.getTrackLayout()
    local path = ac.getFolder(ac.FolderID.ContentTracks) .. '/' .. trackId
    if layout and layout ~= '' then
        path = path .. '/' .. layout
    end
    local iniPath = path .. '/data/map.ini'
    local pngPath = path .. '/map.png'
    local ini = ac.INIConfig.load(iniPath)
    if ini then
        trackMapInfo = {
            width = ini:get('PARAMETERS', 'WIDTH', 1000),
            height = ini:get('PARAMETERS', 'HEIGHT', 1000),
            xOffset = ini:get('PARAMETERS', 'X_OFFSET', 0),
            zOffset = ini:get('PARAMETERS', 'Z_OFFSET', 0),
            scaleFactor = ini:get('PARAMETERS', 'SCALE_FACTOR', 1.0),
        }
        trackMapImage = pngPath
    end
end

-- Переведення координат світу в координати на карті
local function worldToMap(pos, drawPos, drawSize)
    if not trackMapInfo then return vec2(0, 0) end
    local nx = (pos.x + trackMapInfo.xOffset) / trackMapInfo.width
    local nz = (pos.z + trackMapInfo.zOffset) / trackMapInfo.height
    return vec2(drawPos.x + nx * drawSize.x, drawPos.y + nz * drawSize.y)
end

-- Переведення кліку на карті у координати світу
local function mapToWorld(clickPos, drawPos, drawSize)
    if not trackMapInfo then return nil end
    local nx = (clickPos.x - drawPos.x) / drawSize.x
    local nz = (clickPos.y - drawPos.y) / drawSize.y
    local wx = nx * trackMapInfo.width - trackMapInfo.xOffset
    local wz = nz * trackMapInfo.height - trackMapInfo.zOffset
    -- Визначаємо висоту Y променем зверху вниз (або беремо поточну Y авто)
    local car = ac.getCar(0)
    local wy = car and car.position.y or 0
    local hit = physics.raycastTrack(vec3(wx, wy + 200, wz), vec3(0, -1, 0), 500)
    if hit ~= -1 then
        wy = (wy + 200) - hit
    end
    return vec3(wx, wy, wz)
end

-- Форматування часу ГГ:ХХ
local function formatTime(hours)
    local h = math.floor(hours) % 24
    local m = math.floor((hours - math.floor(hours)) * 60)
    return string.format('%02d:%02d', h, m)
end

-- Основний цикл оновлення
function script.update(dt)
    if ui.keyboardButtonPressed(toggleKey) then
        menuOpen = not menuOpen
        if menuOpen then
            initTrackMap()
        end
    end
end

-- Малювання UI
function script.drawUI()
    if not menuOpen then return end

    local sim = ac.getSim()
    local screen = vec2(sim.windowWidth, sim.windowHeight)
    local winSize = vec2(640, 620)
    local winPos = vec2((screen.x - winSize.x) / 2, (screen.y - winSize.y) / 2)

    -- Напівпрозорий фон (Glassmorphism)
    ui.beginTransparentWindow('serverPlayerMenu', winPos, winSize)
    ui.drawRectFilled(winPos, winPos + winSize, rgbm(0.08, 0.09, 0.12, 0.72), 18)
    ui.drawRect(winPos, winPos + winSize, rgbm(1, 1, 1, 0.18), 18, 0, 1.5)

    local pad = 20
    local innerW = winSize.x - pad * 2
    ui.setCursor(vec2(pad, 16))

    -- Заголовок
    ui.pushFont(ui.Font.Title)
    ui.textColored('Меню гравця', rgbm(1, 1, 1, 0.95))
    ui.popFont()

    ui.sameLine(winSize.x - 105)
    if ui.button('Закрити [M]', vec2(85, 28)) then
        menuOpen = false
    end

    ui.separator()
    ui.offsetCursorY(6)

    -- === СЕКЦІЯ: КОЛІР АВТОМОБІЛЯ ===
    ui.setCursorX(pad)
    ui.textColored('КОЛІР АВТОМОБІЛЯ', rgbm(0.75, 0.80, 0.88, 0.9))
    ui.setCursorX(pad)

    for i, p in ipairs(presetColors) do
        local btnPos = ui.getCursorScreenPos()
        ui.drawRectFilled(btnPos, btnPos + vec2(26, 26), p.col, 6)
        ui.drawRect(btnPos, btnPos + vec2(26, 26), rgbm(1, 1, 1, 0.35), 6, 0, 1)
        if ui.invisibleButton('color_' .. i, vec2(26, 26)) then
            hexInput = p.hex
            applyCarColor(p.col)
        end
        ui.sameLine(0, 6)
    end

    ui.setNextItemWidth(95)
    local newHex, hexChanged = ui.inputText('##hexInput', hexInput, ui.InputTextFlags.CharsNoBlank)
    if hexChanged then hexInput = newHex end

    ui.sameLine(0, 8)
    if ui.button('Застосувати', vec2(100, 26)) then
        local c = hexToRgbm(hexInput)
        if c then
            applyCarColor(c)
        else
            ac.toast('Невірний HEX-код (приклад: #3889F0)')
        end
    end
    ui.sameLine(0, 6)
    if ui.button('Скинути', vec2(70, 26)) then
        resetCarColor()
    end

    ui.offsetCursorY(10)

    -- === СЕКЦІЯ: ЛОКАЛЬНИЙ ЧАС ===
    ui.setCursorX(pad)
    ui.textColored('ЧАС (ЛОКАЛЬНО)', rgbm(0.75, 0.80, 0.88, 0.9))
    ui.sameLine(winSize.x - 100)
    ui.textColored(formatTime(selectedTimeHours), rgbm(0.35, 0.72, 1.0, 1.0))

    ui.setCursorX(pad)
    ui.setNextItemWidth(innerW - 220)
    local newTime, timeChanged = ui.slider('##timeSlider', selectedTimeHours, 0, 23.99, '')
    if timeChanged then
        selectedTimeHours = newTime
        applyLocalTime(selectedTimeHours)
    end

    ui.sameLine(0, 8)
    if ui.button('День', vec2(48, 22)) then selectedTimeHours = 13.0; applyLocalTime(13.0) end
    ui.sameLine(0, 4)
    if ui.button('Захід', vec2(48, 22)) then selectedTimeHours = 19.5; applyLocalTime(19.5) end
    ui.sameLine(0, 4)
    if ui.button('Ніч', vec2(48, 22)) then selectedTimeHours = 23.5; applyLocalTime(23.5) end
    ui.sameLine(0, 4)
    if ui.button('Скинути##t', vec2(60, 22)) then
        localTimeEnabled = false
        ac.setWeatherTimeOffset(0)
        ac.toast('Час синхронізовано з сервером')
    end

    ui.offsetCursorY(10)

    -- === СЕКЦІЯ: ТЕЛЕПОРТ ===
    ui.setCursorX(pad)
    ui.textColored('ТЕЛЕПОРТ', rgbm(0.75, 0.80, 0.88, 0.9))

    ui.setCursorX(pad)
    local tabW = (innerW - 8) / 2
    if ui.button('До гравця', vec2(tabW, 30)) then activeTab = 'players' end
    ui.sameLine(0, 8)
    if ui.button('По карті', vec2(tabW, 30)) then
        activeTab = 'map'
        initTrackMap()
    end

    ui.offsetCursorY(6)
    local contentPos = vec2(winPos.x + pad, winPos.y + ui.getCursorY())
    local contentSize = vec2(innerW, 320)
    ui.drawRectFilled(contentPos, contentPos + contentSize, rgbm(0.04, 0.05, 0.07, 0.55), 10)

    if activeTab == 'players' then
        ui.setCursor(vec2(pad + 12, ui.getCursorY() + 10))
        local count = 0
        for i = 1, sim.carsCount - 1 do
            local other = ac.getCar(i)
            if other and other.isConnected then
                count = count + 1
                local name = ac.getDriverName(i)
                ui.setCursorX(pad + 14)
                ui.text(name)
                ui.sameLine(winSize.x - 150)
                if ui.button('Телепорт##' .. i, vec2(115, 24)) then
                    teleportTo(other.position, other.look)
                end
            end
        end
        if count == 0 then
            ui.setCursorX(pad + 14)
            ui.textColored('Зараз немає інших гравців на сервері.', rgbm(0.65, 0.68, 0.75, 0.9))
        end
    else
        -- Вкладка КАРТИ
        if trackMapImage and trackMapInfo then
            local aspect = trackMapInfo.width / math.max(1, trackMapInfo.height)
            local drawH = contentSize.y * mapZoom
            local drawW = drawH * aspect
            local drawPos = vec2(
                contentPos.x + (contentSize.x - drawW) / 2 + mapOffset.x,
                contentPos.y + (contentSize.y - drawH) / 2 + mapOffset.y
            )
            local drawSize = vec2(drawW, drawH)

            ui.pushClipRect(contentPos, contentPos + contentSize)
            ui.drawImage(trackMapImage, drawPos, drawPos + drawSize, rgbm(1, 1, 1, 0.92))

            -- Поточна позиція гравця (зелена крапка)
            local car = ac.getCar(0)
            if car then
                local pMap = worldToMap(car.position, drawPos, drawSize)
                ui.drawCircleFilled(pMap, 5, rgbm(0.2, 0.95, 0.4, 1.0))
            end

            -- Вибрана точка телепорту (синя крапка)
            if targetWorldPos then
                local tMap = worldToMap(targetWorldPos, drawPos, drawSize)
                ui.drawCircleFilled(tMap, 6, rgbm(0.22, 0.54, 0.94, 1.0))
                ui.drawCircle(tMap, 9, rgbm(1, 1, 1, 0.9), 12, 1.5)
            end
            ui.popClipRect()

            -- Інтерактивність карти (клік / перетягування / зум)
            ui.setCursor(vec2(pad, contentPos.y - winPos.y))
            ui.invisibleButton('mapArea', contentSize)
            if ui.itemHovered() then
                local wheel = ui.mouseWheel()
                if wheel ~= 0 then
                    mapZoom = math.clamp(mapZoom + wheel * 0.15, 0.5, 4.0)
                end
                if ui.mouseClicked(ui.MouseButton.Left) then
                    targetWorldPos = mapToWorld(ui.mousePos(), drawPos, drawSize)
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
            ui.setCursor(vec2(pad + 14, ui.getCursorY() + 14))
            ui.textColored('Карта для цієї траси не знайдена (відсутній map.ini).', rgbm(0.8, 0.5, 0.4, 0.95))
        end
    end

    -- Кнопка "Телепортуватися сюди"
    ui.setCursor(vec2(pad, winSize.y - 54))
    local btnColor = targetWorldPos and rgbm(0.22, 0.54, 0.94, 1.0) or rgbm(0.22, 0.54, 0.94, 0.4)
    ui.pushStyleColor(ui.StyleColor.Button, btnColor)
    if ui.button('Телепортуватися сюди', vec2(innerW, 38)) then
        if targetWorldPos then
            teleportTo(targetWorldPos)
            menuOpen = false
        else
            ac.toast('Спочатку натисніть на карті, щоб вибрати точку!')
        end
    end
    ui.popStyleColor()

    ui.endTransparentWindow()
end
