-- SPDX-License-Identifier: GPL-3.0-or-later
local Json = require 'Json'
local C = {}
function C.uuid(s)
    if type(s) ~= 'string' then return nil end
    local a,b,c,d,e=s:match('^(%x+)%-(%x+)%-(%x+)%-(%x+)%-(%x+)$')
    if a and #a==8 and #b==4 and #c==4 and #d==4 and #e==12 then return s:upper() end
end
function C.key(s)
    s=C.uuid(s)
    return s and s:sub(15,15)=='4' and s or nil
end
function C.mint(s,log)
    s=assert(C.uuid(s),'Invalid generated UUID')
    if not C.key(s) or not s:sub(20,20):match('[89AB]') then
        local variant=string.format('%X',8+tonumber(s:sub(20,20),16)%4)
        s=s:sub(1,14)..'4'..s:sub(16,19)..variant..s:sub(21)
        log('Normalized generated UUID to version 4')
    end
    return s
end
function C.quote(s)
    assert(type(s)=='string' and not s:find('[%z\r\n]'),'Unsafe command argument')
    return "'"..s:gsub("'","'\\''").."'"
end
function C.command(app,manifest)
    return '/usr/bin/open -n -W -a '..C.quote(app)..' --args --lr-session '..C.quote(manifest)
end
function C.dir(path) return path:match('^(.*)/[^/]+$') end
function C.leaf(path) return path:match('[^/]+$') end
function C.suggestion(raw,dir)
    return dir..'/'..C.leaf(raw):gsub('%.[^.]*$','')..'-spektra.tif'
end
function C.ascii(path)
    return type(path)=='string' and path:sub(1,1)=='/' and not path:find('[^ -~]')
        and not path:find('//',1,true) and not (path..'/'):match('/%.%./') and not (path..'/'):match('/%./')
end
function C.raw(p) return p.format=='RAW' or p.format=='DNG' end
function C.derivative(p) return type(p.rev)=='string' and p.rev~='' end
function C.category(p)
    if C.derivative(p) then return 're_edit' end
    if C.raw(p) then return 'develop' end
end
function C.sourceMatch(candidate,key)
    return C.raw(candidate) and not C.derivative(candidate) and C.key(candidate.key)==key and
        (not candidate.owner or candidate.owner=='' or C.uuid(candidate.owner)==C.uuid(candidate.uuid))
end
local function leap(y) return y%4==0 and (y%100~=0 or y%400==0) end
function C.localOffset(t)
    local epoch=os.time({year=t.year,month=t.month,day=t.day,hour=t.hour,min=t.min,sec=t.sec})
    if not epoch then return nil end
    local loc,utc=os.date('*t',epoch),os.date('!*t',epoch)
    for k,v in pairs(t) do if loc[k]~=v then return nil end end
    local days=loc.yday-utc.yday
    if loc.year>utc.year then days=days+(leap(utc.year) and 366 or 365)
    elseif loc.year<utc.year then days=days-(leap(loc.year) and 366 or 365) end
    local minutes=days*1440+(loc.hour-utc.hour)*60+loc.min-utc.min
    return string.format('%s%02d:%02d',minutes<0 and '-' or '+',math.floor(math.abs(minutes)/60),math.abs(minutes)%60)
end
function C.capture(s,offset)
    if type(s)~='string' then return end
    local y,m,d,h,n,tail=s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d)(.*)$')
    if not y then return end
    local sec=tail:match('^:(%d%d)') or '00'
    if tail:sub(1,1)==':' then
        if not tail:match('^:%d%d') then return end
        tail=tail:sub(4):gsub('^%.%d+','')
    end
    local t={year=tonumber(y),month=tonumber(m),day=tonumber(d),hour=tonumber(h),min=tonumber(n),sec=tonumber(sec)}
    local days=({31,leap(t.year) and 29 or 28,31,30,31,30,31,31,30,31,30,31})[t.month]
    if not days or t.day<1 or t.day>days or t.hour>23 or t.min>59 or t.sec>59 then return end
    local inferred=tail==''
    if inferred then tail=(offset or C.localOffset)(t) end
    if not tail then return end
    if tail:upper()=='Z' then tail='Z'
    else
        local sign,hh,mm=tail:match('^([+-])(%d%d):?(%d%d)$')
        if not sign or tonumber(hh)>23 or tonumber(mm)>59 then return end
        tail=sign..hh..':'..mm
    end
    return y..'-'..m..'-'..d..'T'..h..':'..n..':'..sec..tail,inferred
end
function C.lock(text)
    local ok,v=pcall(Json.decode,text)
    if ok and type(v)=='table' and C.uuid(v.sessionId) and type(v.pid)=='number'
        and v.pid>=1 and v.pid<=2147483647 and math.floor(v.pid)==v.pid then return v end
end
-- Only intentional user-facing errors may be shown directly. SDK traces go to the log.
function C.check(value,message)
    if not value then error('Spectral Film Simulation：'..message,2) end
    return value
end
function C.errorText(err,fallback)
    return tostring(err):match('Spectral Film Simulation：([^\r\n]+)') or fallback
end
function C.samePath(left,right,sameFile)
    return type(left)=='string' and type(right)=='string'
        and (left==right or (sameFile and sameFile(left,right)))
end
function C.result(m,r,sameFile)
    C.check(type(r)=='table' and r.version==1 and C.uuid(r.sessionId) and C.uuid(r.sessionId)==C.uuid(m.sessionId),
        '结果版本或会话编号不一致')
    C.check(({completed=true,partial=true,failed=true,cancelled=true,busy=true})[r.status] and Json.isArray(r.outputs),
        '结果状态或输出列表无效')
    C.check(r.error==nil or type(r.error)=='string','结果的错误说明格式无效')
    C.check(r.status~='busy' or #r.outputs==0,'忙碌状态包含意外的输出')
    local byId,seen={},{}
    for _,item in ipairs(m.items) do byId[item.itemId]=item end
    for _,row in ipairs(r.outputs) do
        local item=byId[row.itemId]
        C.check(item and not seen[row.itemId] and C.key(row.recipeKey)==C.key(item.recipeKey) and row.rawPath==item.rawPath,
            '输出项目重复或与请求不符')
        seen[row.itemId]=true
        if row.status=='saved' then
            C.check(C.uuid(row.revision) and type(row.outputPath)=='string' and row.outputPath:sub(1,1)=='/'
                and row.outputPath:lower():match('%.tiff?$') and not row.outputPath:find('%z'),'已保存项目的 TIFF 路径或修订编号无效')
            C.check(row.writeMode=='new_version' or (row.writeMode=='overwrite' and C.samePath(row.outputPath,item.existingTiffPath,sameFile)),
                '写入方式或覆盖目标与请求不符')
            C.check(type(row.summary)=='table' and type(row.summary.film)=='string' and type(row.summary.paper)=='string'
                and type(row.summary.filmEdgeFormat)=='string','胶片、相纸或片边摘要不完整')
            C.check(row.warning==nil or type(row.warning)=='string','警告信息格式无效')
        else
            C.check((row.status=='failed' or row.status=='skipped') and type(row.error)=='string','未保存项目的状态或说明无效')
        end
    end
    return byId
end
return C
