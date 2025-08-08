-- detections.lua
-- утилиты для обработки Action Units

local function emotionRu(emotion_en)
    local map = {
        anger    = "Злость",
        disgust  = "Отвращение",
        contempt  = "Презрение",
        fear     = "Страх",
        happy    = "Радость",
        sadness  = "Печаль",
        surprise = "Удивление",
        neutral  = "Нейтрально"
    }
    local key = (emotion_en or ""):lower():match("^%s*(.-)%s*$")
    return map[key] or emotion_en
end


-- Преобразуем "AU06_cheek_raiser" → [6] = 0.87
local function indexAUs(au_dict)
    local t = {}
    for k, v in pairs(au_dict or {}) do
        local num = tonumber(k:match("%d+"))
        if num then t[num] = v end
    end
    return t
end

-- Простая rule-based детекция радости
-- check au came
function detectHappy(aus, threshold)
    threshold = threshold or 0.5      -- 0.0 → бинарные 0/1; 0.5 → интенсивность
    local function on(i)  return (aus[i] or 0) >= threshold end
    local function off(i) return (aus[i] or 0) <  threshold end

    if  on(6)  and on(11) then
        return "Радость"
    end
    return "не понятно"
end

function detectVeryHappy(aus, threshold)
    threshold = threshold or 0.5      -- 0.0 → бинарные 0/1; 0.5 → интенсивность
    local function on(i)  return (aus[i] or 0) >= threshold end
    local function off(i) return (aus[i] or 0) <  threshold end


    if  on(6)  and on(11) and on(25) then
        return "Сильная радость"
    end
    return "не понятно"
end


function detectVostorg(aus, threshold)
    threshold = threshold or 0.5      -- 0.0 → бинарные 0/1; 0.5 → интенсивность
    local function on(i)  return (aus[i] or 0) >= threshold end
    local function off(i) return (aus[i] or 0) <  threshold end


    if  on(6)  and on(11) and on(25) and on(2) and on(26) and off(4) then
        return "Восторг"
    end
    return "не понятно"
end

function detectPrezrenie(aus, threshold)
    threshold = threshold or 0.5      -- 0.0 → бинарные 0/1; 0.5 → интенсивность
    local function on(i)  return (aus[i] or 0) >= threshold end
    local function off(i) return (aus[i] or 0) <  threshold end


    if  (on(14) and on(4)) or ( on(23) and on(4) and on(17))  then
        return "Презрение"
    end
    return "не понятно"
end

function detectOtvrashenie(aus, threshold)
    threshold = threshold or 0.5      -- 0.0 → бинарные 0/1; 0.5 → интенсивность
    local function on(i)  return (aus[i] or 0) >= threshold end
    local function off(i) return (aus[i] or 0) <  threshold end


    if  on(4)  and on(9) and on(25) then
        return "Отвращение"
    end
    return "не понятно"
end


function cascadeDetect(aus)
    -- сформировать кучу
    local emotions = {
        detectVostorg(aus, 0.3),
        detectVeryHappy(aus, 0.3),
        --detectHappy(aus, 0.3),
        --detectOtvrashenie(aus, 0.3),
        --detectPrezrenie(aus, 0.3)
    }
    for i, e in ipairs(emotions) do
        if e ~= "не понятно" then
            return e
        end
    end

    return "Не распознали"
end

-- экспортируем функции как таблицу
return {
indexAUs    = indexAUs,
cascadeDetect = cascadeDetect
}

