-- DungeonJournal Party Sync 0.1.0 - independent connection prototype.
local VERSION, PROTOCOL, PREFIX = "0.1.0", "1", "DJPartySync"
local PERIOD, TTL, SEND_INTERVAL = 30, 75, 0.6
local frame = CreateFrame("Frame")
local started, registered, debugMode = false, false, false
local roster, peers, requests, lastSent = {}, {}, {}, {}
local queue, order = {}, {}
local channel, selfKey, signature, watched
local nextPulse, dirtyAt, nextSend, tickAt = 0, nil, 0, 0
local counters = { sent = 0, received = 0, failed = 0, errors = 0 }
local lastResult, lastError = "-", "-"
local labels = { N="Не в журнале, сдача не отмечена", A="Взято / в процессе", C="Выполнено, не сдано", D="Сдача отмечена клиентом", U="Неизвестно" }
local function out(msg) print("|cffd8a83cDJ Party Sync|r " .. msg) end
local function trace(msg) if debugMode then out(msg) end end
local function now() return GetTime() end
local function guard(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        counters.errors = counters.errors + 1
        -- Do not inspect potentially restricted values in error text.
        lastError = "Ошибка обработчика; включите /console scriptErrors 1 при необходимости"
        trace(lastError)
    end
    return ok
end
local function usable(v)
    return not (type(issecretvalue) == "function" and issecretvalue(v))
end
local function readBool(fn, id)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, id)
    if ok and usable(value) and type(value) == "boolean" then return value end
end
local function state(id)
    local api = C_QuestLog
    if not api then return "U" end
    local active = readBool(api.IsOnQuest, id)
    if active == nil then return "U" end
    if active then
        local complete = readBool(api.IsComplete, id)
        if complete == nil then return "U" end
        return complete and "C" or "A"
    end
    local done = readBool(api.IsQuestFlaggedCompleted, id)
    if done == nil then return "U" end
    return done and "D" or "N"
end
local function db()
    local ns = _G.ForeverDungeonJournal_NS
    return type(ns) == "table" and ns.DB or nil, ns
end
local function questID(s)
    if type(s) ~= "string" or #s > 10 or not s:match("^%d+$") then return nil end
    local n = tonumber(s)
    if n and n > 0 and n <= 2147483647 then return n end
end
local function findQuest(id)
    local data = db()
    if type(data) ~= "table" then return nil end
    for _, dungeon in pairs(data) do
        if type(dungeon) == "table" and type(dungeon.quests) == "table" then
            for _, q in ipairs(dungeon.quests) do
                if type(q) == "table" and q.id == id then return q end
            end
        end
    end
end
local function qname(q)
    local fallback = type(q.name) == "string" and q.name or "?"
    local _, ns = db()
    if ns and type(ns.LocalizeQuestField) == "function" then
        local ok, value = pcall(ns.LocalizeQuestField, q.id, "name", fallback)
        if ok and usable(value) and type(value) == "string" and value ~= "" then return value end
    end
    return fallback
end
local function canonical(name, realm)
    if not usable(name) or not usable(realm) or type(name) ~= "string" or name == "" then return nil end
    if type(realm) == "string" and realm ~= "" then
        return name:lower() .. "-" .. realm:gsub("%s", ""):lower()
    end
    local short, suffix = name:match("^(.-)%-(.+)$")
    if short then return short:lower() .. "-" .. suffix:gsub("%s", ""):lower() end
    return name:lower()
end
local function shortKey(key) return key:match("^(.-)%-") or key end
local function member(unit)
    local name, realm = UnitFullName(unit)
    if not usable(name) or not usable(realm) then return nil end
    if not realm or realm == "" then
        if type(GetNormalizedRealmName) == "function" then realm = GetNormalizedRealmName() end
    end
    local key = canonical(name, realm)
    if key then return key, name end
end
local function resolve(sender)
    local key = canonical(sender)
    if not key then return nil end
    if roster[key] then return key end
    -- Some same-realm messages omit the realm; accept only a unique match.
    if key:find("-", 1, true) then return nil end
    local match
    for k in pairs(roster) do
        if shortKey(k) == key then
            if match then return nil end
            match = k
        end
    end
    return match
end
local function groupChannel()
    -- This prototype is scoped to parties of up to five, not raid groups.
    if IsInRaid() then return nil end
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
    if IsInGroup() then return "PARTY" end
end
local function enqueue(key, payload)
    if not registered or not channel then return end
    if not queue[key] then
        if #order >= 12 then return end
        order[#order+1] = key
    end
    queue[key] = payload
end
local function hello() enqueue("H", PROTOCOL .. "|H|" .. VERSION) end
local function ask()
    enqueue("Q", PROTOCOL .. "|Q|" .. VERSION .. "|" .. tostring(watched or 0))
end
local function sendOne(t)
    if t < nextSend or #order == 0 then return end
    local key = table.remove(order, 1)
    local payload = queue[key]; queue[key] = nil
    nextSend = t + SEND_INTERVAL
    if not channel or not registered or not payload then return end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, payload, channel)
    if ok and usable(result) and (result == 0 or result == true) then
        counters.sent = counters.sent + 1
        lastResult = "0 (принято API)"
        trace("TX " .. channel .. " " .. payload)
    else
        counters.failed = counters.failed + 1
        lastResult = ok and usable(result) and tostring(result) or "ошибка/закрытые данные"
        trace("TX не принят: " .. lastResult)
        -- No alternate channels or forced retry during a lockdown.
    end
