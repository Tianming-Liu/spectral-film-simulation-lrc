-- SPDX-License-Identifier: GPL-3.0-or-later
local J = { null = {} }
local array, object = {}, {}
function J.array(t) return setmetatable(t or {}, array) end
function J.object(t) return setmetatable(t or {}, object) end
function J.isArray(t) return getmetatable(t) == array end

local function utf8valid(s)
    local i = 1
    while i <= #s do
        local a = s:byte(i)
        local n = 0
        if a >= 194 and a <= 223 then n = 1
        elseif a >= 224 and a <= 239 then n = 2
        elseif a >= 240 and a <= 244 then n = 3
        elseif a >= 128 then error('invalid UTF-8 lead byte') end
        if n > 0 then
            local b = s:byte(i+1)
            assert(b and not ((a == 224 and b < 160) or (a == 237 and b >= 160)
                or (a == 240 and b < 144) or (a == 244 and b >= 144)), 'invalid UTF-8 scalar')
            for j = i+1, i+n do
                b = s:byte(j)
                assert(b and b >= 128 and b <= 191, 'invalid UTF-8 continuation')
            end
        end
        i = i + n + 1
    end
    return s
end

local escapes = { ['"']='\\"', ['\\']='\\\\', ['\b']='\\b', ['\f']='\\f',
                  ['\n']='\\n', ['\r']='\\r', ['\t']='\\t' }
local function quote(s)
    return '"' .. utf8valid(s):gsub('[%z\1-\31\\"]', function(c)
        return escapes[c] or string.format('\\u%04x', c:byte())
    end) .. '"'
end

function J.encode(value)
    local active = {}
    local function encode(v, depth)
        if v == J.null then return 'null' end
        local kind = type(v)
        if kind == 'string' then return quote(v) end
        if kind == 'boolean' then return tostring(v) end
        if kind == 'number' then
            assert(v == v and math.abs(v) < math.huge, 'nonfinite number')
            if math.floor(v) == v and math.abs(v) < 2^53 then return string.format('%d',v) end
            return (string.format('%.17g',v):gsub(',', '.'))
        end
        assert(kind == 'table' and depth <= 64 and not active[v], 'invalid JSON value or nesting')
        active[v] = true
        local mt = getmetatable(v)
        local keys, count, maximum = {}, 0, 0
        for k in pairs(v) do
            if type(k) == 'string' then keys[#keys+1] = k
            else
                assert(type(k)=='number' and k>=1 and k==math.floor(k),'invalid array key')
                count, maximum = count+1, math.max(maximum,k)
            end
        end
        local parts, result = {}, nil
        if mt == array or count > 0 then
            assert(mt ~= object and #keys == 0 and count == maximum, 'mixed or sparse array')
            for i=1,count do parts[i] = encode(v[i],depth+1) end
            result = '['..table.concat(parts,',')..']'
        else
            assert(mt == object or #keys>0, 'unmarked empty table')
            table.sort(keys)
            for i,k in ipairs(keys) do parts[i]=quote(k)..':'..encode(v[k],depth+1) end
            result = '{'..table.concat(parts,',')..'}'
        end
        active[v] = nil
        return result
    end
    return encode(value,1)
end

local function scalar(n)
    local out = {}
    if n < 128 then return string.char(n) end
    local bytes = n < 2048 and 2 or (n < 65536 and 3 or 4)
    for j=bytes,2,-1 do out[j]=128+n%64; n=math.floor(n/64) end
    out[1]=({[2]=192,[3]=224,[4]=240})[bytes]+n
    return string.char(unpack(out))
end
function J.decode(s)
    assert(type(s)=='string','expected JSON text')
    local i=1
    local function ws()
        local _,last=s:find('^[ \t\r\n]*',i)
        i=last+1
    end
    local function hex()
        local h=s:sub(i,i+3)
        assert(#h==4 and h:match('^%x+$'),'invalid unicode escape')
        i=i+4
        return tonumber(h,16)
    end
    local unescape={ ['"']='"',['\\']='\\',['/']='/',b='\b',f='\f',n='\n',r='\r',t='\t' }
    local function str()
        assert(s:sub(i,i)=='"','expected string')
        i=i+1
        local parts={}
        while true do
            local pos=assert(s:find('[%z\1-\31\\"]',i),'unterminated string')
            parts[#parts+1]=s:sub(i,pos-1)
            local c=s:sub(pos,pos)
            i=pos+1
            if c=='"' then return utf8valid(table.concat(parts)) end
            assert(c=='\\','unescaped control')
            c=s:sub(i,i)
            i=i+1
            if c=='u' then
                local n=hex()
                if n>=55296 and n<=56319 then
                    assert(s:sub(i,i+1)=='\\u','missing low surrogate')
                    i=i+2
                    local low=hex()
                    assert(low>=56320 and low<=57343,'invalid low surrogate')
                    n=65536+(n-55296)*1024+low-56320
                end
                assert(n<55296 or n>57343,'isolated surrogate')
                parts[#parts+1]=scalar(n)
            else parts[#parts+1]=assert(unescape[c],'invalid escape') end
        end
    end
    local function parse(depth)
        ws()
        local c=s:sub(i,i)
        if c=='"' then return str() end
        if c=='{' or c=='[' then
            assert(depth<=64,'too deeply nested')
            local obj=c=='{'
            local t=obj and J.object() or J.array()
            local close=obj and '}' or ']'
            i=i+1; ws()
            if s:sub(i,i)==close then i=i+1; return t end
            while true do
                local k=#t+1
                if obj then
                    k=str(); ws()
                    assert(t[k]==nil and s:sub(i,i)==':','duplicate key or missing colon')
                    i=i+1
                end
                t[k]=parse(depth+1); ws()
                c=s:sub(i,i); i=i+1
                if c==close then return t end
                assert(c==',','expected comma'); ws()
            end
        end
        for token,v in pairs({ ['true']=true,['false']=false,['null']=J.null }) do
            if s:sub(i,i+#token-1)==token then i=i+#token; return v end
        end
        local start=i
        if c=='-' then i=i+1 end
        local a,b=s:find('^%d+',i)
        assert(a and (a==b or s:sub(a,a)~='0'),'invalid number')
        i=b+1
        if s:sub(i,i)=='.' then
            a,b=s:find('^%.%d+',i); assert(a,'invalid fraction'); i=b+1
        end
        if s:sub(i,i):match('[eE]') then
            a,b=s:find('^[eE][+-]?%d+',i); assert(a,'invalid exponent'); i=b+1
        end
        local n=tonumber(s:sub(start,i-1))
        assert(n and math.abs(n)<math.huge,'invalid number')
        return n
    end
    local v=parse(1); ws()
    assert(i>#s,'trailing JSON data')
    return v
end
return J
