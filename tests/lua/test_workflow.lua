-- SPDX-License-Identifier: GPL-3.0-or-later
local Mock,B,C,J,S=require 'mocks',require 'SessionBridge',require 'SessionCore',require 'Json',require 'RequestStore'
local function setup()
    local a=Mock.new()
    local p=a:photo('/images/夜.1.NEF');a.selected={p}
    return a,p,B.new(a)
end
local function run(a,b,mode)
    a:async(function() b:run(mode or 'develop') end);a:drain()
end
local function derivative(a,source,path)
    local p=a:photo(path,'TIFF')
    source.key=source.key or a:uuid();source.owner=source.uuid
    p.owner=source.uuid;p.key=source.key;p.rev=a:uuid()
    return p
end
local function has(a,s)
    for _,v in ipairs(a.dialogs) do if (v[1]..(v[2] or '')):find(s,1,true) then return true end end
end
return function(test)
    test('smart dispatches one branch from a single snapshot, or cancels without side effects',function()
        for _,invalid in ipairs{false,true} do
            for _,choice in ipairs{'ok','other','cancel','closed'} do
                local a,p,b=setup();local d=derivative(a,p,'/images/edition.tif')
                a.selected={d,p}
                if invalid then table.insert(a.selected,a:photo('/images/scan.jpg','JPEG')) end
                function a:smartChoice(title,details)
                    assert(title:find('RAW 1 张') and title:find('TIFF 1 张'))
                    assert((details:find('/images/scan.jpg',1,true)~=nil)==invalid)
                    self.selected={}
                    return choice
                end
                run(a,b,'smart')
                if choice=='ok' or choice=='other' then
                    assert(a.manifest.mode==(choice=='ok' and 'develop' or 're_edit'))
                    local item=a.manifest.items[1]
                    assert(#a.manifest.items==1 and item.rawPath==p.path and #a.commands==1)
                    assert((item.existingTiffPath==d.path)==(choice=='other'))
                else
                    assert(not next(a.dirs) and not next(a.prefs.pending) and #a.commands==0)
                    assert(a.privateWrites==0 and a.writes==0 and a.adds==0)
                end
            end
        end
    end)
    test('smart selects the only actionable verb and discloses invalid paths',function()
        for _,edit in ipairs{true,false} do
            for _,accept in ipairs{true,false} do
                local a,p,b=setup();local d=derivative(a,p,'/images/edit.tif')
                local invalid=a:photo('/images/scan.tif','TIFF')
                a.selected={invalid,edit and d or p}
                function a:confirm(title,details,verb,cancel,...)
                    assert(select('#',...)==0 and cancel=='取消' and details:find(invalid.path,1,true))
                    assert(verb==(edit and '只重编辑衍生 TIFF' or '只处理原 RAW'))
                    return accept
                end
                run(a,b,'smart')
                if accept then assert(a.manifest.mode==(edit and 're_edit' or 'develop'))
                else assert(not next(a.dirs) and a.privateWrites==0 and a.adds==0 and #a.commands==0) end
            end
        end
    end)
    test('smart rejects catalog changes before recovery and identity changes before any set',function()
        for _,field in ipairs{'catalog','path','format','key','uuid','rev','owner'} do
            local a,p,b=setup();local q=a:photo('/images/second.NEF')
            a.selected={p,q,a:photo('/img/scan.tif','TIFF')}
            function a:confirm()
                if field=='catalog' then self.catalog='/other/catalog' else q[field]='changed' end
                return true
            end
            if field=='catalog' then b.recover=function()error('unexpected recovery')end end
            local ok,err=pcall(b.run,b,'smart')
            assert(not ok and tostring(err):find('重新选择',1,true))
            assert(not p.key and not next(a.prefs.pending) and #a.commands==0)
        end
    end)
    test('smart validates both buckets, batch order, and rejects invalid or offline selections',function()
        for _,mode in ipairs{'develop','re_edit'} do
            local a,p,b=setup();local q=a:photo('/images/second.DNG','DNG')
            p.smart=true
            a.selected={q,p}
            if mode=='re_edit' then a.selected={derivative(a,q,'/q.tif'),derivative(a,p,'/p.tif')} end
            run(a,b,'smart')
            assert(a.manifest.mode==mode and #a.manifest.items==2)
            assert(a.manifest.items[1].rawPath==q.path and a.manifest.items[2].rawPath==p.path)
        end
        local a,p,b=setup();local d=derivative(a,p,'/images/edit.tif')
        p.online=false;p.smart=true
        local bad=a:photo('/images/bad.NEF');bad.rev='broken'
        a.selected={d,p,bad,a:photo('/images/scan.tif','TIFF')}
        run(a,b,'smart')
        assert(has(a,'以下照片无法处理') and has(a,'接回原卷') and has(a,bad.path) and has(a,d.path))
        assert(not next(a.dirs) and a.privateWrites==0 and a.writes==0 and #a.commands==0)
    end)
    test('smart rejects invalid derivative identities, stale revisions and ambiguous source groups',function()
        for _,issue in ipairs{'key','owner','rev','duplicate','offline','date','unwritable','missing'} do
            local a,p,b=setup();local d=derivative(a,p,'/images/edit.tif');a.selected={d}
            if issue=='duplicate' then a.selected[2]=derivative(a,p,'/images/duplicate.tif')
            elseif issue=='offline' then p.online=false
            elseif issue=='date' then p.dateTimeOriginalISO8601='invalid'
            elseif issue=='unwritable' then a.readOnlyPath='/images'
            elseif issue=='missing' then d.owner=a:uuid()
            else d[issue]='broken' end
            run(a,b,'smart')
            assert(has(a,'以下照片无法处理') and has(a,d.path))
            assert(not next(a.prefs.pending) and not next(a.dirs) and #a.commands==0)
            assert(a.writes==0 and a.privateWrites==0 and a.adds==0)
        end
    end)
    test('smart keeps actionable TIFF with offline source issue and checks revision after selection',function()
        for _,mutate in ipairs{true,false} do
            local a,p,b=setup()
            local q=a:photo('/other/source.NEF')
            local d=derivative(a,p,'/images/edit.tif')
            local e=derivative(a,q,'/other/edit.tif')
            q.online=false
            a.selected={d,e}
            function a:confirm(_,details,verb)
                assert(verb=='只重编辑衍生 TIFF' and details:find(e.path,1,true) and details:find(q.path,1,true))
                if mutate then d.rev=a:uuid() end
                return true
            end
            if mutate then
                assert(not pcall(b.run,b,'smart') and not next(a.prefs.pending) and #a.commands==0)
            else
                run(a,b,'smart')
                assert(#a.manifest.items==1 and a.manifest.items[1].existingTiffPath==d.path)
            end
        end
    end)
    test('smart master/copy ownership, empty selection, and wholly offline cases',function()
        local a,p,b=setup();local q=a:photo(p.path);q.copy='Copy'
        p.key=a:uuid();p.owner=p.uuid;q.key=p.key;q.owner=p.uuid;a.selected={q,p}
        run(a,b,'smart');assert(p.key~=q.key and q.owner==q.uuid)
        for _,kind in ipairs{'empty','JPEG','TIFF','offline','preview'} do
            local aa,pp,bb=setup()
            if kind=='empty' then aa.noTarget=true
            elseif kind=='offline' or kind=='preview' then pp.online=false;pp.smart=kind=='preview'
            else pp.format=kind end
            run(aa,bb,'smart');assert(has(aa,kind=='empty' and '请先选择照片' or '以下照片无法处理'))
            assert(not next(aa.dirs) and aa.writes==0 and aa.privateWrites==0 and aa.adds==0 and #aa.commands==0)
        end
    end)
    test('selection guards, mixed confirmation and zero cancel side effects',function()
        local a,p,b=setup()
        a.noTarget=true;run(a,b);assert(has(a,'请先选择'))
        a.noTarget=false
        local d=derivative(a,p,'/images/night.tif');a.selected={d};run(a,b);assert(has(a,'请改用 Re-edit'))
        a.selected={p,d,a:photo('/images/foo.jpg','JPG')};run(a,b)
        assert(has(a,'1 张原 RAW、1 张衍生图') and has(a,'只处理原 RAW') and has(a,'非 RAW/DNG'))
        assert(not next(a.dirs) and a.privateWrites==0 and #a.commands==0)
        a.answers={true};run(a,b)
        assert(#a.manifest.items==1 and a.adds==1)
        a.selected={p};run(a,b,'re_edit');assert(has(a,'处理原 RAW 请改用'))
        a.selected={p,d};run(a,b,'re_edit');assert(has(a,'只处理衍生图'))
    end)
    test('RAW/DNG offline and smart preview checks, time failures and inferred log',function()
        local a,p,b=setup();p.online=false;p.smart=true;run(a,b)
        assert(has(a,'接回原卷') and #a.commands==0)
        p.online=true;p.format='DNG';p.dateTimeOriginalISO8601=nil;p.dateTimeDigitizedISO8601='bad'
        run(a,b);assert(has(a,'检查拍摄时间'))
        p.dateTimeDigitizedISO8601='2020-03-04T05:06';a.offset=function()return '+09:00'end
        run(a,b);assert(a.manifest.items[1].dateTimeOriginal=='2020-03-04T05:06:00+09:00')
        assert(table.concat(a.logs):find('offsetInferred=true',1,true))
    end)
    test('independent keys for master and clones, existing owner preserved on reversed selection',function()
        local a,p,b=setup();local q=a:photo(p.path);q.copy='Copy 1'
        p.key=a:uuid();p.owner=p.uuid;q.key=p.key;q.owner=p.uuid
        a.selected={q,p};run(a,b)
        assert(p.key~=q.key and q.owner==q.uuid and a.privateWrites==1)
        local k=q.key;a.selected={q};run(a,b);assert(q.key==k and a.adds==3)
        local r=a:photo(p.path);r.key=p.key;r.copy='legacy';a.selected={r};run(a,b)
        assert(r.key~=p.key and r.owner==r.uuid)
    end)
    test('re-edit resolves moved RAW; recipe path fallback detects ambiguous virtual copies',function()
        local a,p,b=setup()
        local d=derivative(a,p,'/other/original.tif')
        p.path='/moved/old.nef';a.selected={d};a.readOnlyPath='/other'
        run(a,b,'re_edit');assert(a.manifest.items[1].newTiffPath=='/moved/old-spektra.tif')
        local old=p.uuid;p.uuid=a:uuid();p.owner=p.uuid
        local store=S.new(a);local doc={bridgeSchema=1,recipeKey=p.key,revision=d.rev,
            source={rawPath=p.path,lrPhotoUuid=old,virtualCopyName=J.null}}
        a:atomic(store.support..'/recipes/'..p.key..'/'..d.rev..'.json',J.encode(doc))
        assert(b:source(d).photo==p)
        local q=a:photo(p.path);q.owner=q.uuid;q.key=p.key
        assert(not b:source(d))
        d.rev='../../escape';assert(not b:source(d))
    end)
    test('duplicate branch selections, incomplete derivative, offline TIFF and source',function()
        local a,p,b=setup()
        local d,e=derivative(a,p,'/a.tif'),derivative(a,p,'/b.tif')
        a.selected={d,e};run(a,b,'re_edit')
        assert(has(a,'分次 Re-edit') and has(a,'/a.tif') and has(a,'/b.tif') and #a.commands==0)
        a.selected={d};d.online=false;d.smart=true;run(a,b,'re_edit');assert(has(a,'智能预览'))
        d.online=true;p.online=false;run(a,b,'re_edit');assert(has(a,'原件离线'))
        d.key=nil;run(a,b,'re_edit');assert(has(a,'缺少完整来源'))
    end)
    test('lock advisory admission and kernel busy result, bad bundle',function()
        local a,p,b=setup();local lock=b.store.support..'/active.lock'
        a:atomic(lock,J.encode{pid=123,sessionId=a:uuid()});a.live=true
        run(a,b);assert(has(a,'busy') and #a.commands==0)
        a.answers={true};a.onReturn=function(self,m,r)r.status='busy';r.outputs=J.array();r.error='Locked'end
        run(a,b);assert(a.adds==0 and has(a,'Locked') and a:read(lock))
        a.live=false;a.onReturn=nil;run(a,b);assert(a.adds==1)
        a.invalid=true;run(a,b);assert(has(a,'Spectral Film Simulation 选择 SpektraLab LR Bridge.app'))
    end)
    test('nonzero exit, collisions, inherited metadata and disabled inheritance',function()
        local a,p,b=setup();a.exitCode=1
        p.rating=0;p.label='本地标签';a:atomic('/images/夜.1-spektra.tif','existing')
        run(a,b);local d=a:byPath('/images/夜.1-spektra-2.tif')
        assert(d and d.rating==0 and d.label==p.label and d.keywords==p.keywords and d.stack==p and d.position=='above')
        assert(d.film=='F' and d.paper=='P' and d.filmEdgeFormat=='135' and d.key==p.key and d.owner==p.uuid)
        local other,q,bb=setup();q.rating=0;other.prefs.inheritMetadata=false;run(other,bb)
        assert(other:byPath('/images/夜.1-spektra.tif').rating~=0)
    end)
    test('overwrite keeps entity and classification; bridge can switch to new version',function()
        local a,p,b=setup();local d=derivative(a,p,'/else/version.tif');local old=d.rev
        a.selected={d};a.prefs.defaultWriteMode='overwrite';d.rating=1;d.label='Edited';run(a,b,'re_edit')
        assert(a.adds==0 and d.rev~=old and d.rating==1 and d.label=='Edited')
        assert(has(a,'已原地覆盖；如缩略图未刷新，请重建预览或重启 Lightroom Classic'))
        a.dialogs={}
        a.onReturn=function(self,m,r)
            r.outputs[1].writeMode='new_version';r.outputs[1].outputPath='/else/夜.1-spektra-2.tif'
            self:atomic(r.outputs[1].outputPath,'new')
        end
        run(a,b,'re_edit');assert(a.adds==1 and a:byPath('/else/夜.1-spektra-2.tif').stack==p)
        assert(a.dialogs[#a.dialogs][1]=='Spectral Film Simulation · 已回导 1 张')
    end)
    test('mixed return counts only successful overwrites in bezel and warning summary',function()
        for _,warning in ipairs{false,true} do
            local a,p,b=setup()
            local q=a:photo('/else/b.NEF')
            a.selected={derivative(a,p,'/else/a.tif'),derivative(a,q,'/else/b.tif')}
            a.prefs.defaultWriteMode='overwrite'
            a.onReturn=function(self,m,r)
                local row=r.outputs[2]
                row.writeMode='new_version';row.outputPath=m.items[2].newTiffPath
                self:atomic(row.outputPath,'new')
                if warning then row.warning='fixture warning' end
            end
            run(a,b,'re_edit')
            assert(has(a,'已回导 2') and has(a,'1 张已原地覆盖；如缩略图未刷新'))
            if warning then assert(has(a,'fixture warning')) end
        end
    end)
    test('partial, failed and cancelled with saved/warning, unsaved rows and empty cancel',function()
        for _,status in ipairs{'partial','failed','cancelled'} do
            local a,p,b=setup();a.selected[2]=a:photo('/b.dng','DNG')
            a.onReturn=function(self,m,r)
                r.status=status;r.outputs[1].warning='latest unavailable'
                local bad=r.outputs[2];bad.status='skipped';bad.error='Cannot read RAW'
            end
            run(a,b);assert(a.adds==1 and has(a,'latest unavailable') and has(a,'Cannot read RAW'))
        end
        local a,p,b=setup();a.onReturn=function(self,m,r)r.status='cancelled';r.outputs=J.array()end
        run(a,b);assert(has(a,'已取消') and not next(a.prefs.pending))
    end)
    test('invalid header/duplicate row rejects entire batch before any catalog import',function()
        local a,p,b=setup();a.onReturn=function(self,m,r) r.outputs[2]=r.outputs[1] end;run(a,b)
        assert(a.writes==0 and a.adds==0 and not next(a.prefs.pending))
        local before=#a.dialogs;b:recover();b:recover();assert(#a.dialogs==before)
        a.catalog='/other.lrcat';b:recover();assert(a.writes==0)
    end)
    test('cancel and continue, TCC caption, detached automatic replay and catalog gating',function()
        local a,p,b=setup();a.cancelFirst=true;a.answers={false};a.sleepTicks=35
        run(a,b);assert(#a.scopes==2 and a.scopes[1].closed and a.scopes[2].caption:find('macOS') and a.adds==1)
        for _,gate in ipairs{'ready','locked','switched'} do
            a,p,b=setup();a.cancelFirst=true;a.answers={true}
            a.onReturn=function(self)self.locked=gate=='locked';if gate=='switched' then self.catalog='/other' end end
            run(a,b)
            if gate=='ready' then assert(a.adds==1 and a.timeout==15)
            else
                assert(a.adds==0 and next(a.prefs.pending));a.locked=false;a.catalog='/cats/test.lrcat'
                b:recover();assert(a.adds==1 and not next(a.prefs.pending))
            end
        end
    end)
    test('retry metadata write without duplicate import and prevent older revision regression',function()
        local a,p,b=setup();a.failField='paper';run(a,b)
        assert(a.adds==1 and next(a.prefs.pending) and has(a,'/images/夜.1-spektra.tif'))
        local fresh=a.pending;a.failField=nil;b:recover();assert(a.adds==1 and not next(a.prefs.pending))
        local d=a:byPath('/images/夜.1-spektra.tif')
        S.new(a):remember(fresh);b:recover();assert(a.adds==1)
        local newer=a:uuid();d.rev=newer;S.new(a):remember(fresh);b:recover()
        assert(d.rev==newer and next(a.prefs.pending))
    end)
    test('interruption compares snapshot, asks before unique revision adoption',function()
        local a,p,b=setup();local d=derivative(a,p,'/x.tif');local old=d.rev
        a.prefs.defaultWriteMode='overwrite';a.selected={d};a.noResult=true;a.sleepTicks=12
        a.onReturn=function(self,m,r)
            local rev=r.outputs[1].revision
            self:atomic(m.recipeStoreDir..'/'..p.key..'/'..rev..'.json',J.encode{
                bridgeSchema=1,recipeKey=p.key,revision=rev,parentRevision=old,createdAt=self:utc(),
                source={lrPhotoUuid=p.uuid},output={path=d.path},frameEdit={params={filmStock='F',printStock='P'}}})
        end
        a.answers={true};run(a,b,'re_edit')
        assert(has(a,'更新目录记录') and d.rev~=old and a.writes==1 and d.film=='F')
    end)
    test('interrupted new version offers only matching unpublished catalog target',function()
        local a,p,b=setup();a.noResult=true;a.sleepTicks=12
        a.onReturn=function(self,m,r)
            local row=r.outputs[1]
            self:atomic(m.recipeStoreDir..'/'..row.recipeKey..'/'..row.revision..'.json',J.encode{
                bridgeSchema=1,recipeKey=row.recipeKey,revision=row.revision,parentRevision=J.null,createdAt=self:utc(),
                source={lrPhotoUuid=p.uuid},output={path=row.outputPath},frameEdit={params={filmStock='F',printStock='P'}}})
        end
        run(a,b);assert(a.adds==0 and has(a,'忽略'))
        local before=#a.dialogs;b:recover();b:recover();assert(#a.dialogs==before and not next(a.prefs.pending))
    end)
    test('confirmed interrupted import repairs a second-gate failure without asking again',function()
        local a,p,b=setup();a.noResult=true;a.sleepTicks=14;a.deferVisibility=true
        a.failField='paper';a.answers={true}
        a.onReturn=function(self,m,r)
            local row=r.outputs[1]
            self:atomic(m.recipeStoreDir..'/'..row.recipeKey..'/'..row.revision..'.json',J.encode{
                bridgeSchema=1,recipeKey=row.recipeKey,revision=row.revision,parentRevision=J.null,createdAt=self:utc(),
                source={lrPhotoUuid=p.uuid},output={path=row.outputPath},frameEdit={params={filmStock='F',printStock='P'}}})
        end
        run(a,b);assert(a.adds==1 and next(a.prefs.pending))
        a.failField=nil;b:recover()
        local d=a:byPath('/images/夜.1-spektra.tif')
        assert(d.rev and d.paper=='P' and a.adds==1 and not next(a.prefs.pending))
    end)
    test('same-path overwrite selects original catalog UUID even if path lookup returns another entity',function()
        local a,p,b=setup();local other=derivative(a,p,'/dup.tif')
        local d=derivative(a,p,'/dup.tif')
        local otherRev,dRev=other.rev,d.rev
        a.selected={d};a.prefs.defaultWriteMode='overwrite';run(a,b,'re_edit')
        assert(other.rev==otherRev and d.rev~=dRev and a.adds==0)
    end)
    test('batch collision preserves the older witnessed owner',function()
        local a,p,b=setup();local q=a:photo(p.path)
        local key=a:uuid();p.key=key;p.owner=p.uuid;q.key=key;q.owner=q.uuid
        a.selected={q,p};run(a,b);assert(p.key==key and q.key~=key)
        local prev=a.manifest.sessionId
        a.selected={p};run(a,b);assert(a.manifest.sessionId~=prev)
    end)
    test('interrupted overwrite unchanged, ambiguous or unrelated revision requires no catalog writes',function()
        for _,scenario in ipairs{'unchanged','multiple','unrelated'} do
            local a,p,b=setup()
            local d=derivative(a,p,'/test.tif');local old=d.rev
            a.selected={d};a.prefs.defaultWriteMode='overwrite';a.noResult=true;a.sleepTicks=14
            a.onReturn=function(self,m,r,pending)
                if scenario=='unchanged' then
                    local snapshot=pending.snapshots['1']
                    self.files[d.path].size=snapshot.size;self.files[d.path].mtime=snapshot.mtime
                else
                    for _=1,2 do
                        local id=a:uuid()
                        self:atomic(m.recipeStoreDir..'/'..p.key..'/'..id..'.json',J.encode{
                            bridgeSchema=1,recipeKey=p.key,revision=id,parentRevision=old,
                            createdAt=scenario=='multiple' and self:utc() or '2010-01-01T00:00:00Z',
                            source={lrPhotoUuid=p.uuid},output={path=d.path}})
                    end
                end
            end
            run(a,b,'re_edit')
            assert(d.rev==old and a.writes==0 and not has(a,'更新目录记录'))
            assert(has(a,scenario=='unchanged' and '未发现覆盖目标变动' or '人工核对'))
        end
    end)
    test('no result and no candidate terminates without repeated recovery dialogs',function()
        local a,p,b=setup();a.noResult=true;a.sleepTicks=14;run(a,b)
        local before=#a.dialogs;b:recover();b:recover()
        assert(before>0 and #a.dialogs==before and not next(a.prefs.pending))
    end)
    test('overwrite recognizes NFC and NFD for result and interrupted recipe',function()
        for _,interrupted in ipairs{false,true} do
            local a,p,b=setup();local d=derivative(a,p,'/café.tif');local nfd='/café.tif'
            local old=d.rev
            a.selected={d};a.prefs.defaultWriteMode='overwrite';a.noResult=interrupted;a.sleepTicks=14
            a.onReturn=function(self,m,r)
                local row=r.outputs[1];row.outputPath=nfd;self.files[nfd]=self.files[d.path]
                self:atomic(m.recipeStoreDir..'/'..p.key..'/'..row.revision..'.json',J.encode{
                    bridgeSchema=1,recipeKey=p.key,revision=row.revision,parentRevision=old,createdAt=self:utc(),
                    source={lrPhotoUuid=p.uuid},output={path=nfd},frameEdit={params={filmStock='F',printStock='P'}}})
            end
            a.answers={true};run(a,b,'re_edit')
            assert(d.rev~=old and d.film=='F' and a.adds==0 and not next(a.prefs.pending))
        end
    end)
    test('new photo becomes visible after add gate and metadata retry heals incomplete import',function()
        for _,fail in ipairs{false,true} do
            local a,p,b=setup();a.deferVisibility=true
            if fail then a.failField='paper' end
            run(a,b)
            local d=assert(a:byPath('/images/夜.1-spektra.tif'))
            if fail then
                assert(not d.rev and a.pending.added['1']==d.path)
                a.failField=nil;b:recover()
            end
            assert(a.writes>=2 and a.adds==1 and d.rev and d.key==p.key and d.owner==p.uuid)
            assert(d.film=='F' and d.paper=='P' and d.keywords==p.keywords and not next(a.prefs.pending))
        end
    end)
    test('abandon and capped retries remove only the pending registration',function()
        for _,manual in ipairs{false,true} do
            local a,p,b=setup();a.failField='paper';run(a,b)
            local path='/images/夜.1-spektra.tif';local dir=a.pending.dir
            if manual then
                a.answers={true};b:abandon()
            else
                b:recover();assert(next(a.prefs.pending))
                b:recover();assert(has(a,'三次回导失败'))
            end
            local count=#a.dialogs;b:recover()
            assert(not next(a.prefs.pending) and count==#a.dialogs and a:isFile(path) and a:safeDir(dir))
        end
    end)
    test('malformed JSON archives once without a catalog write',function()
        local a,p,b=setup()
        a.onReturn=function(self,m) self.noResult=true;self:atomic(m.resultPath,'{invalid') end
        run(a,b);local n=#a.dialogs;b:recover();b:recover()
        assert(a.writes==0 and not next(a.prefs.pending) and #a.dialogs==n and has(a,'有效的 JSON'))
    end)
    test('Develop explains derivative routing with JPEG, offline RAW or valid RAW',function()
        local a,p,b=setup();local d=derivative(a,p,'/derivative.tif')
        a.selected={d,a:photo('/not-raw.jpg','JPG')};run(a,b)
        assert(has(a,'Re-edit in Spectral Film Simulation...') and has(a,'/not-raw.jpg'))
        p.online=false;a.dialogs={};a.selected={d,p};run(a,b)
        assert(has(a,'Re-edit in Spectral Film Simulation...') and has(a,'原件离线'))
        p.online=true;a.dialogs={};run(a,b)
        assert(has(a,'衍生图将被跳过') and has(a,'Re-edit in Spectral Film Simulation...') and #a.commands==0)
    end)
    test('fresh process sees own session lock while monitor remains responsive',function()
        local a,p,b=setup()
        local exec=a.execute
        function a:execute(command)
            local id=next(self.prefs.pending)
            self:atomic(b.store.support..'/active.lock',J.encode{sessionId=id,pid=333})
            return exec(self,command)
        end
        run(a,b);assert(a.scopes[1].caption:find('Save to Lightroom') and a.scopes[1].closed)
    end)
    test('quick missing result classified as launch failure',function()
        local a,p,b=setup();a.noResult=true;a.sleepTicks=0;run(a,b);assert(has(a,'无法启动') and a.writes==0)
    end)
end
