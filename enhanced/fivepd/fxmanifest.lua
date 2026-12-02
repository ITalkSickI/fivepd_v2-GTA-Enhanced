fx_version 'cerulean'
game 'gta5'

author 'FivePD'
description 'FivePD 2.0 with GTA V Enhanced compatibility fixes'
version '2.0.0-enhanced.19'

ui_page 'Libraries/FivePD.Nui/index.html'
client_scripts {
    'Libraries/FivePD.Client/FivePD.Client.net.dll',
    'LegacyPatrol/client.lua',
    'ClassicMdt/client.lua'
}
server_scripts {
    'Libraries/FivePD.Server.Enhanced/FivePD.Server.net.dll',
    -- Clears player-scoped state before Enhanced reuses a server ID.
    'Libraries/FivePD.Server.Enhanced/FivePD.EnhancedCompat.net.dll'
}

-- Server-side VFS metadata. Add custom localization and add-on entries here.
fivepd_localization 'Localizations/en-US.json'
fivepd_localization 'Localizations/en-US-TEST.json'
fivepd_localization 'Localizations/hu-HU.json'
fivepd_addon 'Libraries/Addons/LegacyPatrol/metadata.yaml'

files {
    'Libraries/FivePD.Client/**/*',
    'Libraries/FivePD.Nui/**/*',
    'Localizations/**/*',
    'LegacyPatrol/layout.json',
    'ClassicMdt/ui/*'
}

-- Config stays server-only because general.yaml contains database credentials.
-- FivePD already removes the Database block before sending settings to a client.

-- FivePD relies on state awareness. Enhanced always runs OneSync in big mode;
-- this also fails fast on an incompatible Legacy server configuration.
dependency '/onesync'

-- Do not ship CitizenFX.Core.Server or old System.* framework assemblies with
-- this resource. Enhanced supplies a matching CitizenFX/.NET 10 runtime.
-- The unique directory also isolates Enhanced from stale DLLs left by an
-- overlay/FTP update of the original Libraries/FivePD.Server directory.

-- Use the same secure NUI behavior on Legacy and Enhanced.
nui_callback_strict_mode 'true'
