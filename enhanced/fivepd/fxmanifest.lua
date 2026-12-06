fx_version 'cerulean'
game 'gta5'

description 'FivePD Classic Lua'
version '1.5.2-lua.7'

dependency '/onesync'
nui_callback_strict_mode 'true'
ui_page 'computer/index.html'

server_scripts {
    'server/config.lua',
    'server/store.lua',
    'server/scenes.lua',
    'server/mdt.lua',
    'server/main.lua'
}

client_scripts {
    'client/main.lua',
    'client/emotes.lua',
    'client/patrol.lua'
}

files {
    'computer/*'
}
