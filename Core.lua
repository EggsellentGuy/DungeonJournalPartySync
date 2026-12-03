-- DungeonJournal Party Sync 0.2.1. No writes to the original addon.
local _, M = ...
local V,PREFIX,PROTO = "0.2.1","DJPartySync","2"
M.version=V
local PERIOD,TTL,INTERVAL,MAX=30,90,0.65,120
M.ttl=TTL; M.maxQuests=MAX
local f=CreateFrame("Frame")
local roster, peers, requests, localStates, watched, known, queue, order = {},{},{},{},{},{},{},{}
local selfKey,channel,signature,selected,registered,started,revision = nil,nil,nil,nil,false,false,0
local nextPulse,nextSend,nextTick,dirtyAt=0,0,0,nil
local counters={sent=0,received=0,failed=0,errors=0,ignored=0}
local log,lastResult={},"—"
local defaults={enabled=true,showMembers=true,hideDone=false,attention=false,notifyMissing=false,notifyReady=false,debug=false}
local lastNotice,lastReady,baseline=false,nil,nil
local lockdown=false
M.labels={N="Не взято (доступность не подтверждена)",A="Взято",P="В процессе",C="Выполнено, не сдано",D="Сдано",X="Недоступно по известным условиям",U="Неизвестно",R="Ранее сдано повторяемое",L="Нет связи / аддон не обнаружен",T="Данные устарели",I="Несовместимая версия",B="Синхронизация выключена"}
local function usable(v) return not (type(issecretvalue)=="function" and issecretvalue(v)) end
local function valid(v,t) return usable(v) and type(v)==t end
local function safe(fn,...)
    if type(fn)~="function" then return nil end
    local ok,a,b,c=pcall(fn,...)
    if ok and usable(a) and usable(b) and usable(c) then return a,b,c end
