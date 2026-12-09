-- SPDX-License-Identifier: GPL-3.0-or-later
assert(_VERSION=='Lua 5.1','PUC Lua 5.1.5 required')
package.path='SpektraLRBridge.lrplugin/?.lua;tests/lua/?.lua;'..package.path
local J,C=require 'Json',require 'SessionCore'
local function file(path,mode,fn)
    local f=assert(io.open(path,mode)); local result=fn(f);assert(f:close());return result
end
local function loadJson(p) return J.decode(file(p,'rb',function(f)return f:read('*a') end)) end
if arg[1]=='--fixtures' then
    local root=arg[2]
    -- Capture the exact manifest emitted by the menu workflow's production builder.
    local adapter=require('mocks').new()
    adapter.home=root..'/home'
    local bridge=require('SessionBridge').new(adapter)
    local raw=adapter:photo(assert(arg[3]))
    adapter.selected={raw}
    function bridge.store:root() return root..'/valid' end
    local jobs=assert(bridge:prepare('develop'))
    local pending=bridge.store:create('develop',bridge:items(jobs,'develop'))
    assert(os.execute('/bin/mkdir '..C.quote(pending.dir))==0)
    local wire=assert(adapter:read(pending.dir..'/session.json'))
    file(pending.dir..'/session.json','wb',function(f) assert(f:write(wire)) end)
    file(root..'/valid-path','wb',function(f) assert(f:write(pending.dir)) end)
    for _,name in ipairs{'valid-reedit','wrong-result','duplicate-key','missing-revision','bad-date','bad-extension','missing-overwrite'} do
        local m=J.decode(wire)
        local dir=root..'/'..name
        m.resultPath=dir..'/result.json'
        if name=='valid-reedit' then
            m.mode='re_edit'
            m.items[1].revision=adapter:uuid()
            m.items[1].defaultWriteMode='overwrite'
            m.items[1].existingTiffPath=dir.."/O'Brien 胶片.tiff"
        elseif name=='wrong-result' then m.resultPath=root..'/result.json'
        elseif name=='duplicate-key' then
            local other=J.decode(J.encode(m.items[1]));other.itemId='other';m.items[2]=other
        elseif name=='missing-revision' then m.mode='re_edit'
        elseif name=='bad-date' then m.items[1].dateTimeOriginal='2020-08-01'
        elseif name=='bad-extension' then m.items[1].newTiffPath=dir..'/x.jpg'
        elseif name=='missing-overwrite' then m.items[1].defaultWriteMode='overwrite' end
        file(dir..'/session.json','wb',function(f) assert(f:write(J.encode(m))) end)
    end
    return
elseif arg[1]=='--bridge-result' then
    local m,r=loadJson(arg[2]..'/session.json'),loadJson(arg[2]..'/result.json')
    assert(C.result(m,r) and r.status=='completed' and #r.outputs==1)
    local row=r.outputs[1]
    assert(row.status=='saved' and file(row.outputPath,'rb',function(f)return f:seek('end') end)>1000)
    assert(loadJson(m.recipeStoreDir..'/'..row.recipeKey..'/'..row.revision..'.json').output.path==row.outputPath)
    print('Lua → Swift → Lua contract passed: '..r.status..', '..row.decoder..', '..row.summary.film)
    return
end
local passed=0
local function test(name,fn)
    local ok,err=xpcall(fn,debug.traceback)
    if not ok then error(name..'\n'..err,0) end
    passed=passed+1;print('PASS '..name)
end
for _,suite in ipairs{'test_json','test_core','test_workflow'} do require(suite)(test) end
print(('Passed %d test groups under %s'):format(passed,_VERSION))
