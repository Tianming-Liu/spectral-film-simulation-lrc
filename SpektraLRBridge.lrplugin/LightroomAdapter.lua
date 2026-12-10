-- SPDX-License-Identifier: GPL-3.0-or-later
local C = require 'SessionCore'
local Task, Path, File = import 'LrTasks', import 'LrPathUtils', import 'LrFileUtils'
local Date, Dialog, App = import 'LrDate', import 'LrDialogs', import 'LrApplication'
local UUID, Context, Progress = import 'LrUUID', import 'LrFunctionContext', import 'LrProgressScope'
local logger = import 'LrLogger' ('SpektraLRBridge')
local state = {running={},bundles={}}
local A={}
A.__index=A
function A.new(context)
    local self=setmetatable({ctx=context,cat=App.activeCatalog(),home=Path.getStandardFilePath('home'),
        temp=Path.getStandardFilePath('temp'):gsub('/+$','')},A)
    self.prefs=require('Prefs').init(import('LrPrefs').prefsForPlugin(),self.home,File.exists)
    return self
end
function A:catalogPath() return App.activeCatalog():getPath() end
function A:selection()
    if not self.cat:getTargetPhoto() then return {} end
    return self.cat:getTargetPhotos()
end
function A:byUuid(uuid)
    local photo=self.cat:findPhotoByUuid(uuid)
    if photo then return photo end
    local alternate=uuid==uuid:upper() and uuid:lower() or uuid:upper()
    if alternate~=uuid then return self.cat:findPhotoByUuid(alternate) end
end
function A:byPath(path) return self.cat:findPhotoByPath(path) end
function A:identity(photo)
    local function prop(s) return photo:getPropertyForPlugin(_PLUGIN,'spk_'..s) end
    return {key=prop('recipeKey'),rev=prop('revision'),owner=prop('sourceUuid')}
end
function A:describe(photo)
    local p=self:identity(photo)
    p.photo=photo
    p.localId=photo.localIdentifier
    local function raw(k) return photo:getRawMetadata(k) end
    p.uuid,p.path,p.format=raw('uuid'),raw('path'),raw('fileFormat')
    p.online=photo:checkPhotoAvailability() and self:isFile(p.path) and File.isReadable(p.path)
    local smart=raw('smartPreviewInfo')
    p.smart=type(smart)=='table' and smart.smartPreviewPath~=nil
    if raw('isVirtualCopy') then p.copy=photo:getFormattedMetadata('copyName') end
    for _,key in ipairs({'dateTimeOriginalISO8601','dateTimeDigitizedISO8601','dateTimeISO8601'}) do p[key]=raw(key) end
    return p
