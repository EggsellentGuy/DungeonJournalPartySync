local t=0; local objects={}; local env=setmetatable({},{__index=_G}); env._G=env; env.unpack=table.unpack; env.SlashCmdList={}; env.GetTime=function()return t end; env.print=function(...) end
local methods={}
function methods:SetScript(k,v)self.scripts[k]=v end
function methods:HookScript(k,v)self.scripts[k]=v end
function methods:SetShown(v)self.shown=v end
function methods:Show()self.shown=true end
function methods:Hide()self.shown=false end
function methods:IsShown()return self.shown end
function methods:IsVisible()return self.shown and (not self.parent or self.parent:IsVisible()) end
function methods:SetWidth(w)self.w=w end
function methods:SetHeight(h)self.h=h end
function methods:SetSize(w,h)self.w=w;self.h=h end
function methods:GetWidth()return self.w or 720 end
function methods:GetHeight()return self.h or 280 end
function methods:GetFrameLevel()return self.level or 1 end
function methods:SetFrameLevel(l)self.level=l end
function methods:GetFrameStrata()return self.strata or 'MEDIUM' end
function methods:SetFrameStrata(s)self.strata=s end
function methods:SetText(s)self.text=s end
function methods:GetText()return self.text end
function methods:SetChecked(v)self.checked=v end
function methods:GetChecked()return self.checked end
function methods:SetEnabled(v)self.enabled=v end
local function obj(parent)
 local o={parent=parent,scripts={},shown=true}; setmetatable(o,{__index=methods}); objects[#objects+1]=o;return o
end
function methods:CreateTexture()return obj(self) end
function methods:CreateFontString()return obj(self) end
for _,k in ipairs({'SetPoint','ClearAllPoints','SetAllPoints','SetBackdrop','SetBackdropColor','SetBackdropBorderColor','SetTextColor','SetColorTexture','SetJustifyH','SetJustifyV','SetWordWrap','EnableMouse','SetScrollChild','SetVerticalScroll','SetMultiLine','SetAutoFocus','SetFontObject','SetMaxLetters','ClearFocus','SetFocus','HighlightText','RegisterEvent','SetOwner','AddLine'}) do methods[k]=function()end end
env.CreateFrame=function(_,_,parent)return obj(parent)end;env.GameTooltip=obj(nil)
env.IsInRaid=function()return false end;env.IsInGroup=function()return true end;env.UnitFullName=function(u)return ({player='Player',party1='Friend1',party2='Friend2',party3='Friend3',party4='Friend4'})[u],'Realm' end;env.UnitClass=function()return 'Priest','PRIEST' end;local faction='Horde';env.UnitFactionGroup=function()return faction end;env.UnitLevel=function()return 20 end;env.InCombatLockdown=function()return false end
env.C_QuestLog={IsOnQuest=function(id)return id==1 end,IsComplete=function()return false end,IsQuestFlaggedCompleted=function()return false end,IsPushableQuest=function()return true end,GetQuestObjectives=function()return {{numFulfilled=2,numRequired=3,text='Goal'}} end}; env.C_ChatInfo={RegisterAddonMessagePrefix=function()return 0 end,SendAddonMessage=function()return 0 end}
local j=obj(nil);j.currentView='dungeon';j.contentPanel=obj(j);j.questLeftPanel=obj(j.contentPanel);j.questRightPanel=obj(j.contentPanel);j.dungeonMapPanel=obj(j.contentPanel);j.dungeonMapPanel:Hide();env.ForeverDungeonJournalFrame=j
local key='D1';env.ForeverDungeonJournal_NS={DB={D1={quests={{id=1,name='Quest 1',faction='Both'},{id=2,name='Quest 2',faction='Neutral'},{id=4,name='Horde',faction='Horde'},{id=5,name='Alliance',faction='Alliance'}}},D2={quests={{id=3,name='Quest 3',faction='Both'}}}},GetSelectedDungeon=function()return key end,IsQuestShareableNow=function()return true end,ShareQuestByID=function(id)env.shared=id end}
local m={};assert(loadfile('Core.lua','t',env))('DJPS',m);local core=objects[#objects];core.scripts.OnEvent(core,'PLAYER_LOGIN');assert(loadfile('PartyUI.lua','t',env))('DJPS',m);local ui=objects[#objects]
local function tick()t=t+2;core.scripts.OnUpdate();ui.scripts.OnUpdate()end
local function click(label)for _,o in ipairs(objects) do if o.text==label and o.scripts.OnClick and o:IsVisible() then o.scripts.OnClick(o);return o end end;error('No visible button '..label)end
tick();assert(#m.quests()==3 and m.quests()[3].id==4);assert(#m.roster()==5);click('Группа');tick();click('Обновить');tick();click('Обмен');assert(env.shared==1);click('Диагностика');tick();click('Сформировать отчёт');tick();click('Настройки');tick();click('По умолчанию');tick();click('Настройки');tick();key='D2';tick();assert(#m.quests()==1 and m.quests()[1].id==3);click('Мои задания');tick();j.dungeonMapPanel:Show();tick();j.dungeonMapPanel:Hide();tick();click('Группа');tick();assert(m.diagnostics().counters.errors==0,m.report());print('PASS: simulated UI creation, five columns, group toggle, refresh, share, diagnostic report, settings, dungeon switch, map visibility')

-- Recovery after view switches, original layer changes, replaced panels and root.
click('Мои задания');tick();key='D1';tick();assert(#m.quests()==3)
faction='Alliance';tick();assert(#m.quests()==3 and m.quests()[3].id==5)
faction=nil;tick();assert(#m.quests()==2);faction='Horde';tick();assert(m.quests()[3].id==4)
local button=click('Группа');tick();click('Мои задания');tick();j.questRightPanel:SetFrameLevel(50);j.questRightPanel:SetFrameStrata('HIGH');tick();assert(button:GetFrameLevel()==62 and button:GetFrameStrata()=='HIGH')
local old=button;j.questRightPanel=obj(j.contentPanel);tick();assert(not old:IsShown());button=click('Группа');tick();click('Мои задания');tick();assert(button~=old)
local oldRoot=j;j=obj(nil);j.currentView='dungeon';j.contentPanel=obj(j);j.questLeftPanel=obj(j.contentPanel);j.questRightPanel=obj(j.contentPanel);env.ForeverDungeonJournalFrame=j;tick();assert(not button:IsShown());button=click('Группа');tick();click('Мои задания');tick()
-- Four transient errors (old implementation permanently disabled after three).
local saved=j.questLeftPanel.IsVisible;j.questLeftPanel.IsVisible=function()error('transient test')end
for i=1,35 do tick()end
assert(m.diagnostics().counters.errors>=4);j.questLeftPanel.IsVisible=saved
for i=1,8 do tick()end
click('Группа');tick();click('Мои задания');tick();assert(m.uiStatus=='attached; quest view')
-- Fail after allocating the button during attachment; should clean and retry.
local originalCreate=env.CreateFrame;local failOnce=true
j.questRightPanel=obj(j.contentPanel)
env.CreateFrame=function(kind,_,parent)if kind=='Frame' and failOnce then failOnce=false;error('transient creation')end;return originalCreate(kind,_,parent)end
tick();assert(m.uiStatus:match('attach failed'));for i=1,4 do tick()end
click('Группа');tick();click('Мои задания');tick();assert(m.uiStatus=='attached; quest view')
-- Roster event must not hide the UI.
core.scripts.OnEvent(core,'GROUP_ROSTER_UPDATE');tick();click('Группа');tick();assert(m.uiStatus=='attached; quest view')
print('PASS: Horde/Alliance/Neutral/Both, layer changes, panel/root replacement, retry after repeated errors and partial creation, roster change')
