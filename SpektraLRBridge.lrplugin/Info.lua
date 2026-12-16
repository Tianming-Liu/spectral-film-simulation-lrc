-- SPDX-License-Identifier: GPL-3.0-or-later
local menus = {
    { title = 'Open in Spectral Film Bridge...', file = 'OpenSmart.lua', enabledWhen = 'photosSelected' },
    { title = 'Develop in Spectral Film Bridge (RAW)...', file = 'DevelopRaw.lua', enabledWhen = 'photosSelected' },
    { title = 'Re-edit in Spectral Film Bridge...', file = 'ReEdit.lua', enabledWhen = 'photosSelected' },
}
return {
    LrSdkVersion = 14.0, LrSdkMinimumVersion = 13.0,
    LrToolkitIdentifier = 'com.spektralab.lrbridge', LrPluginName = 'Spectral Film Bridge',
    VERSION = { major = 0, minor = 3, revision = 0 },
    LrExportMenuItems = menus, LrLibraryMenuItems = menus,
    LrMetadataProvider = 'MetadataDef.lua', LrMetadataTagsetFactory = 'MetadataTagset.lua',
    LrPluginInfoProvider = 'PluginInfoProvider.lua',
}
