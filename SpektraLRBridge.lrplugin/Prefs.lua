-- SPDX-License-Identifier: GPL-3.0-or-later
local M = {}
function M.init(p, home, exists)
    local defaults = { defaultWriteMode = 'new_version', inheritMetadata = true,
        keepFailedRequests = true, requestRetentionDays = 7, debugLog = false, pending = {} }
    for k, v in pairs(defaults) do if p[k] == nil then p[k] = v end end
    if p.defaultWriteMode ~= 'overwrite' then p.defaultWriteMode = 'new_version' end
    if p.bridgeAppPath == nil or p.bridgeAppPath == '' then
        p.bridgeAppPath = ''
        for _, root in ipairs { '/Applications', home .. '/Applications' } do
            local path = root .. '/SpektraLab LR Bridge.app'
            if exists(path) then p.bridgeAppPath = path; break end
        end
    end
    return p
end
return M
