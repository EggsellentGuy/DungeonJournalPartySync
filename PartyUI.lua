-- UI is owned entirely by DJPS. Original panels remain untouched beneath it.
local _, M=...
local watcher=CreateFrame("Frame")
local root,toggle,overlay,group,diag,settings,rows,headers,scroll,content
local attachedLeft,attachedRight,attachedParent
local retryAt=0; local failures=0
local mode="group"; local opened=false; local currentKey,at,refreshAt=nil,0,0
local C={N={"x",1,.35,.30},A={"o",.40,.70,1},P={"+",.40,.70,1},C={"!",1,.82,.30},D={"OK",.48,.85,.39},X={"-",.65,.65,.65},U={"?",.75,.75,.75},R={"R",.80,.65,.38},L={"?",.55,.55,.55},T={"~",.85,.61,.35},I={"!",.85,.45,.28},B={"-",.55,.55,.55}}
local gold={1,.80,.41}; local light={.92,.86,.72}; local muted={.68,.64,.56}
local function txt(parent,size, color)
    local x=parent:CreateFontString(nil,"OVERLAY",size=="large" and "GameFontNormalLarge" or size=="small" and "GameFontHighlightSmall" or "GameFontHighlight")
    x:SetTextColor(unpack(color or light)); x:SetJustifyH("LEFT"); return x
end
local function panel(parent,r,g,b,a)
    local p=CreateFrame("Frame",nil,parent,"BackdropTemplate")
    p:SetBackdrop({bgFile="Interface\\Buttons\\WHITE8X8",edgeFile="Interface\\Tooltips\\UI-Tooltip-Border",edgeSize=12,insets={left=3,right=3,top=3,bottom=3}})
    p:SetBackdropColor(r or .075,g or .061,b or .043,a or 1); p:SetBackdropBorderColor(.52,.38,.19,1)
    return p
end
local function button(parent,label,w,h,fn)
    local b=CreateFrame("Button",nil,parent,"UIPanelButtonTemplate"); b:SetSize(w,h or 24); b:SetText(label)
    b:SetScript("OnClick",function() M.guard(fn) end); return b
end
local function tooltip(owner,head,lines)
    GameTooltip:SetOwner(owner,"ANCHOR_RIGHT"); GameTooltip:SetText(head,1,.82,.42)
    for _,l in ipairs(lines) do GameTooltip:AddLine(l,.94,.9,.82,true) end; GameTooltip:Show()
end
local function check(parent,key,label,x,y)
    local b=CreateFrame("CheckButton",nil,parent,"UICheckButtonTemplate"); b:SetSize(24,24); b:SetPoint("TOPLEFT",x,y)
    local t=txt(b); t:SetPoint("LEFT",b,"RIGHT",3,0); t:SetText(label)
    b:SetScript("OnClick",function(self) M.guard(M.set,key,self:GetChecked()); refreshAt=0 end)
    b.key=key; return b
end
local function classColor(m)
    local c=RAID_CLASS_COLORS and m.class and RAID_CLASS_COLORS[m.class]; if c then return c.r,c.g,c.b end; return .9,.86,.72