end
function A:family(photo)
    local master=photo:getRawMetadata('masterPhoto') or photo
    local photos={master}
    for _,v in ipairs(master:getRawMetadata('virtualCopies') or {}) do photos[#photos+1]=v end
    return photos
end
function A:photosWithKey()
    return self.cat:findPhotosWithProperty('com.spektralab.lrbridge','spk_recipeKey')
end
function A:historicalConflict(p,key)
    for _,other in ipairs(self:photosWithKey()) do
        if other~=p.photo then
            local v=self:identity(other)
            local format=other:getRawMetadata('fileFormat')
            if (format=='RAW' or format=='DNG') and not C.derivative(v) and C.key(v.key)==key then
                if C.uuid(v.owner)==C.uuid(other:getRawMetadata('uuid')) then return true end
                -- Preserve the master or the older catalog entity when neither has a witness.
                if not v.owner and (p.photo:getRawMetadata('masterPhoto')==other or
                    other.localIdentifier<p.photo.localIdentifier) then return true end
            end
        end
    end
    return false
end
function A:privateWrite(fn)
    assert(self.cat:withPrivateWriteAccessDo(fn,{timeout=60})=='executed','Catalog write access unavailable')
end
function A:write(fn,timeout)
    assert(self.cat:withWriteAccessDo('Spectral Film Simulation 回导',fn,{timeout=timeout})=='executed','目录繁忙，请稍后恢复')
end
function A:add(path,photo) return self.cat:addPhoto(path,photo,'above') end
function A:set(p,k,v) p:setPropertyForPlugin(_PLUGIN,'spk_'..k,v) end
function A:photoPath(p) return p:getRawMetadata('path') end
function A:photoUuid(p) return p:getRawMetadata('uuid') end
function A:inherit(target,source)
    target:setRawMetadata('rating',source:getRawMetadata('rating'))
    target:setRawMetadata('label',source:getFormattedMetadata('label') or '')
    local existing={}
    for _,k in ipairs(target:getRawMetadata('keywords') or {}) do existing[k.localIdentifier]=true end
    for _,k in ipairs(source:getRawMetadata('keywords') or {}) do
        if not existing[k.localIdentifier] then target:addKeyword(k) end
    end
end
function A:protect(fn) return Task.pcall(fn) end
function A:execute(command) return Task.execute(command) end
function A:async(fn) Task.startAsyncTask(fn) end
function A:sleep(seconds) Task.sleep(seconds) end
function A:now() return Date.currentTime() end
function A:utc() return os.date('!%Y-%m-%dT%H:%M:%SZ') end
function A:uuid() return UUID.generateUUID() end
function A:diagnostic(s) logger:enable('logfile'); logger:warn(s) end
function A:log(s)
    if self.prefs.debugLog or s:find('offsetInferred',1,true) or s:find('Normalized',1,true) then
        logger:enable('logfile'); logger:info(s)
    end
end
function A:markRunning(id,v) state.running[id]=v or nil end
function A:running(id) return state.running[id] end
function A:scope()
    local s=Progress {title='Spectral Film Simulation',functionContext=self.ctx}
    s:setCancelable(true); s:setIndeterminate()
    return s
end
function A:message(title,body) Dialog.message(title,body or '','info') end
function A:bezel(msg) Dialog.showBezel(msg,4) end
function A:confirm(title,body,ok,cancel) return Dialog.confirm(title,body,ok,cancel)=='ok' end
function A:smartChoice(title,body)
    return Dialog.confirm(title,body,'只处理原 RAW','取消','只重编辑衍生 TIFF')
end
function A:allowBusy(pid)
    local LrView=import 'LrView'
    local result=Dialog.presentModalDialog {title='Spectral Film Simulation',actionVerb='取消',cancelVerb='< exclude >',
        otherVerb='仍然尝试启动',contents=LrView.osFactory():static_text {
            title='检测到 Spectral Film Simulation 会话可能正在运行（PID '..pid..'），请先在 Spectral Film Simulation 中保存或取消。'}}
    return result=='other'
end
function A:isFile(path) return type(path)=='string' and File.exists(path)=='file' end
function A:writable(path) return File.exists(path)=='directory' and File.isWritable(path) end
function A:stat(path)
    if not File.exists(path) then return end
    local attr=File.fileAttributes(path)
    if attr then return {size=attr.fileSize,mtime=attr.fileModificationDate} end
end
function A:read(path)
    if not self:isFile(path) then return nil end
    local f=assert(io.open(path,'rb'))
    local s,err=f:read('*a'); f:close()
    return assert(s,err)
end
function A:atomic(path,text)
    local tmp=path..'.tmp'
    local f=assert(io.open(tmp,'wb'))
    local ok,err=f:write(text)
    if ok then ok,err=f:flush() end
    local closed,closeErr=f:close()
    assert(ok,err); assert(closed,closeErr)
    if not os.rename or not os.rename(tmp,path) then assert(File.move(tmp,path),'Cannot publish '..path) end
end
function A:entries(path)
    local result={}
    if File.exists(path)=='directory' then
        for entry in File.directoryEntries(path) do result[#result+1]=entry end
    end
    return result
end
function A:remove(path) assert(File.delete(path),'Cannot clear completed request') end
local function capture(self,command)
    local path=self.temp..'/spk-'..self:uuid()
    local ok=self:execute('umask 077 && '..command..' > '..C.quote(path)..' 2>/dev/null')==0
    local s=ok and self:read(path)
    File.delete(path)
    return s and s:gsub('[\r\n]+$','') or nil
end
function A:sameFile(left,right)
    local function fileId(path)
        if not self:isFile(path) or path:find('[%z\r\n]') then return end
        local id=capture(self,"/usr/bin/stat -L -f '%d:%i' "..C.quote(path))
        return id and id:match('^%d+:%d+$')
    end
    local id=fileId(left)
    return id~=nil and id==fileId(right)
end
function A:bridgeProcess(pid)
    local comm=capture(self,'/bin/ps -p '..string.format('%d',pid)..' -o comm=')
    return comm and comm:match('SpektraLab LR Bridge$')~=nil
end
function A:validApp(app)
    if type(app)~='string' or app:sub(1,1)~='/' or app:find('[%z\r\n]') then return false,'路径无效' end
    local plist=app..'/Contents/Info.plist'
    local meta=self:stat(plist)
    if not meta then return false,'未找到应用的 Info.plist' end
    local v=state.bundles[app]
    if not v or v.mtime~=meta.mtime then
        local id=capture(self,'/usr/bin/plutil -extract CFBundleIdentifier raw -o - '..C.quote(plist))
        v={mtime=meta.mtime,id=id}; state.bundles[app]=v
    end
    return v.id=='com.spektralab.mac.lrbridge',v.id or '无效应用'
end
function A:safeDir(path)
    if not self:writable(path) or Path.standardizePath(path)~=path then return false end
    local q=C.quote(path)
    return self:execute('test ! -L '..q..' && test -O '..q..' && test "$(cd -P '..q..' && /bin/pwd -P)" = '..q..' && test "$(/usr/bin/stat -f %Lp '..q..')" = 700')==0
end
function A:privateRoot(path)
    if File.exists(path) then return self:safeDir(path) end
    local parent=C.dir(path)
    if not File.exists(parent) then File.createAllDirectories(parent) end
    if Path.standardizePath(parent)~=parent then return false end
    return self:exclusiveDir(path) or self:safeDir(path)
end
function A:exclusiveDir(path) return self:execute('/bin/mkdir -m 700 '..C.quote(path))==0 end
function A:temporaryRoot() return capture(self,'/usr/bin/mktemp -d /private/tmp/spk-lr-XXXXXX') end
function A.dispatch(fn)
    Task.startAsyncTask(function()
        Context.callWithContext('SpektraLab',function(ctx)
            local a=A.new(ctx)
            local ok,err=Task.pcall(function() fn(a) end)
            if not ok then a:diagnostic(tostring(err)); a:message('Spectral Film Simulation 操作未完成',C.errorText(err,'请检查照片位置、目录权限和插件日志。')) end
        end)
    end)
end
function A.start(mode) A.dispatch(function(a) require('SessionBridge').new(a):run(mode) end) end
function A.managerSections(f,props)
    local a=A.new()
    local p=a.prefs
    local bind=import('LrView').bind
    local store=require('RequestStore').new(a)
    local function refresh()
        A.dispatch(function(adapter)
            local ok,id=adapter:validApp(p.bridgeAppPath)
            props.appStatus=ok and '已验证 · '..id or '请选择有效桥接应用 · '..id
            props.requestRoot=store:root()
            local count=0
            for _,v in pairs(p.pending) do if v.catalogPath==adapter:catalogPath() then count=count+1 end end
            props.pendingText='当前目录待处理会话：'..count
        end)
    end
    refresh()
    local function pref(key) return bind {key=key,object=p} end
    local function display(key) return bind {key=key,object=props} end
    return {{title='Spectral Film Simulation',bind_to_object=props,
        f:row {f:static_text {title=pref('bridgeAppPath'),width_in_chars=50},
            f:push_button {title='选择桥接 App…',action=function()
                local paths=Dialog.runOpenPanel {title='为 Spectral Film Simulation 选择 SpektraLab LR Bridge.app',canChooseFiles=true,
                    canChooseDirectories=false,allowsMultipleSelection=false,fileTypes={'app'}}
                if paths and paths[1] then p.bridgeAppPath=paths[1]; refresh() end
            end}},
        f:static_text {title=display 'appStatus',width_in_chars=50},
        f:row {f:static_text {title='Re-edit 默认写入方式'},f:popup_menu {value=pref('defaultWriteMode'),
            items={{title='New Version',value='new_version'},{title='Overwrite',value='overwrite'}}}},
        f:checkbox {title='新版 TIFF 继承原图星标、色标和关键词',value=pref('inheritMetadata')},
        f:static_text {title='默认命名：<原名>-spektra.tif'},
        f:static_text {title=display 'requestRoot',width_in_chars=60},
        f:row {f:push_button {title='打开请求目录',action=function()
            A.dispatch(function(adapter) adapter:execute('/usr/bin/open '..C.quote(require('RequestStore').new(adapter):root())) end)
        end},f:push_button {title='清理旧请求',action=function()
            A.dispatch(function(adapter) require('RequestStore').new(adapter):clean(); refresh() end)
        end}},
        f:row {f:static_text {title=display 'pendingText',width_in_chars=28},f:push_button {title='恢复待处理结果',action=function()
            A.dispatch(function(adapter) require('SessionBridge').new(adapter):recover(); refresh() end)
        end}},
        f:push_button {title='放弃待处理会话',action=function()
            A.dispatch(function(adapter) require('SessionBridge').new(adapter):abandon(); refresh() end)
        end},
        f:checkbox {title='调试日志',value=pref('debugLog')},
    }}
end
return A