end
M.safe=safe
local function now() return GetTime() end
local function out(s) print("|cffd8a83cDJ Party Sync|r "..s) end
local function trace(s)
    log[#log+1]=string.format("%.1f %s",now(),s)
    if #log>80 then table.remove(log,1) end
    if M.cfg and M.cfg.debug then out(s) end
end
local function guard(fn,...)
    local ok,err=pcall(fn,...)
    if not ok then
        counters.errors=counters.errors+1
        local msg=valid(err,"string") and err or "закрытая ошибка"
        trace("ERROR "..msg:sub(1,240))
    end
    return ok
end
M.guard=guard
function M.ns() return _G.ForeverDungeonJournal_NS end
function M.name(q)
    local ns=M.ns(); return safe(ns and ns.LocalizeQuestField,q.id,"name",q.name) or q.name or ("#"..q.id)
end
function M.dungeonName(key)
    local ns=M.ns(); return safe(ns and ns.LocalizeDungeonName,key) or key or "—"
end
local function validID(id) return valid(id,"number") and id>0 and id<=2147483647 and id%1==0 end
local function buildIndex()
    known={}; local ns=M.ns()
    for _,d in pairs(ns and ns.DB or {}) do
        if type(d)=="table" then for _,q in ipairs(d.quests or {}) do
            if type(q)=="table" and validID(q.id) then known[q.id]=known[q.id] or q end
        end end
    end
end
local function inside(q,key)
    local ns=M.ns()
    if q.startsInDungeon then return true end
    local chain=safe(ns and ns.PrereqChainOf,q.id)
    if type(chain)=="table" and #chain>0 then return false end
    return safe(ns and ns.StartsInsideDungeon,q.pickup)==true or safe(ns and ns.StartItemDropsIn,q,key)==true
end
M.inside=inside
-- Match the faction portion of FDJ's QuestMatchesFaction only. Its full helper
-- also applies LOCAL class/profession/availability settings, which must not
-- hide tasks relevant to other party members.
function M.faction()
    local f=safe(UnitFactionGroup,"player")
    if f=="Horde" or f=="Alliance" then return f end
end
function M.factionMatches(q, faction)
    return q.faction=="Both" or q.faction=="Neutral" or (faction~=nil and q.faction==faction)
end
local function readState(q)
    local api=C_QuestLog or {}; local ns=M.ns(); local id=q.id
    local active=safe(api.IsOnQuest,id)
    if type(active)~="boolean" then return {s="U",p=""} end
    if active then
        local done=safe(api.IsComplete,id)
        if type(done)~="boolean" then return {s="U",p=""} end
        local objectives=safe(api.GetQuestObjectives,id)
        local parts, texts, progressed={}, {}, false
        if type(objectives)=="table" then
            for i=1,math.min(#objectives,10) do
                local o=objectives[i]
                if usable(o) and type(o)=="table" then
                    local a,b=o.numFulfilled,o.numRequired
                    if valid(a,"number") and valid(b,"number") and a>=0 and a<=999999 and b>0 and b<=999999 and a%1==0 and b%1==0 then
                        parts[#parts+1]=i..":"..a.."/"..b
                        if a>0 then progressed=true end
                        if valid(o.text,"string") then texts[i]=o.text end
                    elseif valid(o.finished,"boolean") and o.finished then progressed=true end
                end
            end
        end
        return {s=done and "C" or (progressed and "P" or "A"),p=table.concat(parts,","),texts=texts}
    end
    local done=safe(api.IsQuestFlaggedCompleted,id)
    if type(done)~="boolean" then return {s="U",p=""} end
    if done then return {s=(q.repeatable or safe(ns and ns.IsRepeatableQuest,q)==true) and "R" or "D",p=""} end
    local faction=M.faction()
    local lvl=safe(UnitLevel,"player")
    if (q.faction=="Alliance" or q.faction=="Horde") and (faction=="Alliance" or faction=="Horde") and faction~=q.faction then return {s="X",p="",reason="F"} end
    if valid(lvl,"number") and lvl>0 and tonumber(q.requires) and lvl<tonumber(q.requires) then return {s="X",p="",reason="V"} end
    local _,class=safe(UnitClass,"player")
    if q.classOnly and type(class)=="string" and safe(ns and ns.QuestClassMatches,q.classOnly,class)==false then return {s="X",p="",reason="K"} end
    -- Chains, profession, alternative IDs and server eligibility are not inferred from absence.
    return {s="N",p=""}
end
local function getLocal(q)
    local ok,r=pcall(readState,q)
    if ok then return r end
    return {s="U",p=""}
end
local function canon(n,r)
    if not valid(n,"string") or n=="" or not usable(r) then return nil end
    if type(r)=="string" and r~="" then return n:lower().."-"..r:gsub("%s",""):lower() end
    local a,b=n:match("^(.-)%-(.+)$")
    return a and (a:lower().."-"..b:gsub("%s",""):lower()) or n:lower()
end
local function short(k) return k:match("^(.-)%-") or k end
local function member(unit)
    local n,r=safe(UnitFullName,unit); if not n then return end
    if not r or r=="" then r=safe(GetNormalizedRealmName) end
    local key=canon(n,r); if not key then return end
    local _,class=safe(UnitClass,unit)
    return {key=key,name=n,class=class,unit=unit}
end
local function resolve(sender)
    local k=canon(sender); if not k then return end
    for _,m in ipairs(roster) do if m.key==k then return k end end
    if k:find("-",1,true) then return end
    local found
    for _,m in ipairs(roster) do if short(m.key)==k then if found then return end; found=m.key end end
    return found
end
local function groupChannel()
    if safe(IsInRaid)==true then return nil end
    if LE_PARTY_CATEGORY_INSTANCE and safe(IsInGroup,LE_PARTY_CATEGORY_INSTANCE)==true then return "INSTANCE_CHAT" end
    if safe(IsInGroup)==true then return "PARTY" end
end
local function enqueue(key,payload)
    if not (registered and channel and M.cfg.enabled) or #payload>230 then return false end
    if not queue[key] then if #order>=640 then return false end; order[#order+1]=key end
    queue[key]=payload; return true
end
local function packet(op,tail) return PROTO.."|"..op.."|"..V..(tail and "|"..tail or "") end
local function hello() enqueue("H",packet("H")) end
local function clearQueueKind(kind)
    local new={}; for _,k in ipairs(order) do if k:sub(1,1)==kind then queue[k]=nil else new[#new+1]=k end end; order=new
end
local function ask()
    if not M.cfg.enabled then return end
    clearQueueKind("Q")
    revision=(revision%999999)+1
    local ids={}; for id in pairs(watched) do ids[#ids+1]=id end; table.sort(ids)
    local total=math.max(1,math.ceil(#ids/14))
    for i=1,total do
        local part={}; for j=(i-1)*14+1,math.min(i*14,#ids) do part[#part+1]=ids[j] end
        enqueue("Q"..i,packet("Q",revision.."|"..i.."|"..total.."|"..table.concat(part,",")))
    end
end
local function refreshRoster(force)
    local ch=groupChannel(); local new, keys={},{}
    local me=member("player"); if me then new[#new+1]=me; keys[#keys+1]=me.key end
    if ch then for i=1,4 do local m=member("party"..i); if m then new[#new+1]=m; keys[#keys+1]=m.key end end end
    table.sort(keys); local sig=(ch or "solo").."|"..table.concat(keys,"|")
    roster,selfKey=new,me and me.key
    if force or sig~=signature then
        signature,channel=sig,ch; peers,requests,queue,order={},{},{},{}; baseline=nil; lastReady=nil; lastNotice=nil
        hello(); ask(); dirtyAt=now()+0.8; nextPulse=now()+PERIOD
    end
end
function M.roster() return roster end
function M.selected() return selected end
function M.quests() return M.rows or {} end
local selectedFaction, selectedSource
function M.select(key,one,force)
    if not M.cfg then return end
    local ns=M.ns(); local d=ns and ns.DB and ns.DB[key]
    local faction=M.faction(); local source=d and d.quests
    if not force and selected==key and one==M.single and selectedFaction==faction and selectedSource==source then return end
    selected=key; selectedFaction=faction; selectedSource=source; M.single=one; watched={}; M.rows={}
    local src=one and known[one] and {known[one]} or (source or {})
    local seen={}; local count=0
    if type(src)=="table" then for _,q in ipairs(src) do
        if type(q)=="table" and validID(q.id) and M.factionMatches(q,faction) and not seen[q.id] then
            seen[q.id]=true; count=count+1; known[q.id]=q
            if #M.rows<MAX then watched[q.id]=q; M.rows[#M.rows+1]=q end
        end
    end end
    M.truncated=count>MAX
    localStates={}; for _,p in pairs(peers) do p.states={} end
    baseline=nil; lastReady=nil; lastNotice=nil; ask(); dirtyAt=now()+0.1
end
local function currentState(q)
    local s=localStates[q.id]; if not s then s=getLocal(q); s.at=now(); localStates[q.id]=s end; return s
end
function M.state(m,q)
    if m.key==selfKey then return currentState(q) end
    if not M.cfg.enabled then return {s="B"} end
    local p=peers[m.key]; if not p then return {s="L"} end
    if now()-p.at>TTL then return {s="T",at=p.at} end
    if p.proto~=PROTO or p.version~=V then return {s="I",at=p.at} end
    local s=p.states[q.id]; if not s then return {s="U"} end
    if now()-s.at>TTL then return {s="T",at=s.at} end
    return s
end
function M.peer(m)
    if m.key==selfKey then return "Вы",V end
    if not M.cfg.enabled then return "Выключено","—" end
    local p=peers[m.key]; if not p then return "Не обнаружен","—" end
    if now()-p.at>TTL then return "Устарело",p.version end
    if p.proto~=PROTO or p.version~=V then return "Несовместим",p.version end
    return "На связи",p.version
end
local sentValues={}
local function wire(id,s)
    local p=s.p or ""; if #p>140 then p="" end
    return id..":"..s.s..(s.reason or "-")..":"..p
end
local function publish(force)
    local ids={}; for id,q in pairs(watched) do ids[id]=q end
    local t=now()
    for k,r in pairs(requests) do
        if t-r.at>TTL then requests[k]=nil else for id in pairs(r.ids or {}) do if known[id] then ids[id]=known[id] end end end
    end
    local changed={}
    for id,q in pairs(ids) do
        local s=getLocal(q); s.at=t; if watched[id] then localStates[id]=s end
        local w=wire(id,s)
        if force or sentValues[id]~=w then changed[#changed+1]={id=id,w=w} end
    end
    for id in pairs(sentValues) do if not ids[id] then sentValues[id]=nil end end
    if not channel or not M.cfg.enabled then return end
    table.sort(changed,function(a,b) return a.id<b.id end)
    -- Per-quest queue entries are coalesced; sender packs multiple entries at transmission time.
    for _,x in ipairs(changed) do if enqueue("S"..x.id,x.w) then sentValues[x.id]=x.w end end
end
local function sendOne(t)
    if t<nextSend or #order==0 or not M.cfg.enabled or not channel or lockdown then return end
    local k=table.remove(order,1); local payload=queue[k]; queue[k]=nil
    if not payload then return end
    if k:sub(1,1)=="S" then
        payload=packet("S",payload)
        local i=1
        while i<=#order do
            local key=order[i]; local v=queue[key]
            if key:sub(1,1)=="S" and v and #payload+1+#v<=230 then
                payload=payload..";"..v; queue[key]=nil; table.remove(order,i)
            else i=i+1 end
        end
    end
    nextSend=t+INTERVAL
    local ok,r=pcall(C_ChatInfo.SendAddonMessage,PREFIX,payload,channel)
    if ok and usable(r) and (r==0 or r==true) then counters.sent=counters.sent+1; lastResult="Принято API"; trace("TX "..payload)
    else counters.failed=counters.failed+1; lastResult=ok and usable(r) and tostring(r) or "ошибка/закрыто"; trace("TX отказ: "..lastResult) end
end
local function parseID(s) local n=tonumber(s); if validID(n) and s:match("^%d+$") then return n end end
local function parseProgress(p)
    if p=="" then return true end
    local n=0; local seen={}
    for part in p:gmatch("[^,]+") do
        local i,a,b=part:match("^(%d+):(%d+)/(%d+)$"); i,a,b=tonumber(i),tonumber(a),tonumber(b)
        if not i or not a or not b or i<1 or i>10 or a>999999 or b<1 or b>999999 or seen[i] then return false end
        n=n+1; seen[i]=true
    end
    return n>0 and n<=10 and not p:find(",,",1,true) and p:sub(1,1)~="," and p:sub(-1)~="," 
end
local function message(prefix,text,dist,sender)
    if not (M.cfg.enabled and usable(prefix) and valid(text,"string") and usable(dist) and usable(sender)) then return end
    if prefix~=PREFIX or dist~=channel or not channel or #text>230 then return end
    local who=resolve(sender); if not who or who==selfKey then return end
    local proto,op,ver,tail=text:match("^(%d+)|([HAQS])|(%d+%.%d+%.%d+)(.*)$")
    if not proto or #ver>16 or #proto>3 then return end
    local t=now(); local old=peers[who]
    local fresh=not old or old.version~=ver or old.proto~=proto or t-old.at>TTL
    local peer=fresh and {states={}} or old
    peer.at,peer.version,peer.proto=t,ver,proto; peers[who]=peer
    counters.received=counters.received+1; trace("RX "..who.." "..text)
    if proto~=PROTO or ver~=V then requests[who]=nil; return end
    if op=="H" or op=="A" then
        if tail~="" then return end
        if op=="H" and fresh then enqueue("A",packet("A")); ask() end
    elseif op=="Q" then
        local rev,part,total,list=tail:match("^|(%d+)|(%d+)|(%d+)|([%d,]*)$")
        rev,part,total=tonumber(rev),tonumber(part),tonumber(total)
        if not rev or rev>999999 or not part or not total or total<1 or total>9 or part<1 or part>total then return end
        local r=requests[who]; if not r then r={}; requests[who]=r end
        if r.rev~=rev or r.total~=total then r.rev,r.total,r.parts=rev,total,{} end
        local ids={}; local n=0
        for raw in list:gmatch("[^,]+") do n=n+1; local id=parseID(raw); if n>14 or not id then return end; if known[id] then ids[id]=true end end
        r.parts[part]=ids; r.at=t
        local all={}; for i=1,total do if not r.parts[i] then return end; for id in pairs(r.parts[i]) do all[id]=true end end
        r.ids=all
        -- Reply only for this request, not the entire party; duplicate IDs coalesce.
        for id in pairs(all) do local s=getLocal(known[id]); local w=wire(id,s); if enqueue("S"..id,w) then sentValues[id]=w end end
    elseif op=="S" then
        local payload=tail:match("^|(.+)$"); if not payload then return end
        for entry in payload:gmatch("[^;]+") do
            local raw,s,reason,p=entry:match("^(%d+):([NAPCDXUR])([%-FVK]):(.*)$")
            local id=raw and parseID(raw)
            if id and watched[id] and p and parseProgress(p) then peer.states[id]={s=s,p=p,reason=reason,at=t} end
        end
    end
end
function M.sync()
    if not M.cfg.enabled then return end
    refreshRoster(false); hello(); ask(); publish(true)
end
function M.set(key,value)
    if defaults[key]==nil then return end; M.cfg[key]=not not value
    if key=="enabled" then
        peers,requests,queue,order={},{},{},{}; sentValues={}; baseline=nil; lastReady=nil; lastNotice=nil
        if value then M.sync() end
    end
end
function M.reset() for k,v in pairs(defaults) do M.set(k,v) end end
function M.canShare(q)
    local ns=M.ns(); return channel and safe(InCombatLockdown)==false and safe(C_QuestLog and C_QuestLog.IsOnQuest,q.id)==true and safe(C_QuestLog and C_QuestLog.IsPushableQuest,q.id)==true and safe(ns and ns.IsQuestShareableNow,q.id)==true and type(ns and ns.ShareQuestByID)=="function"
end
function M.share(q) if M.canShare(q) then local ns=M.ns(); guard(ns.ShareQuestByID,q.id); trace("Запрошен штатный обмен #"..q.id) end end
function M.summary()
    local ready,missing,uncertain,connected=0,0,0,0
    for _,m in ipairs(roster) do
        local ok,unknown=true,false; local link=M.peer(m)
        if link=="Вы" or link=="На связи" then connected=connected+1 else ok=false; unknown=true end
        for _,q in ipairs(M.quests()) do
            local s=M.state(m,q).s
            if s=="N" and not inside(q,selected) then missing=missing+1; ok=false
            elseif s=="U" or s=="T" or s=="L" or s=="I" or s=="B" or s=="R" then unknown=true; ok=false end
        end
        if ok and #M.quests()>0 and not M.truncated and M.faction() then ready=ready+1 end
        if unknown then uncertain=uncertain+1 end
    end
    return ready,missing,uncertain,connected,#roster
end
function M.diagnostics()
    return {channel=channel or "нет (соло / рейд)",registered=registered,counters=counters,last=lastResult,log=log,queued=#order,enabled=M.cfg.enabled,lockdown=lockdown}
end
function M.report()
    local d=M.diagnostics(); local c=d.counters
    local lines={"DungeonJournal Party Sync "..V,"Protocol: "..PROTO,"Channel: "..d.channel,"Prefix: "..tostring(d.registered),"Enabled: "..tostring(d.enabled),"TX: "..c.sent.." RX: "..c.received.." Failed: "..c.failed.." Errors: "..c.errors,"Last TX: "..d.last,"Chat lockdown: "..tostring(d.lockdown),"Dungeon: "..tostring(selected),"Quest count: "..#M.quests(),"Faction: "..(M.faction() or "unknown"),"UI: "..(M.uiStatus or "not attached")}
    for _,m in ipairs(roster) do local st,v=M.peer(m); lines[#lines+1]=m.name..": "..st.." / "..v end
    for _,q in ipairs(M.quests()) do local parts={}; for _,m in ipairs(roster) do local s=M.state(m,q); parts[#parts+1]=m.name.."="..s.s..(s.p and s.p~="" and "("..s.p..")" or "") end; lines[#lines+1]="#"..q.id..": "..table.concat(parts,"; ") end
    lines[#lines+1]="--- Events ---"; for _,l in ipairs(log) do lines[#lines+1]=l end
    return table.concat(lines,"\n")
end
local function notify()
    if not selected or #roster<2 or not M.cfg.enabled then return end
    local r,m,u,_,n=M.summary(); local sig=r.."/"..n.."/"..u
    if not baseline then baseline=true; lastNotice=m; lastReady=sig; return end
    if M.cfg.notifyMissing and m>0 and lastNotice~=m then out("Не взятых заданий вне подземелья (по данным журнала): "..m) end
    if M.cfg.notifyReady and lastReady~=sig then out("Подготовка по известным данным: "..r.."/"..n) end
    lastNotice,lastReady=m,sig
end
local function login()
    if started then return end; started=true
    if type(DungeonJournalPartySyncDB)~="table" then DungeonJournalPartySyncDB={} end
    M.cfg=DungeonJournalPartySyncDB
    for k,v in pairs(defaults) do if type(M.cfg[k])~="boolean" then M.cfg[k]=v end end
    buildIndex()
    if C_ChatInfo and type(C_ChatInfo.RegisterAddonMessagePrefix)=="function" and type(C_ChatInfo.SendAddonMessage)=="function" then
        local ok,r=pcall(C_ChatInfo.RegisterAddonMessagePrefix,PREFIX); registered=ok and usable(r) and (r==0 or r==1 or r==true)
        local check=safe(C_ChatInfo.IsAddonMessagePrefixRegistered,PREFIX); if type(check)=="boolean" then registered=check end
    end
    refreshRoster(true)
end
local function event(_,e,...)
    if e=="PLAYER_LOGIN" then login(); return end
    if not started then return end
    if e=="CHAT_MSG_ADDON" then message(...)
    elseif e=="GROUP_ROSTER_UPDATE" or e=="PLAYER_ENTERING_WORLD" then refreshRoster(e=="PLAYER_ENTERING_WORLD"); sentValues={}
    elseif e=="PLAYER_REGEN_ENABLED" or e=="ENCOUNTER_END" then nextPulse=now()+1; dirtyAt=now()+0.8
    else dirtyAt=dirtyAt or now()+0.8 end
end
for _,e in ipairs({"PLAYER_LOGIN","PLAYER_ENTERING_WORLD","GROUP_ROSTER_UPDATE","CHAT_MSG_ADDON","QUEST_LOG_UPDATE","QUEST_ACCEPTED","QUEST_REMOVED","QUEST_TURNED_IN","QUEST_COMPLETE","QUEST_LOG_CRITERIA_UPDATE","QUEST_WATCH_UPDATE","PLAYER_LEVEL_UP","PLAYER_REGEN_ENABLED","ENCOUNTER_END"}) do pcall(f.RegisterEvent,f,e) end
f:SetScript("OnEvent",function(...) guard(event,...) end)
local function update()
    if not started then return end; local t=now(); if t<nextTick then return end; nextTick=t+0.2
    local restricted=safe(C_ChatInfo and C_ChatInfo.InChatMessagingLockdown)==true
    if restricted~=lockdown then lockdown=restricted; trace(lockdown and "Chat lockdown: ON" or "Chat lockdown: OFF"); if not lockdown then nextPulse=t; clearQueueKind("S") end end
    if dirtyAt and t>=dirtyAt then dirtyAt=nil; publish(false) end
    if t>=nextPulse then nextPulse=t+PERIOD; refreshRoster(false); hello(); ask(); publish(true) end
    sendOne(t)
    if M.cfg.notifyMissing or M.cfg.notifyReady then notify() end
end
f:SetScript("OnUpdate",function() guard(update) end)
SLASH_DJPARTYSYNC1="/djps"
SlashCmdList.DJPARTYSYNC=function(msg) guard(function()
    if not M.cfg then return end
    local cmd,arg=(msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    if cmd=="sync" then M.sync() elseif cmd=="debug" then M.set("debug",not M.cfg.debug); out("Диагностика: "..tostring(M.cfg.debug))
    elseif cmd=="status" then out(M.report())
    elseif cmd=="list" then local ns=M.ns(); local key=safe(ns and ns.GetSelectedDungeon); if key then M.select(key) end; for _,q in ipairs(M.quests()) do out("#"..q.id.." "..M.name(q)) end
    elseif cmd=="quest" and known[tonumber(arg)] then M.select(selected,tonumber(arg))
    elseif cmd=="stop" then M.select(nil)
    else out("Откройте DungeonJournal → Задания → Группа. /djps status, sync, list, quest ID, stop, debug") end
end) end