end
local function tipCell(self)
    local m,q=self.member,self.quest; if not m or not q then return end
    local s=M.state(m,q); local lines={M.name(q),M.labels[s.s] or "Неизвестно"}
    if s.reason=="F" then lines[#lines+1]="Ограничение: фракция" elseif s.reason=="V" then lines[#lines+1]="Ограничение: уровень" elseif s.reason=="K" then lines[#lines+1]="Ограничение: класс" end
    if s.p and s.p~="" then for i,a,b in s.p:gmatch("(%d+):(%d+)/(%d+)") do
        local name=s.texts and s.texts[tonumber(i)] or ("Цель "..i)
        lines[#lines+1]=name.." — "..a.."/"..b
    end end
    if (s.s=="A" or s.s=="P" or s.s=="C") and (not s.p or s.p=="") then lines[#lines+1]="Количественные данные не получены" end
    if s.at then lines[#lines+1]="Возраст данных: "..math.max(0,math.floor(GetTime()-s.at)).." с" end
    if M.inside(q,M.selected()) then lines[#lines+1]="Получение внутри подземелья (по журналу)" end
    tooltip(self,m.name,lines)
end
local function makeRow()
    local r=CreateFrame("Frame",nil,content); r:SetHeight(32)
    r.bg=r:CreateTexture(nil,"BACKGROUND"); r.bg:SetAllPoints(); r.bg:SetColorTexture(.16,.12,.075,.65)
    r.title=CreateFrame("Button",nil,r); r.title:SetHeight(30); r.title:SetPoint("LEFT",5,0)
    r.name=txt(r.title); r.name:SetPoint("LEFT",3,0); r.name:SetPoint("RIGHT",-3,0); r.name:SetWordWrap(false)
    r.title:SetScript("OnEnter",function(self) M.guard(function()
        local q=r.quest; if not q then return end; local ns=M.ns()
        local pickup=M.safe(ns and ns.LocalizeQuestField,q.id,"pickup",q.pickup) or q.pickup or "—"
        local obj=M.safe(ns and ns.LocalizeQuestField,q.id,"objective",q.objective) or q.objective or "—"
        tooltip(self,M.name(q),{"ID: "..q.id,"Получение: "..pickup,"Цель: "..obj,"Нажмите, чтобы открыть личное описание"})
    end) end)
    r.title:SetScript("OnLeave",function() GameTooltip:Hide() end)
    r.title:SetScript("OnClick",function() M.guard(function()
        local ns=M.ns(); if r.quest and type(ns and ns.OpenQuestPage)=="function" then opened=false; overlay:Hide(); toggle:SetText("Группа"); ns.OpenQuestPage(M.selected(),r.quest.id) end
    end) end)
    r.cells={}; for i=1,5 do
        local cell=CreateFrame("Button",nil,r); cell:SetHeight(28); cell.bg=cell:CreateTexture(nil,"BACKGROUND"); cell.bg:SetAllPoints(); cell.bg:SetColorTexture(.08,.07,.05,.8)
        cell.mark=txt(cell,"large"); cell.mark:SetPoint("CENTER",0,4); cell.progress=txt(cell,"small",muted); cell.progress:SetPoint("BOTTOM",0,1)
        cell:SetScript("OnEnter",function(self) M.guard(tipCell,self) end); cell:SetScript("OnLeave",function() GameTooltip:Hide() end)
        cell:SetScript("OnClick",function(self) M.guard(tipCell,self) end)
        r.cells[i]=cell
    end
    r.share=button(r,"Обмен",65,24,function() if r.quest then M.share(r.quest) end end); r.share:SetPoint("RIGHT",-3,0)
    r.share:SetScript("OnEnter",function(self) tooltip(self,"Поделиться заданием",{"Штатное предложение задания всей группе. Игроки принимают его самостоятельно."}) end); r.share:SetScript("OnLeave",function() GameTooltip:Hide() end)
    return r
end
local checks={}; local diagText,logText,edit,reportScroll,summary,sub,barFill,empty
local function changeMode(v)
    mode=v; group:SetShown(v=="group"); diag:SetShown(v=="diag"); settings:SetShown(v=="settings"); refreshAt=0
    if v~="diag" and edit then edit:ClearFocus(); reportScroll:Hide() end
    if v=="diag" and logText and not reportScroll:IsShown() then logText:Show() end
end
local function create(j)
    local parent=j.contentPanel or j
    checks={}
    root=j; attachedLeft=j.questLeftPanel; attachedRight=j.questRightPanel; attachedParent=parent
    toggle=button(parent,"Группа",118,22,function()
        opened=not opened; overlay:SetShown(opened); toggle:SetText(opened and "Мои задания" or "Группа")
        if opened then changeMode("group"); M.sync(); refreshAt=0 end
    end)
    toggle:Hide()
    toggle:SetPoint("BOTTOMRIGHT",j.questRightPanel,"TOPRIGHT",0,2)
    toggle:SetFrameLevel(math.max(j.questLeftPanel:GetFrameLevel(),j.questRightPanel:GetFrameLevel())+12)
    overlay=panel(parent); overlay:Hide(); overlay:SetPoint("TOPLEFT",j.questLeftPanel,"TOPLEFT",0,0); overlay:SetPoint("BOTTOMRIGHT",j.questRightPanel,"BOTTOMRIGHT",0,0)
    overlay:SetFrameLevel(math.max(j.questLeftPanel:GetFrameLevel(),j.questRightPanel:GetFrameLevel())+8); overlay:EnableMouse(true); overlay:Hide()
    local title=txt(overlay,"large",gold); title:SetPoint("TOPLEFT",13,-12); title:SetText("Групповые задания")
    local settingsB=button(overlay,"Настройки",105,24,function() changeMode(mode=="settings" and "group" or "settings") end); settingsB:SetPoint("TOPRIGHT",-11,-9)
    local diagB=button(overlay,"Диагностика",110,24,function() changeMode(mode=="diag" and "group" or "diag") end); diagB:SetPoint("RIGHT",settingsB,"LEFT",-4,0)
    local syncB=button(overlay,"Обновить",94,24,function() M.sync(); refreshAt=0 end); syncB:SetPoint("RIGHT",diagB,"LEFT",-4,0)
    group=CreateFrame("Frame",nil,overlay); group:SetPoint("TOPLEFT",10,-38); group:SetPoint("BOTTOMRIGHT",-10,9)
    local stat=panel(group,.12,.095,.055,1); stat:SetPoint("TOPLEFT"); stat:SetPoint("TOPRIGHT"); stat:SetHeight(65)
    summary=txt(stat,"large",gold); summary:SetPoint("TOPLEFT",10,-8)
    sub=txt(stat,"small",muted); sub:SetPoint("TOPLEFT",10,-30); sub:SetPoint("RIGHT",-10,0); sub:SetWordWrap(false)
    local bar=stat:CreateTexture(nil,"ARTWORK"); bar:SetColorTexture(.23,.18,.10,1); bar:SetPoint("BOTTOMLEFT",10,8); bar:SetPoint("BOTTOMRIGHT",-10,8); bar:SetHeight(5)
    barFill=stat:CreateTexture(nil,"OVERLAY"); barFill:SetColorTexture(.79,.65,.31,1); barFill:SetPoint("BOTTOMLEFT",bar,"BOTTOMLEFT"); barFill:SetHeight(5); barFill:SetWidth(1); group.bar=bar
    checks[#checks+1]=check(group,"hideDone","Скрыть сданные всеми",0,-67)
    checks[#checks+1]=check(group,"attention","Только требующие внимания",240,-67)
    local head=panel(group,.13,.10,.065,1); head:SetPoint("TOPLEFT",0,-94); head:SetPoint("TOPRIGHT",-26,-94); head:SetHeight(38)
    local qh=txt(head,nil,gold); qh:SetPoint("LEFT",8,0); qh:SetText("Задание")
    headers={}; for i=1,5 do local h=CreateFrame("Frame",nil,head); h:SetHeight(35); h.name=txt(h); h.name:SetPoint("TOPLEFT",2,-4); h.name:SetPoint("TOPRIGHT",-2,-4); h.name:SetJustifyH("CENTER"); h.name:SetWordWrap(false); h.status=txt(h,"small",muted); h.status:SetPoint("BOTTOM",0,3); headers[i]=h end
    scroll=CreateFrame("ScrollFrame",nil,group,"UIPanelScrollFrameTemplate"); scroll:SetPoint("TOPLEFT",0,-135); scroll:SetPoint("BOTTOMRIGHT",-26,32)
    content=CreateFrame("Frame",nil,scroll); content:SetSize(650,1); scroll:SetScrollChild(content); rows={}
    empty=txt(group,nil,muted); empty:SetPoint("CENTER",0,-25)
    local legend=txt(group,"small",muted); legend:SetPoint("BOTTOMLEFT",2,4); legend:SetPoint("BOTTOMRIGHT",-2,4); legend:SetWordWrap(true)
    legend:SetText("|cffff6655x|r не взято   |cff66b3ffo/+|r взято/в процессе   |cffffd14d!|r выполнено   |cff7ada63OK|r сдано   - недоступно   ? неизвестно   ~ устарело   R повторяемое")
    diag=CreateFrame("Frame",nil,overlay); diag:SetPoint("TOPLEFT",14,-42); diag:SetPoint("BOTTOMRIGHT",-14,12)
    diagText=txt(diag,nil,light); diagText:SetPoint("TOPLEFT",3,-6); diagText:SetPoint("TOPRIGHT",-3,-6); diagText:SetJustifyV("TOP"); diagText:SetWordWrap(true)
    local reportB=button(diag,"Сформировать отчёт",180,25,function()
        local report=M.report(); edit:SetText(report); edit:SetHeight(math.max(100, (select(2,report:gsub("\n",""))+1)*18+100)); reportScroll:Show(); if logText then logText:Hide() end; edit:SetFocus(); edit:HighlightText(); reportScroll:SetVerticalScroll(0)
    end); reportB:SetPoint("TOPLEFT",3,-153)
    local help=txt(diag,"small",muted); help:SetPoint("LEFT",reportB,"RIGHT",8,0); help:SetText("Ctrl+C / Cmd+C — скопировать выделенный текст")
    reportScroll=CreateFrame("ScrollFrame",nil,diag,"UIPanelScrollFrameTemplate"); reportScroll:SetPoint("TOPLEFT",3,-184); reportScroll:SetPoint("BOTTOMRIGHT",-25,5)
    edit=CreateFrame("EditBox",nil,reportScroll); edit:SetMultiLine(true); edit:SetAutoFocus(false); edit:SetFontObject("ChatFontNormal"); edit:SetWidth(600); edit:SetHeight(100); edit:SetMaxLetters(0); edit:SetScript("OnEscapePressed",function(self) self:ClearFocus() end); reportScroll:SetScrollChild(edit); reportScroll:Hide()
    logText=txt(diag,"small",muted); logText:SetPoint("TOPLEFT",5,-185); logText:SetPoint("TOPRIGHT",-5,-185); logText:SetWordWrap(false); logText:SetJustifyV("TOP")
    diag:Hide()
    settings=CreateFrame("Frame",nil,overlay); settings:SetPoint("TOPLEFT",14,-42); settings:SetPoint("BOTTOMRIGHT",-14,12)
    local st=txt(settings,"large",gold); st:SetPoint("TOPLEFT",4,-3); st:SetText("Настройки Party Sync")
    local defs={{"enabled","Групповая синхронизация"},{"showMembers","Показывать статусы других участников"},{"hideDone","Скрывать задания, сданные всеми"},{"attention","Только задания, требующие внимания"},{"notifyMissing","Уведомлять об изменении числа невзятых заданий"},{"notifyReady","Уведомлять об изменении готовности"},{"debug","Подробная диагностика в чате"}}
    for i,d in ipairs(defs) do checks[#checks+1]=check(settings,d[1],d[2],4,-30-(i-1)*29) end
    local reset=button(settings,"По умолчанию",150,25,function() M.reset(); refreshAt=0 end); reset:SetPoint("TOPLEFT",8,-245)
    local note=txt(settings,"small",muted); note:SetPoint("TOPLEFT",8,-280); note:SetPoint("RIGHT",-8,0); note:SetWordWrap(true); note:SetText("Готовность предварительная: отсутствие в журнале не доказывает доступность задания. Настройки сохраняются при выходе или перезагрузке интерфейса.")
    settings:Hide(); changeMode("group")
end
local function visible(j)
    return j and j:IsVisible() and j.currentView~="home" and j.questLeftPanel and j.questRightPanel and j.questLeftPanel:IsVisible() and j.questRightPanel:IsVisible() and not (j.dungeonMapPanel and j.dungeonMapPanel:IsVisible()) and not (j.routePanel and j.routePanel:IsVisible())
end
local function redraw()
    for _,b in ipairs(checks) do b:SetChecked(M.cfg[b.key]) end
    if mode=="settings" then return end
    if mode=="diag" then
        local d=M.diagnostics(); local c=d.counters; local lines={"Канал: "..d.channel.."    Префикс: "..(d.registered and "OK" or "ошибка").."    Версия: "..M.version,"TX: "..c.sent.."    RX: "..c.received.."    Отказы: "..c.failed.."    Ошибки: "..c.errors.."    Очередь: "..d.queued,"Последняя отправка: "..d.last.."    Ограничение чата: "..(d.lockdown and "да" or "не обнаружено"),"Фракция: "..(M.faction() or "—").."    UI: "..(M.uiStatus or "—")}
        for _,m in ipairs(M.roster()) do local s,v=M.peer(m); lines[#lines+1]=m.name.." — "..s.." / "..v end
        diagText:SetText(table.concat(lines,"\n")); if not reportScroll:IsShown() then local recent={"Последние события:"}; for i=math.max(1,#d.log-5),#d.log do recent[#recent+1]=d.log[i] end; logText:SetText(table.concat(recent,"\n")); logText:Show() end; edit:SetWidth(math.max(100,reportScroll:GetWidth()-10)); return
    end
    local r,miss,u,connected,n=M.summary(); summary:SetText("Подготовка по известным данным: "..r.." / "..n.."     |     Связь: "..connected.." / "..n)
    sub:SetText((M.faction()=="Horde" and "Орда" or M.faction()=="Alliance" and "Альянс" or "Фракция неизвестна").." + общие  •  Не взято: "..miss.."  •  Неясные данные у игроков: "..u..(M.truncated and "  •  Список ограничен" or "")..(not M.cfg.enabled and "  •  Синхронизация выключена" or "")..(M.diagnostics().lockdown and "  •  Чат ограничен" or ""))
    barFill:SetWidth(math.max(1,group.bar:GetWidth()*(n>0 and r/n or 0)))
    local members=M.roster(); local shown={}; for i,m in ipairs(members) do if i==1 or M.cfg.showMembers then shown[#shown+1]=m end end
    local width=math.max(100,scroll:GetWidth()); local col=math.min(88,math.max(43,math.floor((width-210)/math.max(1,#shown))))
    local nameWidth=math.max(70,width-72-col*#shown-7); content:SetWidth(width)
    for i,h in ipairs(headers) do local m=shown[i]; h:SetShown(m~=nil); if m then
        h:ClearAllPoints(); h:SetPoint("LEFT",nameWidth+(i-1)*col+5,0); h:SetWidth(col-2); h.name:SetText(m.name); h.name:SetTextColor(classColor(m)); local s=M.peer(m); h.status:SetText(s=="На связи" and "OK" or s=="Вы" and "Вы" or s=="Не обнаружен" and "?" or s=="Устарело" and "~" or s=="Несовместим" and "!" or "-")
    end end
    local count=0
    for _,q in ipairs(M.quests()) do
        local done,attention=#members>0,false
        for _,m in ipairs(members) do local s=M.state(m,q).s; if s~="D" then done=false end; if s~="D" and s~="X" then attention=true end end
        if (not M.cfg.hideDone or not done) and (not M.cfg.attention or attention) then
            count=count+1; local row=rows[count]; if not row then row=makeRow(); rows[count]=row end
            row.quest=q; row:ClearAllPoints(); row:SetPoint("TOPLEFT",content,"TOPLEFT",0,-(count-1)*34); row:SetWidth(width); row.title:SetWidth(nameWidth); row.name:SetText(M.name(q)..(M.inside(q,M.selected()) and " [внутри]" or "")); row:Show()
            for i,cell in ipairs(row.cells) do local m=shown[i]; cell:SetShown(m~=nil); cell.member,cell.quest=m,q
                if m then local s=M.state(m,q); local v=C[s.s] or C.U; cell:ClearAllPoints(); cell:SetPoint("LEFT",row,"LEFT",nameWidth+(i-1)*col+5,0); cell:SetWidth(col-2); cell.mark:SetText(v[1]); cell.mark:SetTextColor(v[2],v[3],v[4]); local a,b=(s.p or ""):match("^%d+:(%d+)/(%d+)$"); cell.progress:SetText(a and a.."/"..b or ((s.p or "")~="" and "цели" or "")) end
            end
            row.share:SetEnabled(not not M.canShare(q))
        end
    end
    for i=count+1,#rows do rows[i]:Hide() end
    content:SetHeight(math.max(1,count*34)); empty:SetShown(count==0); empty:SetText(#M.quests()==0 and "Нет заданий вашей фракции и общих заданий" or "Нет заданий по выбранным фильтрам")
    if count*34<scroll:GetHeight() then scroll:SetVerticalScroll(0) end
end
-- Do not depend on original OnShow/OnHide scripts: they may be replaced by
-- FDJ or other addons. Rebind when the actual panels/root change, and retry
-- transient Lua errors without permanently disabling the watcher.
local function closeOverlay()
    opened=false
    if overlay then overlay:Hide() end
    if toggle then toggle:SetText("Группа") end
end
local function detach()
    closeOverlay()
    if toggle then toggle:Hide() end
    root,toggle,overlay,group,diag,settings,rows,headers,scroll,content=nil,nil,nil,nil,nil,nil,nil,nil,nil,nil
    attachedLeft,attachedRight,attachedParent=nil,nil,nil
    diagText,logText,edit,reportScroll,summary,sub,barFill,empty=nil,nil,nil,nil,nil,nil,nil,nil
    currentKey=nil; checks={}; refreshAt=0
end
local function layers(j)
    local level=math.max(j:GetFrameLevel(),j.questLeftPanel:GetFrameLevel(),j.questRightPanel:GetFrameLevel())
    if overlay:GetFrameLevel()~=level+8 then overlay:SetFrameLevel(level+8) end
    if toggle:GetFrameLevel()~=level+12 then toggle:SetFrameLevel(level+12) end
    -- Keep the same strata as the visible original panels, including after
    -- Raise()/theme changes. Descendant UI inherits the overlay strata.
    if j.questRightPanel.GetFrameStrata and toggle.SetFrameStrata then
        local strata=j.questRightPanel:GetFrameStrata()
        if overlay:GetFrameStrata()~=strata then overlay:SetFrameStrata(strata) end
        if toggle:GetFrameStrata()~=strata then toggle:SetFrameStrata(strata) end
    end
end
local function tick()
    if not M.cfg then return end
    local t=GetTime(); if t<at then return end; at=t+.25
    local j=_G.ForeverDungeonJournalFrame
    local parent=j and (j.contentPanel or j)
    if root and (root~=j or attachedLeft~=j.questLeftPanel or attachedRight~=j.questRightPanel or attachedParent~=parent) then detach() end
    if not j or not j.questLeftPanel or not j.questRightPanel then M.uiStatus="waiting for FDJ panels"; return end
    if not root then
        if t<retryAt then return end
        -- Creation can fail partway through (e.g. transient API error). Hide
        -- incomplete UI and try again rather than leaving a broken root.
        local ok=M.guard(create,j)
        if not ok then detach(); failures=failures+1; retryAt=t+math.min(30,3*failures); M.uiStatus="attach failed; retry "..failures; return end
        M.uiStatus="attached"; failures=0
    end
    local show=visible(j)
    if not show then
        if opened then closeOverlay(); GameTooltip:Hide() end
        toggle:Hide(); M.uiStatus="attached; outside quest view"; return
    end
    layers(j)
    toggle:Show(); overlay:SetShown(opened); M.uiStatus="attached; quest view"
    local ns=M.ns(); local key=M.safe(ns and ns.GetSelectedDungeon)
    if key~=currentKey then currentKey=key; M.select(key); if scroll then scroll:SetVerticalScroll(0) end; refreshAt=0
    elseif key then M.select(key,M.single) end -- refresh same page if faction or data source changes
    if opened and t>=refreshAt then refreshAt=t+1; redraw() end
end
watcher:SetScript("OnUpdate",function()
    if GetTime()<retryAt then return end
    if not M.guard(tick) then
        failures=failures+1; retryAt=GetTime()+math.min(10,failures*2)
        M.uiStatus="UI error; retry "..failures
        -- A redraw error must never hide the group button forever. Reattempt
        -- without discarding the user's selection or the current connection.
        refreshAt=0
    elseif root then failures=0 end
end)
