-- SPDX-License-Identifier: GPL-3.0-or-later
local J,C=require 'Json',require 'SessionCore'
local M={}
M.__index=M
function M.new()
    return setmetatable({home='/private/home',temp='/private/tmp',catalog='/cats/test.lrcat',clock=1000,
        files={},dirs={},library={},selected={},dialogs={},answers={},choices={},logs={},queue={},active={},
        nextId=0,commands={},writes=0,privateWrites=0,adds=0,scopes={},sleepTicks=4,
        prefs={pending={},inheritMetadata=true,defaultWriteMode='new_version',keepFailedRequests=true,
            requestRetentionDays=7,bridgeAppPath='/Applications/Bridge.app'}},M)
end
function M:uuid()
    self.nextId=self.nextId+1
    return ('10000000-1111-4111-8111-%012X'):format(self.nextId)
end
function M:photo(path,format)
    local p={path=path,uuid=self:uuid(),format=format or 'RAW',online=true,rating=4,label='Custom',
        keywords={'Animals/Bird'},dateTimeOriginalISO8601='2020-03-04T05:06:07+0530'}
    p.photo=p; p.localId=#self.library+1
    self.library[#self.library+1]=p
    self.files[path]={size=20,mtime=self.clock,text='pixels'}
    return p
end
function M:describe(p)
    local snapshot={}
    for k,v in pairs(p) do snapshot[k]=v end
    return snapshot
end
function M:identity(p) self:visible(p);return p end
function M:selection() return self.noTarget and {} or self.selected end
function M:byUuid(id)
    for _,p in ipairs(self.library) do if C.uuid(p.uuid)==C.uuid(id) then return p end end
end
function M:byPath(path)
    for _,p in ipairs(self.library) do if p.path==path then return p end end
end
function M:family(p)
    local t={}
    for _,other in ipairs(self.library) do if other.path==p.path then t[#t+1]=other end end
    return t
end
function M:photosWithKey() return self.library end
function M:historicalConflict(p,key)
    for _,v in ipairs(self.library) do
        if v~=p and C.raw(v) and C.key(v.key)==key and v.owner==v.uuid then return true end
    end
end
function M:catalogPath() return self.catalog end
function M:photoPath(p) return p.path end
function M:visible(p)
    assert(not self.deferVisibility or not self.gate or p.addedInGate~=self.writes,
        'new photo unavailable before write gate commits')
end
function M:photoUuid(p) self:visible(p); return p.uuid end
function M:sameFile(left,right)
    return self.files[left]~=nil and self.files[left]==self.files[right]
end
function M:privateWrite(fn)
    assert(not self.gate,'nested write'); self.gate='private'; self.privateWrites=self.privateWrites+1
    local ok,err=pcall(fn); self.gate=nil; assert(ok,err)
end
function M:write(fn,timeout)
    assert(not self.gate and not self.locked,'catalog busy or nested write')
    self.gate='write'; self.writes=self.writes+1; self.timeout=timeout
    local ok,err=pcall(fn); self.gate=nil; assert(ok,err)
end
function M:set(p,k,v)
    self:visible(p);assert(self.gate,'outside write gate')
    if self.failField==k then error('injected metadata failure') end
    p[({recipeKey='key',sourceUuid='owner',revision='rev'})[k] or k]=v
end
function M:add(path,source,position)
    assert(self.gate=='write' and not self:byPath(path),'invalid add')
    self.adds=self.adds+1
    local p=self:photo(path,'TIFF'); p.addedInGate=self.writes;p.stack=source; p.position=position or 'above'; return p
end
function M:inherit(p,s)
    self:visible(p)
    assert(self.gate=='write'); p.rating=s.rating;p.label=s.label;p.keywords=s.keywords
end
function M:message(t,d) self.dialogs[#self.dialogs+1]={t,d} end
function M:bezel(t) self:message(t) end
function M:confirm(t,d,yes,no)
    self:message(t,d..' '..yes..' '..no)
    return table.remove(self.answers,1)==true
end
function M:smartChoice(title,details)
    self:message(title,details)
    return table.remove(self.choices,1)
end
function M:allowBusy(pid) return self:confirm('busy '..pid,'','仍然尝试启动','取消') end
function M:now() return self.clock end
function M:utc() return '2020-03-04T00:00:00Z' end
function M:diagnostic(s) self:log(s) end
function M:log(s) self.logs[#self.logs+1]=s end
function M:running(id) return self.active[id] end
function M:markRunning(id,v) self.active[id]=v end
function M:bridgeProcess() return self.live==true end
function M:validApp() return self.invalid~=true,'mock bundle' end
function M:privateRoot(p)
    if p==self.badRoot then return false end
    self.dirs[p]=true; return true
end
function M:temporaryRoot() return '/private/tmp/spk-lr-abc123' end
function M:exclusiveDir(p)
    if self.dirs[p] then return false end
    self.dirs[p]=true; return true
end
function M:safeDir(p) return self.dirs[p]==true end
function M:read(p) return self.files[p] and self.files[p].text end
function M:stat(p)
    if self.dirs[p] then return {mtime=1000} end
    if self.files[p] then return {size=self.files[p].size,mtime=self.files[p].mtime} end
end
function M:isFile(p) return self.files[p]~=nil end
function M:writable(p) return p~=self.readOnlyPath end
function M:atomic(p,text)
    assert(not self.failRename,'rename failed')
    self.files[p]={text=text,size=#text,mtime=self.clock}
end
function M:remove(dir)
    self.dirs[dir]=nil
    for p in pairs(self.files) do if p:sub(1,#dir+1)==dir..'/' then self.files[p]=nil end end
end
function M:entries(dir)
    local t={}
    for _,map in ipairs{self.dirs,self.files} do
        for p in pairs(map) do if C.dir(p)==dir then t[#t+1]=p end end
    end
    return t
end
function M:async(fn) self.queue[#self.queue+1]=coroutine.create(fn) end
function M:sleep() coroutine.yield() end
function M:protect(fn)
    local co=coroutine.create(fn)
    while true do
        local ok,v=coroutine.resume(co)
        if not ok or coroutine.status(co)=='dead' then return ok,v end
        coroutine.yield()
    end
end
function M:drain()
    for _=1,1000 do
        local co=table.remove(self.queue,1)
        if not co then return end
        local ok,err=coroutine.resume(co); assert(ok,err)
        self.clock=self.clock+0.3
        if coroutine.status(co)~='dead' then self.queue[#self.queue+1]=co end
    end
    error('mock scheduler did not finish')
end
function M:scope()
    local s={cancel=#self.scopes==0 and self.cancelFirst}
    function s:setCaption(t) self.caption=t end
    function s:isCanceled() return self.cancel end
    function s:done() self.closed=true end
    self.scopes[#self.scopes+1]=s
    return s
end
function M.fake_bridge(m,manifest)
    assert(m.version==1 and C.uuid(m.sessionId) and m.resultPath==C.dir(manifest)..'/result.json')
    assert((m.mode=='develop' or m.mode=='re_edit') and J.isArray(m.items) and #m.items>0)
    assert(C.leaf(manifest)=='session.json' and m.recipeStoreDir:sub(1,1)=='/')
    local validMode={new_version=true,overwrite=true}
    assert(not m.defaultWriteMode or validMode[m.defaultWriteMode])
    local keys,ids,targets,originals={},{},{},{}
    for _,item in ipairs(m.items) do originals[item.rawPath]=true end
    for _,i in ipairs(m.items) do
        local key=C.key(i.recipeKey)
        assert(key and not keys[key] and not ids[i.itemId] and type(i.itemId)=='string' and i.itemId~='')
        assert(type(i.lrPhotoUuid)=='string' and i.lrPhotoUuid~='' and i.rawPath:sub(1,1)=='/')
        assert(C.capture(i.dateTimeOriginal)==i.dateTimeOriginal and i.dateTimeOriginal:match('T%d%d:%d%d:%d%d'))
        assert(m.mode~='re_edit' or C.uuid(i.revision))
        assert(not i.defaultWriteMode or validMode[i.defaultWriteMode])
        if (i.defaultWriteMode or m.defaultWriteMode)=='overwrite' then assert(i.existingTiffPath) end
        assert(type(i.newTiffPath)=='string')
        for _,target in ipairs{i.newTiffPath,i.existingTiffPath} do
            assert(target:sub(1,1)=='/' and target:lower():match('%.tiff?$') and not originals[target])
        end
        if i.existingTiffPath then assert(not targets[i.existingTiffPath]);targets[i.existingTiffPath]=true end
        keys[key],ids[i.itemId]=true,true
    end
end
function M:execute(cmd)
    assert(not self.gate,'process launched inside catalog write')
    self.commands[#self.commands+1]=cmd
    local _,p=next(self.prefs.pending)
    local path=p.dir..'/session.json'
    local m=J.decode(self:read(path))
    M.fake_bridge(m,path); self.manifest=m; self.pending=p
    for _=1,self.sleepTicks do self:sleep() end
    local rows=J.array()
    for _,item in ipairs(m.items) do
        local mode=item.defaultWriteMode
        local out=mode=='overwrite' and item.existingTiffPath or item.newTiffPath
        local suffix=1
        while mode=='new_version' and self:isFile(out) do
            suffix=suffix+1
            out=item.newTiffPath:gsub('%.tif$','-'..suffix..'.tif')
        end
        rows[#rows+1]={itemId=item.itemId,recipeKey=item.recipeKey,rawPath=item.rawPath,status='saved',
            revision=self:uuid(),outputPath=out,writeMode=mode,decoder='system',
            summary={film='F',paper='P',filmEdgeFormat='135'}}
        self:atomic(out,'new pixels')
    end
    local r={version=1,sessionId=m.sessionId,status='completed',outputs=rows}
    if self.onReturn then self:onReturn(m,r,p) end
    if not self.noResult then self:atomic(m.resultPath,J.encode(r)) end
    return self.exitCode or 0
end
return M