end
local function refreshRoster(force)
    local ch = groupChannel()
    local new, keys = {}, {}
    local me, myName = member("player")
    if me then new[me] = myName; keys[#keys+1] = me end
    if ch then
        for i=1,4 do
            local key, name = member("party"..i)
            if key and not new[key] then new[key] = name; keys[#keys+1] = key end
        end
    end
    table.sort(keys)
    local sig = (ch or "solo") .. "|" .. table.concat(keys,"|")
    roster, selfKey = new, me
    if force or sig ~= signature then
        signature, channel = sig, ch
        peers, requests, lastSent, queue, order = {}, {}, {}, {}, {}
        nextPulse = now() + PERIOD
        if channel then hello(); ask() end
        dirtyAt = now() + 0.8
    end
end
local function publish(force)
    if not channel then return end
    local t, ids = now(), {}
    if watched then ids[watched] = true end
    for k, req in pairs(requests) do
        if roster[k] and t - req.at <= TTL then ids[req.id] = true
        else requests[k] = nil end
    end
    for id in pairs(lastSent) do if not ids[id] then lastSent[id] = nil end end
    for id in pairs(ids) do
        local s = state(id)
        if force or lastSent[id] ~= s then
            lastSent[id] = s
            enqueue("S"..id, PROTOCOL .. "|S|" .. VERSION .. "|" .. id .. "|" .. s)
        end
    end
end
local function handleMessage(prefix, text, distribution, sender)
    if not usable(prefix) or not usable(text) or not usable(distribution) or not usable(sender) then return end
    if prefix ~= PREFIX or distribution ~= channel or not channel or type(text) ~= "string" or #text > 100 then return end
    local who = resolve(sender)
    if not who or who == selfKey then return end
    local proto, op, ver, tail = text:match("^(%d+)|([HAQS])|(%d+%.%d+%.%d+)(.*)$")
    if not proto or #ver > 16 then return end
    local id, s
    if op == "H" or op == "A" then if tail ~= "" then return end
    elseif op == "Q" then
        local raw = tail:match("^|(%d+)$")
        if raw == "0" then id = 0 else id = questID(raw) end
        if id == nil then return end
    elseif op == "S" then
        local raw; raw,s = tail:match("^|(%d+)|([NACDU])$")
        id = questID(raw); if not id then return end
    end
    local t = now()
    local old = peers[who]
    local fresh = not old or t-old.at > TTL or old.version ~= ver or old.proto ~= proto
    local peer = fresh and { states = {} } or old
    peer.at, peer.version, peer.proto = t, ver, proto
    peers[who] = peer
    counters.received = counters.received + 1
    trace("RX " .. roster[who] .. " " .. text)
    if proto ~= PROTOCOL or ver ~= VERSION then requests[who] = nil; return end
    if op == "H" then
        if fresh then enqueue("A", PROTOCOL .. "|A|" .. VERSION); if watched then ask() end end
    elseif op == "Q" then
        requests[who] = nil
        if id ~= 0 and findQuest(id) then
            requests[who] = { id=id, at=t }
            -- Deduplicate replies to identical simultaneous requests.
            local value = state(id)
            lastSent[id] = value
            enqueue("S"..id, PROTOCOL .. "|S|" .. VERSION .. "|" .. id .. "|" .. value)
        elseif id ~= 0 then
            enqueue("unknown", PROTOCOL .. "|S|" .. VERSION .. "|" .. id .. "|U")
        end
    elseif op == "S" and id == watched then
        peer.states[id] = { value=s, at=t }
    end
end
local function report()
    refreshRoster(false)
    out("v" .. VERSION .. " | канал: " .. (channel or "нет (соло / рейд)") .. " | префикс: " .. (registered and "OK" or "ошибка"))
    out("TX: "..counters.sent.." / RX: "..counters.received.." / отклонено: "..counters.failed.." / ошибки обработчика: "..counters.errors.." | последний TX: "..lastResult)
    if counters.errors > 0 then out(lastError) end
    if watched then
        local q = findQuest(watched)
        out("Квест #"..watched.." — "..(q and qname(q) or "?").." | Вы: "..labels[state(watched)])
    else out("Квест не выбран. /djps quest ID") end
    local t = now()
    local names = {}; for k in pairs(roster) do if k ~= selfKey then names[#names+1] = k end end; table.sort(names)
    for _, k in ipairs(names) do
        local p = peers[k]; local line
        if not p then line = "нет связи / аддон не обнаружен"
        elseif t-p.at > TTL then line = "связь устарела"
        elseif p.proto ~= PROTOCOL or p.version ~= VERSION then line = "несовместимая версия "..p.version
        elseif watched then
            local data = p.states[watched]
            if not data or t-data.at > TTL then line = "аддон найден; статус неизвестен/устарел"
            else line = labels[data.value] .. " ("..math.floor(t-data.at).." с назад)" end
        else line = "аддон найден, v"..p.version end
        out(roster[k]..": "..line)
    end
end
local function listSelected()
    local data, ns = db()
    if not data or not ns or type(ns.GetSelectedDungeon) ~= "function" then out("База DungeonJournal недоступна."); return end
    local selected = ns.GetSelectedDungeon()
    local d = data[selected]
    if type(d) ~= "table" or type(d.quests) ~= "table" then out("Сначала выберите подземелье в DungeonJournal."); return end
    out("Задания выбранного подземелья:")
    local n=0
    for _, q in ipairs(d.quests) do
        if type(q)=="table" and type(q.id)=="number" then out("#"..q.id.." — "..qname(q)); n=n+1 end
    end
    if n==0 then out("Нет заданий с ID.") end
end
local function help()
    out("v"..VERSION.." — прототип. /djps status — группа и связь; /djps list — ID квестов выбранного подземелья.")
    out("/djps quest ID — следить за квестом; /djps sync — обновить; /djps stop — перестать следить; /djps debug — журнал связи в чате.")
end
local function command(msg)
    local cmd, arg = msg:match("^%s*(%S*)%s*(.-)%s*$")
    cmd = cmd:lower()
    if cmd == "status" then report()
    elseif cmd == "list" then listSelected()
    elseif cmd == "quest" then
        local id = questID(arg); local q = id and findQuest(id)
        if not q then out("ID не найден в базе DungeonJournal. Используйте /djps list."); return end
        watched = id
        for _, p in pairs(peers) do p.states = {} end
        refreshRoster(false); hello(); ask(); publish(true)
        out("Отслеживаем #"..id.." — "..qname(q)..". Через несколько секунд: /djps status")
    elseif cmd == "sync" then
        refreshRoster(false); hello(); ask(); publish(true); out("Запрос обновления поставлен в очередь. /djps status")
    elseif cmd == "stop" then
        watched = nil; for _, p in pairs(peers) do p.states = {} end; ask(); out("Свой квест снят с отслеживания; ответы группе остаются включены.")
    elseif cmd == "debug" then debugMode = not debugMode; out("Диагностика: "..(debugMode and "вкл" or "выкл"))
    else help() end
end
SLASH_DJPARTYSYNC1 = "/djps"
SlashCmdList.DJPARTYSYNC = function(msg) guard(command, msg or "") end
local function login()
    if started then return end
    started = true
    if C_ChatInfo and type(C_ChatInfo.RegisterAddonMessagePrefix)=="function" and type(C_ChatInfo.SendAddonMessage)=="function" then
        local ok,r = pcall(C_ChatInfo.RegisterAddonMessagePrefix,PREFIX)
        registered = ok and usable(r) and (r==0 or r==1 or r==true)
        if not registered then lastResult = "регистрация: " .. (ok and usable(r) and tostring(r) or "ошибка") end
    end
    refreshRoster(true)
end
local function event(_, e, ...)
    if e == "PLAYER_LOGIN" then login(); return end
    if not started then return end
    if e == "CHAT_MSG_ADDON" then handleMessage(...)
    elseif e == "GROUP_ROSTER_UPDATE" or e == "PLAYER_ENTERING_WORLD" then refreshRoster(e=="PLAYER_ENTERING_WORLD")
    elseif e == "PLAYER_REGEN_ENABLED" or e == "ENCOUNTER_END" then
        refreshRoster(false); hello(); ask(); dirtyAt=now()+0.8; nextPulse=now()+1
    else dirtyAt = dirtyAt or now()+0.8 end
end
for _, e in ipairs({"PLAYER_LOGIN","PLAYER_ENTERING_WORLD","GROUP_ROSTER_UPDATE","CHAT_MSG_ADDON","QUEST_LOG_UPDATE","QUEST_ACCEPTED","QUEST_REMOVED","QUEST_TURNED_IN","QUEST_COMPLETE","PLAYER_REGEN_ENABLED","ENCOUNTER_END"}) do
    pcall(frame.RegisterEvent,frame,e)
end
frame:SetScript("OnEvent",function(...) guard(event, ...) end)
local function update()
    if not started then return end
    local t = now()
    if t < tickAt then return end
    tickAt=t+0.2
    if dirtyAt and t>=dirtyAt then dirtyAt=nil; publish(false) end
    if t>=nextPulse then
        nextPulse=t+PERIOD
        refreshRoster(false); hello(); ask(); publish(true)
    end
    sendOne(t)
end
frame:SetScript("OnUpdate",function() guard(update) end)
