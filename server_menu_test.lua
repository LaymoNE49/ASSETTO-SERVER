-- server_menu_test.lua
-- Мінімальний тестовий скрипт для перевірки завантаження у CSP / AssettoServer

local clicks = 0
local windowOpen = true

pcall(function()
    ac.toast('TEST OK: скрипт завантажився!')
    ac.log('server_menu_test.lua loaded successfully')
end)

function script.drawUI()
    if not windowOpen then return end

    local ok, err = pcall(function()
        ui.window('serverMenuTest', vec2(120, 120), vec2(320, 150), function()
            ui.text('TEST OK — скрипт працює!')
            ui.text('Кліків: ' .. tostring(clicks))
            if ui.button('Натисни мене', vec2(280, 32)) then
                clicks = clicks + 1
                pcall(function() ac.toast('Клік #' .. tostring(clicks)) end)
            end
            if ui.button('Сховати', vec2(280, 26)) then
                windowOpen = false
            end
        end)
    end)

    if not ok then
        pcall(function() ac.log('server_menu_test error: ' .. tostring(err)) end)
    end
end
