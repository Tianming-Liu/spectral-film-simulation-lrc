-- SPDX-License-Identifier: GPL-3.0-or-later
local function field(id, title, browse)
    return { id = 'spk_' .. id, title = title, dataType = 'string', readOnly = true,
             searchable = true, browsable = browse }
end
return {
    schemaVersion = 1,
    updateFromEarlierSchemaVersion = function() end,
    metadataFieldsForPhotos = {
        field('recipeKey', 'Recipe Key', false), field('sourceUuid', 'Source UUID', false),
        field('revision', 'Revision', false), field('film', 'Film', true),
        field('paper', 'Paper', true), field('filmEdgeFormat', 'Film Edge', true),
    },
}
