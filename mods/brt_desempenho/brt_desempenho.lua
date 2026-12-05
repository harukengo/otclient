-- BRTibia - perfil de desempenho (uso pessoal)
-- Aplica UMA vez as opcoes mais leves do cliente. Depois disso voce pode mudar qualquer
-- coisa em Opcoes normalmente: a sua escolha e respeitada.
-- Ctrl+Alt+P  = aplica o perfil de novo (mostra aviso na tela)
-- Ctrl+Alt+O  = mostra/esconde o contador de FPS e ping

local VERSAO = 1 -- aumente para forcar reaplicar em todos os seus PCs

-- chave = opcao do client_options | valor = valor aplicado
local PERFIL = {
    vsync                   = false, -- vsync segura o FPS e aumenta o atraso do clique
    backgroundFrameRate     = 144,   -- teto de FPS estavel (0/501 = sem limite; 60 = notebook fraco)
    optimizeFps             = true,  -- otimizacoes internas de desenho
    forceEffectOptimization = true,  -- corta efeitos repetidos quando ha muitos na tela (war, GFB)
    enableLights            = false, -- sem iluminacao: menos GPU e caverna sempre clara
    antialiasingMode        = 0,     -- 0 = sem suavizacao (mais leve e pixel nitido)
    floatingEffect          = false,
    drawEffectOnTop         = false,
    floorFading             = 0,     -- troca de andar instantanea
    displayHarmony          = false, -- recurso de monk (versoes novas); inutil no 8.60
    consoleMaxLines         = 100,
    asyncTxtLoading         = true,  -- o Tibia.spr do BRTibia e grande; economiza ~400 MB de RAM
}

local function aplicar(avisar)
    local opt = modules.client_options
    if not opt or not opt.setOption or not modules.game_interface then
        return false
    end
    for chave, valor in pairs(PERFIL) do
        -- pcall: se uma opcao nao existir nesta versao do cliente, as outras continuam
        pcall(opt.setOption, chave, valor, true)
    end
    g_settings.set('brtDesempenhoVersao', VERSAO)
    g_settings.save()
    if avisar and modules.game_textmessage and g_game.isOnline() then
        modules.game_textmessage.displayGameMessage('[BRTibia] Perfil de desempenho aplicado.')
    end
    return true
end

local function alternarFps()
    local opt = modules.client_options
    if not opt or not opt.getOption then return end
    local v = not opt.getOption('showFps')
    pcall(opt.setOption, 'showFps', v)
    pcall(opt.setOption, 'showPing', v)
end

local evento

function init()
    -- espera o client_options terminar de carregar as opcoes salvas
    evento = scheduleEvent(function()
        evento = nil
        if g_settings.getNumber('brtDesempenhoVersao', 0) < VERSAO then
            aplicar(false)
        end
    end, 1500)
    g_keyboard.bindKeyDown('Ctrl+Alt+P', function() aplicar(true) end)
    g_keyboard.bindKeyDown('Ctrl+Alt+O', alternarFps)
end

function terminate()
    if evento then removeEvent(evento) evento = nil end
    g_keyboard.unbindKeyDown('Ctrl+Alt+P')
    g_keyboard.unbindKeyDown('Ctrl+Alt+O')
end
