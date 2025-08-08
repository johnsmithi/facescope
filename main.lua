-- main.lua
-- FaceScope v0.9  —  LOVE 11.x (LuaJIT 2.1 / Lua 5.1)
-- =====================================================
-- * Делает снимок через imagesnap (macOS)
-- * Отправляет фото на WebSocket‑сервер (DeepFace)
-- * Выводит возраст / эмоцию на экране
--
-- ▸ Зависимости (устанавливаются один раз)
--   brew install imagesnap luajit luarocks openssl@3
--
--   # 1. Ставим cqueues (нужен OpenSSL)
--   OPENSSL_DIR=$(brew --prefix openssl@3) \
--   luarocks --lua-version=5.1 \
--            --lua-dir=$(brew --prefix luajit) \
--            install cqueues
--
--   # 2. Ставим lua‑http и dkjson (подтянет всё остальное)
--   luarocks --lua-version=5.1 \
--            --lua-dir=$(brew --prefix luajit) \
--            install http
--   luarocks --lua-version=5.1 \
--            --lua-dir=$(brew --prefix luajit) \
--            install dkjson
--
-- После этого достаточно запустить сервер (python3 server.py) и LOVE.
-- =====================================================

----------------------------------------------------
--  LOAD DEPENDENCIES (LuaRocks paths for Lua 5.1)
----------------------------------------------------
-- 1) Подключаем luarocks.loader, если есть
pcall(require, "luarocks.loader")

-- 2) Fallback: вручную добавляем ~/.luarocks для 5.1
local function addLuaRocksPaths()
    local home = os.getenv("HOME") or "."
    local share = string.format("%s/.luarocks/share/lua/5.1/?.lua;%s/.luarocks/share/lua/5.1/?/init.lua", home, home)
    local lib   = string.format("%s/.luarocks/lib/lua/5.1/?.so;%s/.luarocks/lib/lua/5.1/?.dylib",   home, home)
    package.path  = package.path  .. ";" .. share
    package.cpath = package.cpath .. ";" .. lib
end
addLuaRocksPaths()

----------------------------------------------------
--  REQUIRE MODULES
----------------------------------------------------
local ok_cq,   cqueues   = pcall(require, "cqueues")
local ok_ws,   websocket = pcall(require, "http.websocket")
local ok_json, dkjson    = pcall(require, "dkjson")

if not ok_cq or not ok_ws then
    error("[FATAL] Не удалось загрузить cqueues / http.websocket (lua-http).\n" ..
            "Убедись, что rock-и собраны для LuaJIT (Lua 5.1). См. инструкцию в коде.")
end

local detections = require "detections"

----------------------------------------------------
--  GLOBAL STATE
----------------------------------------------------
local cq           = cqueues.new()
local ws
local WS_URL       = "ws://127.0.0.1:8765"       -- адрес сервера DeepFace
local ws_status    = "connecting"
local server_info  = "—"

local image        = nil
local lastFilename = nil
local defaultFont
local emotion_detect = "эмоция не выявлена"
local hooliganMode = false

local function emotionRu(emotion_en)
    local map = {
        anger    = "Злость",
        disgust  = "Отвращение",
        contempt  = "Презрение",
        fear     = "Страх",
        happiness    = "Радость",
        sadness  = "Печаль",
        surprise = "Удивление",
        neutral  = "Спокойствие"
    }
    local key = (emotion_en or ""):lower():match("^%s*(.-)%s*$")
    return map[key] or emotion_en
end

local function emotionRuWow(emotion_en)
    local map = {
        anger    = "От злость морщины и старость",
        disgust  = "До вас не пахло",
        contempt  = "Фу, отойди",
        fear     = "Бойся меняяяяяяяя",
        happiness    = "Туц-Туц, познакомимся?",
        sadness  = "Как это грустно всё", --Такая твоя пичаль
        surprise = "И это вы ещё не всё увидели",
        neutral  = "Банально... Однообразно..."
    }
    local key = (emotion_en or ""):lower():match("^%s*(.-)%s*$")
    return map[key] or emotion_en
end

