-- SPDX-License-Identifier: GPL-3.0-or-later
local C,J,Mock,Store=require 'SessionCore',require 'Json',require 'mocks',require 'RequestStore'
local function read(p) local f=assert(io.open(p,'rb')); local s=f:read('*a'); f:close(); return s end
return function(test)
    test('registration, metadata, preferences',function()
        local info=require 'Info'
        assert(info.LrToolkitIdentifier=='com.spektralab.lrbridge' and info.LrSdkVersion==14 and info.LrSdkMinimumVersion==13)
        assert(info.LrPluginName=='Spectral Film Simulation')
        assert(require('MetadataTagset').title=='Spectral Film Simulation' and require('MetadataTagset').id=='spektralab')
        for _,menu in ipairs{info.LrExportMenuItems,info.LrLibraryMenuItems} do
            assert(#menu==3 and menu[1].file=='OpenSmart.lua' and menu[1].title=='Open in Spectral Film Simulation...' and menu[2].title=='Develop in Spectral Film Simulation (RAW)...' and menu[3].title=='Re-edit in Spectral Film Simulation...')
            for _,entry in ipairs(menu) do assert(entry.enabledWhen=='photosSelected' and loadfile('SpektraLRBridge.lrplugin/'..entry.file)) end
        end
        local previous=package.loaded.LightroomAdapter
        for i,mode in ipairs{'smart','develop','re_edit'} do
            local called
            package.loaded.LightroomAdapter={start=function(value)called=value end}
            dofile('SpektraLRBridge.lrplugin/'..info.LrLibraryMenuItems[i].file)
            assert(called==mode)
        end
        package.loaded.LightroomAdapter=previous
        for _,row in ipairs{{'RAW','','develop'},{'DNG',nil,'develop'},{'TIFF','bad','re_edit'},
            {'RAW','bad','re_edit'},{'JPEG','bad','re_edit'},{'TIFF'},{'JPEG'}} do
            assert(C.category{format=row[1],rev=row[2],key='existing'}==row[3])
        end
        local fields=require('MetadataDef').metadataFieldsForPhotos
        assert(#fields==6 and #require('MetadataTagset').items==5)
        for _,f in ipairs(fields) do assert(f.readOnly and f.dataType=='string' and f.searchable) end
        local init=require('Prefs').init
        local p=init({},'/home',function(s)return s:match('^/home/') end)
        assert(p.bridgeAppPath:match('^/home/') and p.defaultWriteMode=='new_version' and p.inheritMetadata)
        assert(init({inheritMetadata=false},'/home',function()end).inheritMetadata==false)
    end)
    test('UUID canonicalization, version and variant, path and literal shell quoting',function()
        local id='af000000-0000-1000-0000-000000000000'
        assert(C.mint(id,function()end)=='AF000000-0000-4000-8000-000000000000')
        assert(not C.uuid('../../revision') and not C.uuid('1234'))
        assert(C.suggestion('/RAW/图 像.1.NEF','/TIFF')=='/TIFF/图 像.1-spektra.tif')
        assert(not C.ascii('/家/temp') and not C.ascii('/tmp/../tmp'))
        local app="/测试/It's $(echo ignored) $film.app"
        local cmd='set -- '..C.quote(app)..' '..C.quote('/request/session.json')..'; printf "%s\\n%s" "$1" "$2"'
        local f=assert(io.popen(cmd));assert(f:read('*a')==app..'\n/request/session.json');f:close()
        assert(not pcall(C.quote,'\0') and not pcall(C.quote,'/bad\npath'))
    end)
    test('capture offsets, minute precision, calendar validation and DST gap',function()
        assert(C.capture('2020-03-04T00:30:00.999+1400')=='2020-03-04T00:30:00+14:00')
        assert(C.capture('2020-03-04T05:30z')=='2020-03-04T05:30:00Z')
        local date,inferred=C.capture('2020-03-04T05:30',function()return '+08:00' end)
        assert(date=='2020-03-04T05:30:00+08:00' and inferred)
        assert(not C.capture('2020-03-08T02:30:00',function()return nil end))
        assert(not C.capture('2019-02-29T10:00Z') and not C.capture('2020-02-29T25:00Z'))
        if os.getenv('TZ')=='America/New_York' then
            assert(not C.capture('2020-03-08T02:30:00'))
            assert(C.capture('2020-07-01T01:30:00')=='2020-07-01T01:30:00-04:00')
            assert(C.capture('2020-01-01T01:30:00')=='2020-01-01T01:30:00-05:00')
        end
    end)
    test('advisory lock syntax, empty and stale records',function()
        for _,s in ipairs{'',' ','bad','null','[]','{"pid":-1}','{"pid":2.5}'} do assert(not C.lock(s)) end
        local a=Mock.new()
        assert(C.lock(J.encode{pid=1,sessionId=a:uuid()}).pid==1)
    end)
    test('request roots, fail-closed atomic write, pending-bound cleanup',function()
        local a=Mock.new(); a.home='/家'
        local s=Store.new(a); assert(s:root()==a.temp..'/SpektraLRBridge-requests')
        a.temp='/临时';assert(s:root()=='/private/tmp/spk-lr-abc123' and a.prefs.fallbackRoot)
        local p=s:create('develop',{});a:atomic(p.dir..'/consumed','done')
        a.clock=a.clock+8*86400;s:clean();assert(a:safeDir(p.dir))
        s:finish(p,false);a.clock=a.clock+8*86400;s:clean();assert(not a:safeDir(p.dir))
        a.failRename=true;assert(not pcall(s.create,s,'develop',{}) and not next(a.prefs.pending))
    end)
    test('cleanup handles expired unmarked directories, delete faults and an aborted create',function()
        local a=Mock.new();local s=Store.new(a)
        local bad=s:create('develop',{});local good=s:create('develop',{});local active=s:create('develop',{})
        s:remember(bad,true);s:remember(good,true)
        local remove=a.remove
        function a:remove(dir)
            if dir==bad.dir then error('read-only volume') end
            remove(self,dir)
        end
        a.clock=a.clock+8*86400;s:clean()
        assert(a:safeDir(bad.dir) and not a:safeDir(good.dir) and a:safeDir(active.dir) and #a.logs>0)
        a.failRename=true
        local function countDirs() local n=0;for _ in pairs(a.dirs) do n=n+1 end;return n end
        local n=countDirs();assert(not pcall(s.create,s,'develop',{}));assert(countDirs()==n)
    end)
    test('SDK adapter gates empty selection and uses exact stacking, metadata and gate APIs',function()
        local oldImport,oldPlugin=import,_PLUGIN
        local native,changes,kwCalls={}, {}, {}
        local prefs={}
        local kw={localIdentifier=101}
        local props={uuid='AB',path='/path/图.NEF',fileFormat='RAW',smartPreviewInfo={smartPreviewPath='/preview'},
            isVirtualCopy=true,dateTimeISO8601='2020-03-04T05:06Z',rating=nil,keywords={kw}}
        local photo={}
        function photo:getPropertyForPlugin(plugin,k) assert(plugin==_PLUGIN);return changes[k] end
        function photo:setPropertyForPlugin(plugin,k,v) assert(native.gate and plugin==_PLUGIN);changes[k]=v end
        function photo:getRawMetadata(k) return props[k] end
        function photo:getFormattedMetadata(k) return k=='label' and 'Custom' or 'My copy' end
        function photo:checkPhotoAvailability() return true end
        local target={}
        function target:getRawMetadata(k) assert(k=='keywords'); return {} end
        function target:setRawMetadata(k,v) assert(native.gate=='write');kwCalls[k]=v or 'nil' end
        function target:addKeyword(k) assert(native.gate=='write');kwCalls.keyword=k end
        function native:withPrivateWriteAccessDo(fn,opts)
            assert(not self.gate and opts.timeout>0);self.gate='private';fn();self.gate=nil;return 'executed'
        end
        function native:withWriteAccessDo(label,fn,opts)
            assert(not self.gate and opts.timeout==15);self.gate='write';fn();self.gate=nil;return 'executed'
        end
        function native:getTargetPhoto()return self.sel end
        function native:getTargetPhotos() assert(self.sel,'filmstrip accidentally selected');return {photo} end
        function native:addPhoto(path,source,position)
            assert(self.gate=='write' and path=='/new.tif' and source==photo and position=='above');return target
        end
        local sdk={LrDialogs={},
            LrTasks={startAsyncTask=function() end},LrLogger=function()return {} end,LrApplication={activeCatalog=function()return native end},
            LrPathUtils={getStandardFilePath=function(k)return '/'..k end},
            LrFileUtils={exists=function()return 'file'end,isReadable=function()return true end},
            LrPrefs={prefsForPlugin=function()return prefs end}}
        import=function(name)return sdk[name] or {} end
        _PLUGIN={};package.loaded.LightroomAdapter=nil
        local A=require 'LightroomAdapter'
        sdk.LrView={bind=function(binding)return binding.key end}
        local factory=setmetatable({},{__index=function() return function(_,view)return view end end})
        local section=A.managerSections(factory,{})[1]
        local widths={}
        for _,control in ipairs(section) do
            widths[control.title or false]=control.width_in_chars
            if control[1] and control[1].title=='pendingText' then
                widths.pendingText=control[1].width_in_chars
                assert(control[2].title=='恢复待处理结果')
            end
        end
        assert(widths.appStatus==50 and widths.pendingText==28)
        local a=A.new()
        for _,answer in ipairs{'ok','other','cancel','closed'} do
            sdk.LrDialogs.confirm=function(t,d,yes,no,other)
                assert(yes=='只处理原 RAW' and no=='取消' and other=='只重编辑衍生 TIFF')
                return answer
            end
            assert(a:smartChoice('title','details')==answer)
            sdk.LrDialogs.confirm=function(...)assert(select('#',...)==4);return answer end
            assert(a:confirm('title','details','yes','no')==(answer=='ok'))
        end
        assert(#a:selection()==0);native.sel=photo;assert(a:selection()[1]==photo)
        local d=a:describe(photo);assert(d.online and d.smart and d.copy=='My copy' and d.format=='RAW')
        a:privateWrite(function()a:set(photo,'recipeKey','K')end)
        assert(changes.spk_recipeKey=='K' and not pcall(a.set,a,photo,'revision','x'))
        a:write(function() local dest=a:add('/new.tif',photo);a:inherit(dest,photo) end,15)
        assert(kwCalls.keyword==kw and kwCalls.rating=='nil' and kwCalls.label=='Custom')
        -- Exercise the production stat command on the macOS filesystem with both spellings.
        local tmp=assert(io.popen('/usr/bin/mktemp -d /private/tmp/spk-inode-XXXXXX'))
        a.temp=assert(tmp:read('*l'));tmp:close()
        local first=a.temp.."/O'Brien café.tif"
        local second=a.temp.."/O'Brien café.tif"
        local function touch(path) local f=assert(io.open(path,'wb'));f:close() end
        touch(first);touch(a.temp..'/other')
        function a:uuid() return 'stat-output' end
        function a:execute(cmd) return os.execute(cmd) end
        sdk.LrFileUtils.delete=os.remove
        assert(a:sameFile(first,second) and not a:sameFile(first,a.temp..'/other'))
        assert(not a:sameFile(first,a.temp..'/missing'))
        os.remove(first);os.remove(a.temp..'/other');os.remove(a.temp)
        package.loaded.LightroomAdapter=nil;import=oldImport;_PLUGIN=oldPlugin
    end)
    test('real M2 Nikon session, saved result and hostile mutations',function()
        local root='.build/m2/evidence/nikon-'
        local m=J.decode(read(root..'session.json'))
        local s=read(root..'result.json');local r=J.decode(s)
        assert(C.result(m,r) and r.outputs[1].outputPath:match('%-6%.tif$'))
        local cases={
            function(v)v.version=2 end,function(v)v.sessionId=J.null end,function(v)v.status='odd' end,
            function(v)v.outputs=J.object{} end,function(v)v.outputs[2]=v.outputs[1] end,
            function(v)v.outputs[1].itemId='99' end,function(v)v.outputs[1].recipeKey='x' end,
            function(v)v.outputs[1].rawPath='x' end,function(v)v.outputs[1].summary.film=nil end,
            function(v)v.outputs[1].writeMode='replace' end,function(v)v.outputs[1].writeMode='overwrite' end,
            function(v)v.outputs[1].revision='a' end,function(v)v.outputs[1].outputPath='/x.jpeg' end}
        for _,change in ipairs(cases) do r=J.decode(s);change(r);assert(not pcall(C.result,m,r)) end
    end)
end
