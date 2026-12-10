-- SPDX-License-Identifier: GPL-3.0-or-later
local C, J, Store = require 'SessionCore', require 'Json', require 'RequestStore'
local B={}
B.__index=B
function B.new(a) return setmetatable({a=a,store=Store.new(a)},B) end
local function pathOf(p) return p.path or '(unknown path)' end
local function reason(p)
    if not p.online then
        return pathOf(p)..(p.smart and '：仅有智能预览，请接回原卷。' or '：原件离线或不可读。')
    end
end
function B:source(d)
    local a,key=self.a,C.key(d.key)
    if d.format~='TIFF' or not (key and C.uuid(d.owner) and C.uuid(d.rev)) then
        return nil,'衍生 TIFF 缺少完整来源或修订信息'
    end
    local photo=a:byUuid(d.owner)
    if photo then
        local p=a:describe(photo)
        if C.sourceMatch(p,key) then return p end
        return nil,'来源 UUID 对应的配方身份不符'
    end
    local ok,doc=a:protect(function() return self.store:recipe(key,d.rev) end)
    if not ok or not doc or type(doc.source)~='table' or type(doc.source.rawPath)~='string'
        or not C.uuid(doc.source.lrPhotoUuid) then return nil,'无法从指定修订确定来源' end
    local master=a:byPath(doc.source.rawPath)
    local matches={}
    local candidates=master and a:family(master) or a:photosWithKey()
    local recorded
    for _,candidate in ipairs(candidates) do
        local p=a:describe(candidate)
        local name=doc.source.virtualCopyName
        if C.sourceMatch(p,key) and C.uuid(p.owner)==C.uuid(p.uuid)
            and (p.copy or '')==(type(name)=='string' and name or '') then
            matches[#matches+1]=p
            if C.uuid(p.uuid)==C.uuid(doc.source.lrPhotoUuid) then recorded=p end
        end
    end
    -- Overwrite preserves the TIFF's original sourceUuid, while its newer recipe
    -- can record the UUID of a uniquely reconnected source.
    if recorded then return recorded end
    if #matches==1 then return matches[1] end
    return nil,'原图已移位或存在多个虚拟副本，请核实来源'
end

function B:prepare(mode)
    local a=self.a
    local selected=a:selection()
    if #selected==0 then a:message('请先选择照片'); return end
    local raws,derivatives,issues,groups={},{},{},{}
    for _,photo in ipairs(selected) do
        local p=a:describe(photo)
        local category=C.category(p)
        if category=='re_edit' then
            derivatives[#derivatives+1]=p
            local key=C.key(p.key)
            if key then
                groups[key]=groups[key] or {}
                table.insert(groups[key],pathOf(p))
            end
        elseif category=='develop' then raws[#raws+1]=p
        else issues[#issues+1]=pathOf(p)..'：非 RAW/DNG，已跳过' end
    end
    local develop=mode=='develop'
    if develop and #derivatives==#selected then
        a:message('这些是已生成的 Spectral Film Simulation 衍生图，请改用 Re-edit in Spectral Film Simulation...'); return
    elseif mode=='re_edit' and #derivatives==0 then
        a:message('请选择 Spectral Film Simulation 衍生图。处理原 RAW 请改用 Develop in Spectral Film Simulation (RAW)...'); return
    end
    local function validate(candidates,develop)
        local jobs={}
        for _,p in ipairs(candidates) do
            local source,err=p,reason(p)
            if not develop and not err then
                local group=groups[C.key(p.key)]
                if group and #group>1 then err='相同配方请每次只选一张衍生图，分次 Re-edit'
                else source,err=self:source(p) end
            end
            if source and not err then err=reason(source) end
            if not err and not C.uuid(source.uuid) then err='原图缺少 Lightroom UUID' end
            if not err then
                local date,inferred
                for _,field in ipairs({'dateTimeOriginalISO8601','dateTimeDigitizedISO8601','dateTimeISO8601'}) do
                    if source[field] and source[field]~='' then
                        date,inferred=C.capture(source[field],a.offset)
                        break
                    end
                end
                local dir=C.dir(p.path)
                if not a:writable(dir) then dir=C.dir(source.path) end
                if not date then err='请在 Lightroom 中检查拍摄时间'
                elseif not a:writable(dir) then err='TIFF 输出目录不可写'
                else
                    jobs[#jobs+1]={source=source,inferred=inferred,derivative=not develop and p or nil,
                        date=date,newPath=C.suggestion(source.path,dir)}
                end
            end
            if err then issues[#issues+1]=pathOf(p)..'：'..err end
        end
        return jobs
    end
    if mode=='smart' then
        local rawJobs=validate(raws,true)
        local edits=validate(derivatives,false)
        local details=table.concat(issues,'\n')
        if #rawJobs+#edits==0 then a:message('以下照片无法处理',details); return end
        local title=('可处理原 RAW %d 张，可重编辑衍生 TIFF %d 张，无法处理 %d 张。'):format(#rawJobs,#edits,#issues)
        if #rawJobs>0 and #edits>0 then
            local choice=a:smartChoice(title,details)
            if choice=='ok' then return rawJobs,'develop' end
            if choice=='other' then return edits,'re_edit' end
            return
        end
        develop=#rawJobs>0
        if #issues>0 and not a:confirm(title,details,develop and '只处理原 RAW' or '只重编辑衍生 TIFF','取消') then return end
        return develop and rawJobs or edits,develop and 'develop' or 're_edit'
    end
    local jobs=validate(develop and raws or derivatives,develop)
    local details=table.concat(issues,'\n')
    if develop and #derivatives>0 then
        local hint='衍生图将被跳过；如需调整衍生图，请取消并改用 Re-edit in Spectral Film Simulation...'
        if #jobs==0 then
            a:message('没有可处理的原 RAW，衍生图请改用 Re-edit in Spectral Film Simulation...',details)
            return
        end
        details=details=='' and hint or hint..'\n'..details
    end
    local mixed=(develop and #raws>0 and #derivatives>0) or (not develop and #derivatives<#selected)
    if mixed then
        local title=string.format('已选 %d 张原 RAW、%d 张衍生图。',#raws,#derivatives)
        if not a:confirm(title,details,develop and '只处理原 RAW' or '只处理衍生图','取消') then return end
    elseif #issues>0 then a:message('以下照片无法处理',details) end
    if #jobs==0 then return end
    return jobs,mode
end

function B:items(jobs,mode)
    local a,items=self.a,{}
    local claimed={}
    -- Reserve witnessed owners first, even when a clone precedes its master in the selection.
    local owners={}
    for _,job in ipairs(jobs) do
        local p=job.source
        local key=C.key(p.key)
        if key and C.uuid(p.owner)==C.uuid(p.uuid) then
            local prior=owners[key]
            if not prior or (p.localId and prior.localId and p.localId<prior.localId) then
                owners[key]=p
                claimed[key]=p.uuid
            end
        end
    end
    local function build()
        if mode=='develop' then
            for _,job in ipairs(jobs) do
                local p=job.source
                local now=a:describe(p.photo)
                assert(now.uuid==p.uuid and now.path==p.path and now.format==p.format
                    and (not now.rev or now.rev=='') and now.key==p.key and now.owner==p.owner,
                    '所选原 RAW 已变化，请重新选择照片')
            end
        end
        for i,job in ipairs(jobs) do
            local p,d=job.source,job.derivative
            local props=a:identity(p.photo)
            local key=C.key(props.key)
            if not d then
                local clone=props.owner and props.owner~='' and C.uuid(props.owner)~=C.uuid(p.uuid)
                if key and (not props.owner or props.owner=='') and a:historicalConflict(p,key) then clone=true end
                if clone or not key or (claimed[key] and claimed[key]~=p.uuid) then
                    repeat key=C.mint(a:uuid(),function(s) a:log(s) end) until not claimed[key]
                end
                if key~=props.key or props.owner~=C.uuid(p.uuid) then
                    a:set(p.photo,'recipeKey',key); a:set(p.photo,'sourceUuid',C.uuid(p.uuid))
                end
            else
                local current=a:identity(d.photo)
                assert(key==C.key(d.key) and C.key(current.key)==key and C.uuid(current.rev)==C.uuid(d.rev)
                    and C.uuid(current.owner)==C.uuid(d.owner) and a:photoPath(d.photo)==d.path,
                    '所选衍生图已变化，请重新选择后再编辑')
            end
            claimed[key]=p.uuid
            items[i]={itemId=tostring(i),recipeKey=key,lrPhotoUuid=C.uuid(p.uuid),rawPath=p.path,
                dateTimeOriginal=job.date,virtualCopyName=p.copy,newTiffPath=job.newPath,
                defaultWriteMode=d and a.prefs.defaultWriteMode or 'new_version',
                existingTiffPath=d and d.path,revision=d and C.uuid(d.rev)}
        end
    end
    if mode=='develop' then a:privateWrite(build) else build() end
    return items
end

local function sameRevision(a,b) return C.uuid(a) and C.uuid(a)==C.uuid(b) end
function B:samePath(left,right)
    return C.samePath(left,right,function(x,y) return self.a:sameFile(x,y) end)
end

function B:apply(p,m,result,timeout,recovery)
    local a=self.a
    local valid,byId=a:protect(function()
        return C.result(m,result,function(x,y) return a:sameFile(x,y) end)
    end)
    if not valid then
        a:diagnostic(tostring(byId))
        if not recovery then self.store:finish(p,true) end
        a:message('桥接结果校验失败',C.errorText(byId,'请核对请求和结果文件。')..'\n请求目录：'..p.dir)
        return false
    end
    local saved,notes,failed={},{},{}
    local hasNew=false
    for _,row in ipairs(result.outputs) do
        if row.status=='saved' then
            saved[#saved+1]=row
            if row.writeMode=='new_version' then hasNew=true end
        else notes[#notes+1]=row.rawPath..'：桥接未保存。'..row.error end
    end
    local function checkCatalog()
        C.check(a:catalogPath()==p.catalogPath,'Lightroom 目录已切换')
    end
    local function sourceFor(item)
        local source=C.check(a:byUuid(item.lrPhotoUuid),'目录中无法定位原图')
        C.check(C.key(a:identity(source).key)==C.key(item.recipeKey),'原图身份已变化')
        return source
    end
    local function attempt(row,fn)
        local ok,err=a:protect(fn)
        if not ok then
            failed[row.itemId]=true
            a:diagnostic(tostring(err))
            notes[#notes+1]=row.outputPath..' · '..row.revision..'：'..C.errorText(err,'回导失败，请核对 TIFF、原图及目录记录。')
        end
    end
    if hasNew then
        a:write(function()
            checkCatalog()
            for _,row in ipairs(saved) do
                if row.writeMode=='new_version' then attempt(row,function()
                    C.check(a:isFile(row.outputPath),'找不到已发布的 TIFF')
                    if not a:byPath(row.outputPath) then
                        C.check(a:add(row.outputPath,sourceFor(byId[row.itemId])),'无法导入 TIFF')
                        p.added[row.itemId]=row.outputPath
                        self.store:remember(p)
                    end
                end) end
            end
        end,timeout)
    end
    local success,overwritten=0,0
    if #saved>0 then
        a:write(function()
            checkCatalog()
            for _,row in ipairs(saved) do
                if not failed[row.itemId] then attempt(row,function()
                    local item=byId[row.itemId]
                    local overwrite=row.writeMode=='overwrite'
                    local path=overwrite and item.existingTiffPath or row.outputPath
                    C.check(a:isFile(path),'找不到已发布的 TIFF')
                    local target
                    if overwrite and p.targets and p.targets[row.itemId] then
                        target=a:byUuid(p.targets[row.itemId])
                        C.check(target and self:samePath(a:photoPath(target),path),'原衍生图已移动')
                    else target=C.check(a:byPath(path),'未找到已提交的目录照片') end
                    local existing=a:identity(target)
                    if sameRevision(existing.rev,row.revision) and C.key(existing.key)==C.key(item.recipeKey)
                        and (overwrite or C.uuid(existing.owner)==C.uuid(item.lrPhotoUuid)) then return end
                    local source
                    if overwrite then
                        C.check(C.key(existing.key)==C.key(item.recipeKey) and sameRevision(existing.rev,item.revision),
                            '目录记录已变化，请人工核对')
                    else
                        -- Earlier 0.3 builds recorded a catalog UUID instead of the published path.
                        local added=p.added[row.itemId]
                        C.check((added==path or (C.uuid(added) and sameRevision(added,a:photoUuid(target))))
                            and (not existing.rev or existing.rev=='')
                            and (not existing.key or C.key(existing.key)==C.key(item.recipeKey))
                            and (not existing.owner or C.uuid(existing.owner)==C.uuid(item.lrPhotoUuid)),
                            '输出已属其他目录记录或较新修订')
                        source=sourceFor(item)
                        a:set(target,'recipeKey',C.key(item.recipeKey))
                        a:set(target,'sourceUuid',C.uuid(item.lrPhotoUuid))
                    end
                    for _,field in ipairs({'film','paper','filmEdgeFormat'}) do a:set(target,field,row.summary[field]) end
                    if source and a.prefs.inheritMetadata then a:inherit(target,source) end
                    a:set(target,'revision',C.uuid(row.revision))
                end) end
                if not failed[row.itemId] then
                    success=success+1
                    if row.writeMode=='overwrite' then overwritten=overwritten+1 end
                end
                if row.warning then notes[#notes+1]='桥接提示：'..row.warning end
            end
        end,timeout)
    end
    if not recovery then
        if next(failed) then
            p.writeFailures=(p.writeFailures or 0)+1
            if p.writeFailures>=3 then
                self.store:finish(p,true)
                notes[#notes+1]='已连续三次回导失败，会话已归档。可按上述路径和修订编号手动核对。'
            else self.store:remember(p) end
        else self.store:finish(p,result.status=='failed' or result.status=='busy' or result.status=='partial') end
    end
    if result.error then notes[#notes+1]='桥接错误：'..result.error end
    local status=({completed='已完成',partial='部分完成',failed='失败',busy='会话忙碌',cancelled='已取消'})[result.status]
    local hint
    if overwritten>0 then
        hint=string.format('%d 张已原地覆盖；如缩略图未刷新，请重建预览或重启 Lightroom Classic',overwritten)
    end
    if #notes==0 and #saved==0 then a:bezel('Spectral Film Simulation '..status)
    elseif #notes==0 then a:bezel(string.format('Spectral Film Simulation · 已回导 %d 张',success)..(hint and ' · '..hint or ''))
    else
        if hint then notes[#notes+1]=hint end
        a:message('Spectral Film Simulation · '..status..' · 已回导 '..success,table.concat(notes,'\n'))
    end
    return not next(failed)
end

function B:interrupted(p,m)
    local a=self.a
    if p.quickFailure then
        a:message('无法启动桥接应用，请检查插件设置')
        self.store:finish(p,true)
        return
    end
    p.recovered=p.recovered or {}
    p.confirmed=p.confirmed or {}
    for _,item in ipairs(m.items) do
        local overwrite=item.defaultWriteMode=='overwrite'
        local old,now=p.snapshots[item.itemId],item.existingTiffPath and a:stat(item.existingTiffPath)
        if p.recovered[item.itemId] then
            -- This row was explicitly reconciled during an earlier recovery.
        elseif overwrite and old and now and old.size==now.size and old.mtime==now.mtime then
            a:message('未发现覆盖目标变动',item.existingTiffPath)
            p.recovered[item.itemId]=true
        else
            local matches={}
            for _,file in ipairs(a:entries(m.recipeStoreDir..'/'..assert(C.key(item.recipeKey)))) do
                local revision=C.uuid(C.leaf(file):match('^(.*)%.json$'))
                if revision then
                    local ok,doc=a:protect(function() return self.store:recipe(item.recipeKey,revision) end)
                    if ok and doc and type(doc.createdAt)=='string' and doc.createdAt>=p.launchedAtUtc
                        and type(doc.output)=='table' and type(doc.output.path)=='string'
                        and doc.output.path:sub(1,1)=='/' and doc.output.path:lower():match('%.tiff?$')
                        and a:isFile(overwrite and item.existingTiffPath or doc.output.path)
                        and (sameRevision(doc.parentRevision,item.revision) or
                            (item.revision==nil and doc.parentRevision==J.null))
                        and ((overwrite and self:samePath(doc.output.path,item.existingTiffPath)) or
                            (not overwrite and doc.source and C.uuid(doc.source.lrPhotoUuid)==C.uuid(item.lrPhotoUuid)
                             and not a:byPath(doc.output.path))) then
                        matches[#matches+1]=doc
                    end
                end
            end
            if #matches==0 or (overwrite and #matches~=1) then
                p.recovered[item.itemId]=true
                a:message('会话中断，请人工核对 TIFF 或改用 New Version 重新编辑',item.rawPath)
            else
                for _,doc in ipairs(matches) do
                    local label=overwrite and '更新目录记录' or '导入'
                    if a:confirm('会话中断，是否'..label..'？',doc.output.path..'\n'..doc.revision..' · '..doc.createdAt,
                            label,overwrite and '暂不修改' or '忽略') then
                        local edit=doc.frameEdit or {}
                        local params,edge=edit.params or {},edit.filmEdge or {}
                        local row={itemId=item.itemId,recipeKey=item.recipeKey,rawPath=item.rawPath,status='saved',
                            writeMode=overwrite and 'overwrite' or 'new_version',outputPath=doc.output.path,revision=doc.revision,
                            summary={film=params.filmStock,paper=params.printStock,filmEdgeFormat=edge.active and edge.format or 'off'}}
                        p.confirmed[#p.confirmed+1]=row
                    end
                end
                p.recovered[item.itemId]=true
            end
        end
    end
    -- Persist the user's decisions before any catalog write. A partially imported TIFF is
    -- already visible by path on retry and would be excluded by a fresh candidate search.
    self.store:remember(p)
    while #p.confirmed>0 do
        local row=p.confirmed[1]
        local result={version=1,sessionId=p.id,status='partial',outputs=J.array{row}}
        if not self:apply(p,m,result,15,true) then
            p.writeFailures=(p.writeFailures or 0)+1
            if p.writeFailures>=3 then
                self.store:finish(p,true)
                a:message('已停止自动重试，请手动核对回导记录',row.outputPath..' · '..row.revision)
            else self.store:remember(p) end
            return
        end
        p.writeFailures=0
        table.remove(p.confirmed,1)
        self.store:remember(p)
    end
    self.store:finish(p,true)
end
function B:consume(p,m,background)
    local a=self.a
    if a:catalogPath()~=p.catalogPath then return end
    local bytes=a:read(m.resultPath)
    if bytes then
        local valid,r=pcall(J.decode,bytes)
        if valid then self:apply(p,m,r,background and 15 or 60)
        else
            self.store:finish(p,true)
            a:diagnostic(tostring(r))
            a:message('桥接结果文件不是有效的 JSON','请核对请求目录：'..p.dir)
        end
    elseif not background then self:interrupted(p,m)
    else a:bezel('Spectral Film Simulation 未返回结果，请在插件管理器中恢复') end
end
function B:abandon()
    local a=self.a
    local offered=false
    local catalog=a:catalogPath()
    for id,p in pairs(a.prefs.pending) do
        if p.catalogPath==catalog and not a:running(id) then
            local lock=self.store:lock()
            if not (lock and C.uuid(lock.sessionId)==id and a:bridgeProcess(lock.pid)) then
                offered=true
                if a:confirm('放弃此待处理会话？',id..'\n只移除待处理登记，已发布的 TIFF 与配方会保留。',
                    '放弃会话','保留') and a:catalogPath()==catalog and not a:running(id) then
                    self.store:remember(p,true)
                end
            end
        end
    end
    if not offered then a:bezel('当前目录没有可以放弃的待处理会话') end
end
function B:recover()
    for id,p in pairs(self.a.prefs.pending) do
        if p.catalogPath==self.a:catalogPath() and not self.a:running(id) then
            local lock=self.store:lock()
            if not (lock and C.uuid(lock.sessionId)==id and self.a:bridgeProcess(lock.pid)) then
                self.a:markRunning(id,true)
                local ok,err=self.a:protect(function()
                    assert(C.uuid(id)==id and C.ascii(p.dir) and C.leaf(p.dir)==id,'待处理请求的目录路径无效')
                    local m=assert(self.store:document(p.dir..'/session.json'),'找不到待处理请求清单')
                    assert(C.uuid(m.sessionId)==id and m.resultPath==p.dir..'/result.json','待处理请求清单与会话编号不符')
                    self:consume(p,m,false)
                end)
                self.a:markRunning(id,false)
                if not ok then self.a:diagnostic(tostring(err)); self.a:message('无法恢复待处理结果','请核对目录和请求文件，或在插件管理器中放弃此会话。') end
            end
        end
    end
end
function B:run(mode)
    local a=self.a
    local catalogPath=a:catalogPath()
    local jobs,resolved=self:prepare(mode)
    if not jobs then return end
    assert(a:catalogPath()==catalogPath,'Lightroom 目录已切换，请重新选择照片')
    mode=resolved
    for _,job in ipairs(jobs) do
        if job.inferred then a:log(pathOf(job.source)..' offsetInferred=true '..job.date) end
    end
    self:recover(); self.store:clean()
    local valid,why=a:validApp(a.prefs.bridgeAppPath)
    if not valid then a:message('请在插件管理器中为 Spectral Film Simulation 选择 SpektraLab LR Bridge.app',why); return end
    local lock=self.store:lock()
    if lock and a:bridgeProcess(lock.pid) and not a:allowBusy(lock.pid) then return end
    assert(a:catalogPath()==catalogPath,'Lightroom 目录已切换，请重新选择照片')
    local items=self:items(jobs,mode)
    local targets={}
    for i,job in ipairs(jobs) do
        if job.derivative then targets[items[i].itemId]=job.derivative.uuid end
    end
    local p,m=self.store:create(mode,items,targets,catalogPath)
    local command=C.command(a.prefs.bridgeAppPath,p.dir..'/session.json')
    local done,detached,sawLock=false,false,false
    local function consume(background)
        local ok,err=a:protect(function() self:consume(p,m,background) end)
        if not ok then a:diagnostic(tostring(err)); a:message('结果尚未回导','请检查目录写入权限，然后在插件管理器中恢复。') end
    end
    a:markRunning(p.id,true)
    local scope=a:scope()
    a:async(function()
        local ok,code=a:protect(function() return a:execute(command) end)
        a:log('open: '..tostring(ok)..' '..tostring(code))
        p.quickFailure=not sawLock and a:now()-p.launchedAt<3
        self.store:remember(p)
        done=true
        if detached then consume(true); a:markRunning(p.id,false) end
    end)
    while not done do
        local current=self.store:lock()
        if current and C.uuid(current.sessionId)==p.id then sawLock=true end
        scope:setCaption(sawLock and 'Spectral Film Simulation 已打开，编辑完成后请点 Save to Lightroom'
            or (a:now()-p.launchedAt>8 and '检查首次 macOS 文件访问权限弹窗' or '正在启动 Spectral Film Simulation'))
        if scope:isCanceled() then
            local stop=a:confirm('Spectral Film Simulation 仍在运行。',
                '停止等待后，如点击保存，结果将在结束后自动导入；若当时目录繁忙或 Lightroom 已关闭，可在插件管理器或下次运行时恢复。',
                '停止等待','继续等待')
            scope:done()
            if stop then
                detached=true
                if done then consume(true); a:markRunning(p.id,false) end
                return
            end
            scope=a:scope()
        end
        a:sleep(0.3)
    end
    scope:done()
    consume(false)
    a:markRunning(p.id,false)
end
return B
