-- SPDX-License-Identifier: GPL-3.0-or-later
local Core, Json = require 'SessionCore', require 'Json'
local S = {}
S.__index = S
function S.new(a)
    return setmetatable({a=a, support=a.home..'/Library/Application Support/SpektraLRBridge'},S)
end
function S:roots()
    local roots={self.support..'/lr-requests',self.a.temp..'/SpektraLRBridge-requests'}
    local fallback=self.a.prefs.fallbackRoot
    if type(fallback)=='string' and fallback:match('^/private/tmp/spk%-lr%-%w%w%w%w%w%w$') then
        roots[3]=fallback
    end
    return roots
end
function S:root()
    local a=self.a
    for i,path in ipairs(self:roots()) do
        if Core.ascii(path) then
            local ok,usable=a:protect(function()
                if i==3 then return a:safeDir(path) end
                return a:privateRoot(path)
            end)
            if ok and usable then return path end
        end
    end
    local path=a:temporaryRoot()
    assert(Core.ascii(path) and a:privateRoot(path),'无法建立私有 ASCII 请求目录')
    a.prefs.fallbackRoot=path
    return path
end
function S:lock()
    local ok,text=self.a:protect(function() return self.a:read(self.support..'/active.lock') end)
    if ok then return Core.lock(text) end
end
function S:document(path)
    local data=self.a:read(path)
    if data then return Json.decode(data) end
end
function S:recipe(key,rev)
    key,rev=assert(Core.key(key)),assert(Core.uuid(rev))
    local doc=self:document(self.support..'/recipes/'..key..'/'..rev..'.json')
    if doc and doc.bridgeSchema==1 and Core.key(doc.recipeKey)==key and Core.uuid(doc.revision)==rev then return doc end
end
-- Lightroom preferences only observe reassignment of the top-level value.
function S:remember(p,remove)
    local nextIndex={}
    for id,v in pairs(self.a.prefs.pending or {}) do nextIndex[id]=v end
    if remove then nextIndex[p.id]=nil else nextIndex[p.id]=p end
    self.a.prefs.pending=nextIndex
end
function S:create(mode,items,targets,catalogPath)
    local a=self.a
    local id=assert(Core.uuid(a:uuid()))
    local dir=self:root()..'/'..id
    assert(a:exclusiveDir(dir),'Cannot create fresh request directory')
    local m={version=1,sessionId=id,mode=mode,items=Json.array(items),recipeStoreDir=self.support..'/recipes',
        resultPath=dir..'/result.json',defaultWriteMode=mode=='develop' and 'new_version' or a.prefs.defaultWriteMode}
    local p={id=id,dir=dir,catalogPath=catalogPath or a:catalogPath(),launchedAt=a:now(),launchedAtUtc=a:utc(),snapshots={},added={},targets=targets or {}}
    local written,err=a:protect(function()
        for _,item in ipairs(items) do
            if item.existingTiffPath then p.snapshots[item.itemId]=a:stat(item.existingTiffPath) end
        end
        a:atomic(dir..'/session.json',Json.encode(m))
    end)
    if not written then
        local removed,why=a:protect(function() a:remove(dir) end)
        if not removed then a:diagnostic(tostring(why)) end
        error(err)
    end
    self:remember(p)
    return p,m
end
function S:finish(p,failed)
    self:remember(p,true)
    local ok,err=self.a:protect(function()
        if failed and not self.a.prefs.keepFailedRequests then
            self.a:remove(p.dir)
        elseif not self.a:isFile(p.dir..'/consumed') then
            self.a:atomic(p.dir..'/consumed',failed and 'archived' or 'done')
        end
    end)
    if not ok then self.a:diagnostic(tostring(err)) end
end
function S:clean()
    local a=self.a
    local function attempt(fn)
        local ok,err=a:protect(fn)
        if not ok then a:diagnostic('清理旧请求失败：'..tostring(err)) end
    end
    local cutoff=a:now()-86400*a.prefs.requestRetentionDays
    for _,root in ipairs(self:roots()) do
        attempt(function()
            if not Core.ascii(root) or not a:safeDir(root) then return end
            for _,dir in ipairs(a:entries(root)) do
                attempt(function()
                    local id=Core.leaf(dir)
                    if Core.dir(dir)~=root or Core.uuid(id)~=id or a.prefs.pending[id] or not a:safeDir(dir) then return end
                    local stamp=a:stat(dir..'/consumed') or a:stat(dir)
                    if stamp and stamp.mtime<cutoff then a:remove(dir) end
                end)
            end
        end)
    end
end
return S
