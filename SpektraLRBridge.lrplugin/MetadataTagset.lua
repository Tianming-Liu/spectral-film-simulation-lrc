-- SPDX-License-Identifier: GPL-3.0-or-later
local fields = {}
for _, name in ipairs { 'film', 'paper', 'filmEdgeFormat', 'revision', 'recipeKey' } do
    fields[#fields + 1] = 'com.spektralab.lrbridge.spk_' .. name
end
return { title = 'SpektraLab', id = 'spektralab', items = fields }
