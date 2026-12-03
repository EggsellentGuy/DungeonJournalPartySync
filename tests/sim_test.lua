local t=0; local clients={}; local inbox={}; local blocked=false
local function mock(name,other)
 local env=setmetatable({},{__index=_G}); env._G=env; env.SlashCmdList={}; env.GetTime=function() return t end; env.print=function(...) end
 env.IsInRaid=function()return false end; env.IsInGroup=function()return other~=nil end; env.UnitFullName=function(u) if u=='player' then return name,'Realm' elseif u=='party1' and other then return other,'Realm' end end
 env.UnitClass=function()return 'Priest','PRIEST' end; env.UnitFactionGroup=function()return 'Horde' end; env.UnitLevel=function()return 20 end; env.InCombatLockdown=function()return false end
 local quests={{id=1,name='Quest A',faction='Both',requires=1},{id=2,name='Quest B',faction='Alliance',requires=1},{id=3,name='Quest C',faction='Horde',requires=30},{id=4,name='Quest D',faction='Horde',repeatable=true},{id=5,name='Quest E',faction='Horde',startsInDungeon=true}}
 for i=6,40 do quests[#quests+1]={id=i,name='Quest '..i,faction='Both'} end
 env.ForeverDungeonJournal_NS={DB={Dungeon={quests=quests}},GetSelectedDungeon=function()return 'Dungeon' end,IsQuestShareableNow=function()return true end,ShareQuestByID=function(id)env.shared=id end}
 local state={}; env.C_QuestLog={IsOnQuest=function(id)return state[id]=='A' or state[id]=='P' or state[id]=='C' end,IsComplete=function(id)return state[id]=='C' end,IsQuestFlaggedCompleted=function(id)return state[id]=='D' end,IsPushableQuest=function()return true end,GetQuestObjectives=function(id)return {{numFulfilled=state[id]=='P' and 3 or 0,numRequired=5,text='Goal'},{numFulfilled=1,numRequired=1,text='Goal2'}} end}
 env.C_ChatInfo={RegisterAddonMessagePrefix=function()return 0 end,SendAddonMessage=function(p,msg,ch) assert(#msg<=230); if blocked then return 7 end; inbox[#inbox+1]={sender=name,p=p,msg=msg,ch=ch};return 0 end}
 local frames={}; env.CreateFrame=function() local f={}; function f:RegisterEvent()end; function f:SetScript(k,v)self[k]=v end; frames[#frames+1]=f;return f end
 local m={}; assert(loadfile('Core.lua','t',env))('DungeonJournalPartySync',m)
 local c={env=env,m=m,frames=frames,state=state,name=name,quests=quests}; clients[#clients+1]=c; frames[1].OnEvent(frames[1],'PLAYER_LOGIN'); return c
end
local function advance(sec)
 for i=1,math.ceil(sec/.1) do t=t+.1; for _,c in ipairs(clients) do c.frames[1].OnUpdate() end
 local pending=inbox; inbox={}; for _,p in ipairs(pending) do for _,c in ipairs(clients) do if c.name~=p.sender then c.frames[1].OnEvent(c.frames[1],'CHAT_MSG_ADDON',p.p,p.msg,p.ch,p.sender..'-Realm') end end end end
end
local a,b=mock('Alice','Bob'),mock('Bob','Alice'); a.m.select('Dungeon'); b.m.select('Dungeon'); advance(18)
local function remote(c,id) return c.m.state(c.m.roster()[2],c.quests[id]) end
assert(a.m.peer(a.m.roster()[2])=='На связи'); assert(remote(a,1).s=='N'); assert(#a.m.quests()==39 and #b.m.quests()==39); assert(remote(a,2).s=='U'); assert(remote(a,3).s=='X'); assert(remote(a,40).s=='N')
b.state[5]='D'; b.frames[1].OnEvent(b.frames[1],'QUEST_TURNED_IN'); advance(5); assert(remote(a,5).s=='D' and remote(b,5).s=='N')
b.state[1]='P'; b.frames[1].OnEvent(b.frames[1],'QUEST_LOG_UPDATE'); advance(5); assert(remote(a,1).s=='P' and remote(a,1).p=='1:3/5,2:1/1')
b.state[1]='C'; b.frames[1].OnEvent(b.frames[1],'QUEST_LOG_UPDATE'); advance(5); assert(remote(a,1).s=='C')
b.state[1]='D'; b.frames[1].OnEvent(b.frames[1],'QUEST_TURNED_IN'); advance(5); assert(remote(a,1).s=='D')
b.state[4]='D'; b.frames[1].OnEvent(b.frames[1],'QUEST_TURNED_IN'); advance(5); assert(remote(a,4).s=='R')
a.state[1]='A'; a.m.share(a.quests[1]); assert(a.env.shared==1)
blocked=true; advance(110); assert(remote(a,1).s=='T'); blocked=false; a.m.sync(); b.m.sync(); advance(20); assert(remote(a,1).s=='D')
a.m.set('enabled',false); assert(remote(a,1).s=='B'); a.m.set('enabled',true); advance(20); assert(remote(a,1).s=='D')
for _,c in ipairs(clients) do assert(c.m.diagnostics().counters.errors==0,c.m.report()); assert(c.m.diagnostics().counters.received>0); print(c.name,c.m.diagnostics().counters.sent,c.m.diagnostics().counters.received) end
print('PASS: 39/40 faction-filtered IDs, distinct completion histories, progress, completion, repeatable, share, stale, recovery, toggle')
