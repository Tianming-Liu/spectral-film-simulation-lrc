-- SPDX-License-Identifier: GPL-3.0-or-later
local J=require 'Json'
return function(test)
    test('JSON escapes, Unicode, deterministic numbers and containers',function()
        assert(J.decode('"\\uD83D\\uDE80\\/"')=='🚀/')
        local v=J.object{z=J.null,a=J.array{'中文\0\n"\\',9007199254740991},b=J.object(),c=J.array()}
        local text=J.encode(v)
        assert(text:match('^{"a"') and text:find('9007199254740991',1,true))
        local d=J.decode(text)
        assert(d.a[1]==v.a[1] and d.z==J.null and J.encode(d)==text and J.isArray(d.c))
        assert(J.decode('-2.5e+3')==-2500 and J.decode(' false ') == false)
    end)
    test('JSON rejects invalid input and ambiguous encoding',function()
        for _,s in ipairs{'','true false','01','1e','1.','+1','1e999','[1,]','{"a":1,"a":2}',
            '"\\uDC00"','"\\uD800a"','"\\uD800\\uD800"','"\\q"','"\0"','"\192\128"',
            '"\237\160\128"','"\244\144\128\128"','"\224\128\128"','"\240\128\128\128"',
            '\239\187\191{}',string.rep('[',65)..string.rep(']',65)} do assert(not pcall(J.decode,s),s) end
        local cycle={};cycle.self=cycle
        for _,v in ipairs{{},{[2]='x'},{[1]=1,x=1},cycle,math.huge,-math.huge,0/0,'\255'} do
            assert(not pcall(J.encode,v))
        end
    end)
end
