local menuOpen = false
local activeTab = 'players'
local hexInput = '#3889F0'
local selectedTimeHours = 14.0
local statusText = ''

local presets = {
    {name = 'Білий', col = rgbm(1, 1, 1, 1), hex = '#FFFFFF'},
    {name = 'Чорний', col = rgbm(0.08, 0.08, 0.08, 1), hex = '#141414'},
    {name = 'Червоний', col = rgbm(0.90, 0.22, 0.21, 1), hex = '#E53935'},
    {name = 'Синій', col = rgbm(0.22, 0.54, 0.94, 1), hex = '#3889F0'},
    {name = 'Зелений', col = rgbm(0.26, 0.63, 0.28, 1), hex = '#43A047'},
    {name = 'Жовтий', col = rgbm(0.99, 0.85, 0.21, 1), hex = '#FDD835'},
}

local function hexToRgbm(hex)
    hex = tostring(hex or ''):gsub('#', ''):gsub('%s+', '')
    if #hex ~= 6 then return nil end
    local r = tonumber(hex:sub(1, 2), 16)
    local g = tonumber(hex:sub(3, 4), 16)
    local b = tonumber(hex:sub(5, 6), 16)
    if not (r and g and b) then return nil end
    return rgbm(r / 255, g / 255, b / 255, 1)
end

local function setCarColor(col)
    pcall(function()
        local car = ac.getCar(0)
        if car and car.setPaintColor then
            car:setPaintColor(col)
        end
    end)
    statusText = 'Колір застосовано (якщо підтримує мод)'
end

local function setLocalTime(h)
    selectedTimeHours = math.max(0, math.min(23.99, h))
    pcall(function()
        local sim = ac.getSim()
        if ac.setWeatherTimeOffset and sim then
            ac.setWeatherTimeOffset((selectedTimeHours * 3600) - (sim.timeHours * 3600))
        end
    end)
    statusText = string.format('Час: %02d:%02d', math.floor(selectedTimeHours), math.floor((selectedTimeHours % 1) * 60))
end

local function teleportCar(pos, look)
    if not pos then return end
    pcall(function()
        local dir = look or vec3(0, 0, 1)
        if physics and physics.setCarPosition then
            physics.setCarPosition(0, vec3(pos.x, pos.y + 1.5, pos.z), -dir)
        end
    end)
    statusText = 'Телепорт виконано'
end

function script.update(dt)
    pcall(function()
        if ui.keyboardButtonPressed(ui.KeyIndex.M) then
            menuOpen = not menuOpen
        end
    end)
end

function script.drawUI()
    if not menuOpen then return end

    pcall(function()
        ui.window('acServerMenuV3', vec2(200, 160), vec2(520, 420), function()
            if ui.button('Закрити [M]', vec2(110, 26)) then
                menuOpen = false
            end
            ui.separator()

            ui.text('Колір авто:')
            for i, p in ipairs(presets) do
                if i > 1 then ui.sameLine(0, 6) end
                if ui.button(p.name .. '##c' .. i, vec2(74, 24)) then
                    hexInput = p.hex
                    setCarColor(p.col)
                end
            end

            local newHex, changed = ui.inputText('HEX', hexInput)
            if changed then hexInput = newHex end
            ui.sameLine()
            if ui.button('Ок##hex', vec2(50, 24)) then
                local c = hexToRgbm(hexInput)
                if c then setCarColor(c) else statusText = 'Невірний HEX' end
            end

            ui.separator()
            ui.text(string.format('Локальний час: %02d:%02d', math.floor(selectedTimeHours), math.floor((selectedTimeHours % 1) * 60)))
            local newT, tChanged = ui.slider('##t', selectedTimeHours, 0, 23.99, '')
            if tChanged then setLocalTime(newT) end
            if ui.button('День', vec2(65, 24)) then setLocalTime(13) end
            ui.sameLine()
            if ui.button('Захід', vec2(65, 24)) then setLocalTime(19.5) end
            ui.sameLine()
            if ui.button('Ніч', vec2(65, 24)) then setLocalTime(23.5) end
            ui.sameLine()
            if ui.button('Сервер', vec2(75, 24)) then
                pcall(function() ac.setWeatherTimeOffset(0) end)
                statusText = 'Час сервера'
            end

            ui.separator()
            if ui.button('Гравці', vec2(100, 26)) then activeTab = 'players' end
            ui.sameLine()
            if ui.button('До мого авто (рестарт)', vec2(190, 26)) then
                local car = ac.getCar(0)
                if car then teleportCar(car.position, car.look) end
            end

            if activeTab == 'players' then
                local sim = ac.getSim()
                local cnt = (sim and sim.carsCount) or 0
                for i = 1, cnt - 1 do
                    local c = ac.getCar(i)
                    if c and c.isConnected then
                        ui.text(ac.getDriverName(i))
                        ui.sameLine()
                        if ui.button('ТП##' .. i, vec2(60, 22)) then
                            teleportCar(c.position, c.look)
                        end
                    end
                end
            end

            if statusText ~= '' then
                ui.separator()
                ui.text(statusText)
            end
        end)
    end)
end