----------------------------------------------------
--  WEBSOCKET HANDLING
----------------------------------------------------
-- вспомогательная функция: взять n эмоций с наибольшей вероятностью
local function formatTopEmotions(emotions, n)
    local list = {}
    for name, prob in pairs(emotions or {}) do
        list[#list + 1] = {name = name, prob = prob}
    end
    table.sort(list, function(a, b) return a.prob > b.prob end)
    local out = {}
    for i = 1, math.min(n or 5, #list) do
        out[i] = string.format("%s %.0f%%", list[i].name, list[i].prob * 100)
    end
    return table.concat(out, ", ")
end
-- выдаём ВСЕ Action-Units по убыванию величины
local function formatAUs(au_tbl)
    local list = {}
    for name, val in pairs(au_tbl or {}) do
        list[#list + 1] = {name = name, val = val}
    end
    table.sort(list, function(a, b) return (a.val or 0) > (b.val or 0) end)
    local out = {}
    for i, item in ipairs(list) do
        out[i] = string.format("%s %.2f", item.name, item.val)
    end
    return table.concat(out, ", ")
end

local function ws_connect()
    ws_status = "connecting"
    ws        = websocket.new_from_uri(WS_URL)
    assert(ws, "Не смог создать WebSocket")

    cq:wrap(function()
        local ok, err = ws:connect()
        if not ok then
            ws_status = "error: " .. tostring(err)
            return
        end
        ws_status = "Подключен"

        -- Приём сообщений (постоянно)
        while true do
            local frame, typ, err2 = ws:receive()
            if not frame then
                ws_status = "closed: " .. tostring(err2 or typ)
                break
            end

            if typ == "text" then
                ----------------------------------------------------
                --  Красиво парсим JSON
                ----------------------------------------------------
                local t = dkjson and dkjson.decode(frame) or nil
                if not t then
                    server_info = frame
                elseif not t.face_detected then
                    server_info = "Лицо не обнаружено"
                else
                    local aus        = detections.indexAUs(t.action_units)
                    emotion_detect = detections.cascadeDetect(aus)
                    dominant = t.dominant_emotion
                    local emo_en = (t.dominant_emotion or ""):lower():match("^%s*(.-)%s*$")
                    if emotion_detect == "Не распознали" then
                        if hooliganMode then
                            emotion_detect = emotionRuWow(emo_en)
                        else
                            emotion_detect = emotionRu(emo_en)
                        end
                    end

                    local emStr = formatTopEmotions(t.emotion_probabilities, 5)
                    local auStr = formatAUs(t.action_units)
                    local yaw   = t.head_pose and t.head_pose.yaw   or 0
                    local pitch = t.head_pose and t.head_pose.pitch or 0
                    local roll  = t.head_pose and t.head_pose.roll  or 0

                    server_info = string.format(
                            "Dominant: %s | %s\nAUs: %s",
                            t.dominant_emotion or "?", emStr, auStr
                    )
                end
            end
        end
    end)
end

----------------------------------------------------
--  PHOTO CAPTURE & SEND
----------------------------------------------------
local function capturePhoto()
    local ts   = os.date("%Y%m%d_%H%M%S")
    local dir  = "images"
    love.filesystem.createDirectory(dir)
    local filename = dir .. "/photo_" .. ts .. ".jpg"
    local cmd = string.format("imagesnap -q -w 1 '%s'", filename)
    os.execute(cmd)

    if love.filesystem.getInfo(filename) then
        -- Загружаем картинку для предпросмотра
        local ok_img, img = pcall(love.graphics.newImage, filename)
        if ok_img then image = img end
        lastFilename = filename

        -- Читаем файл бинарно через io (не love.filesystem)
        local f = io.open(filename, "rb")
        if f then
            local data = f:read("*all")
            f:close()
            if ws and ws_status == "Подключен" then
                ws:send(data, 2)
            else
                print("[WS] not connected, cannot send photo")
            end
        else
            print("[IO] failed to read captured file")
        end
    else
        print("[IMG] capture failed")
    end
end

----------------------------------------------------
--  HOOLIGAN MODE
----------------------------------------------------
function changeHooliganMode()
    hooliganMode = not hooliganMode
end

----------------------------------------------------
--  LOVE CALLBACKS
----------------------------------------------------
function love.load()
    defaultFont = love.graphics.newFont("misc/Inter.ttf", 16)
    bigFont = love.graphics.newFont("misc/Inter.ttf", 24)
    love.graphics.setFont(defaultFont)
    love.window.setTitle("FaceScope v1.0")
    love.graphics.setBackgroundColor(0.1, 0.1, 0.1)
    logo = love.graphics.newImage("misc/facescope_white.png")

    -- Запускаем WebSocket
    ws_connect()
end

function love.keypressed(key)
    if key == "space" then
        capturePhoto()
    elseif key == "escape" then
        love.event.quit()
    elseif key == "h" then
        changeHooliganMode()
    end
end

function love.update(dt)
    -- Шаг event‑loop'а cqueues без блокировки
    if cq then cq:step(0) end
end

function love.draw()
    local w, h = love.graphics.getDimensions()

    love.graphics.draw(logo, w-120, h-120, 0, 0.1, 0.1)

    if image then
        local iw, ih = image:getDimensions()
        local scale  = math.min(w / iw, h / ih)
        love.graphics.draw(image, (w - iw * scale) / 2, (h - ih * scale) / 2, 0, scale, scale)
    else
        love.graphics.setColor(1, 1, 1, 0.8)
        love.graphics.printf("Нажми ПРОБЕЛ, чтобы сделать фото\nESC — выход", 0, h / 2 - 20, w, "center")
        love.graphics.setColor(1, 1, 1, 1)
    end

    -- Статус WebSocket
    love.graphics.setColor(1, 0, 0, 0.8)
    love.graphics.print("WS: " .. ws_status, 10, 10)

    -- Ответ сервера
    love.graphics.setColor(0, 1, 0, 0.9)
    love.graphics.printf(server_info, 0, 30, w, "center")
    love.graphics.setColor(1, 1, 1, 1)

    -- Выводим распознанную эмоцию
    love.graphics.setFont(bigFont)
    love.graphics.setColor(23, 54, 221, 255)
    love.graphics.printf(emotion_detect, 0, h - 40, w, "center")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setFont(defaultFont)

    --if lastFilename then
    --    love.graphics.setColor(1, 1, 1, 0.6)
    --    love.graphics.print("Последнее фото: " .. lastFilename, 10, h - 20)
    --    love.graphics.setColor(1, 1, 1, 1)
    --end
end

