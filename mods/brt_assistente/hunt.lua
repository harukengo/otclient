-- BRTibia Assistente - Hunt: analisador (xp, loot, gastos, lucro por hora) e seguranca (alarmes)

HUNT = {}

local GOLD = {[3031] = 1, [3035] = 100, [3043] = 10000}
local sessao              -- {inicio, expInicio, loot = gp, gasto = gp, mortos = {nome = n}, itens = {nome = n}}
local qtdAnterior = {}    -- contagem de supplies no tique anterior (para calcular o gasto)
local precoNome           -- nome do item (minusculo) -> preco que o NPC paga
local painel, rotulos = nil, {}
local ultimoAlarme = {}
local vistos = {}         -- players ja avisados (nome -> t)
local ultimaAtualizacao = 0

local function C() return cfg and cfg.hunt end

function HUNT.padrao()
    return {alarmePlayer = true, alarmePk = true, pausarComPk = true, alarmePm = true, alarmeHp = 30,
        pausarComPlayer = false, amigos = ''}
end

local function precoCompra(id)
    local melhor
    for _, l in ipairs(BRT_LOJAS or {}) do
        local p = l.vende and l.vende[id]
        if p and (not melhor or p < melhor) then melhor = p end
    end
    return melhor
end

local function montarPrecoNome()
    precoNome = {}
    -- nomes dos itens vendidos (das lojas) e o que os NPCs pagam por id
    for _, l in ipairs(BRT_LOJAS or {}) do
        for id, nome in pairs(l.nomes or {}) do
            if BRT_PRECOS and BRT_PRECOS[id] then precoNome[nome:lower()] = BRT_PRECOS[id] end
        end
    end
    for nome, p in pairs(BRT_PRECOS_NOME or {}) do precoNome[nome:lower()] = p end
end

function HUNT.zerar()
    local player = g_game.getLocalPlayer()
    sessao = {inicio = MOTOR.agora(), expInicio = (player and g_game.isOnline()) and player:getExperience() or 0, loot = 0, gasto = 0,
        mortos = {}, itens = {}}
    qtdAnterior = MOTOR.contarItens()
    if painel then HUNT.atualizar() end
end

-- "Loot of a dragon: 2 gold coins, a dragon ham, a steel shield"
local function lerLoot(nomeMonstro, resto)
    if not precoNome then montarPrecoNome() end
    sessao.mortos[nomeMonstro] = (sessao.mortos[nomeMonstro] or 0) + 1
    if resto:match('^nothing') then return end
    for parte in (resto .. ','):gmatch('%s*([^,]+),') do
        parte = parte:gsub('%.$', '')
        local qtd, nome = parte:match('^(%d+) (.+)$')
        if not qtd then nome = parte:gsub('^an? ', '') qtd = 1 end
        qtd = tonumber(qtd) or 1
        nome = nome:lower()
        local valor = 0
        if nome:find('^gold coin') then valor = qtd
        elseif nome:find('^platinum coin') then valor = qtd * 100
        elseif nome:find('^crystal coin') then valor = qtd * 10000
        else
            local p = precoNome[nome] or precoNome[nome:gsub('s$', '')] or precoNome[nome:gsub('es$', '')]
            valor = (p or 0) * qtd
        end
        sessao.loot = sessao.loot + valor
        local chave = nome:gsub('s$', '')
        sessao.itens[chave] = (sessao.itens[chave] or 0) + qtd
    end
end

local function alarme(chave, texto, pausar)
    local t = MOTOR.agora()
    if t - (ultimoAlarme[chave] or -30000) < 15000 then return end
    ultimoAlarme[chave] = t
    if modules.game_textmessage then modules.game_textmessage.displayGameMessage('[ALARME] ' .. texto) end
    pcall(function() g_window.flash() end)
    if pausar and not MOTOR.pausado then MOTOR.pausar(true) end
end

-- o servidor manda "Loot of ..." no canal Loot (ou no Server Log): ouve os dois
local aoTexto
local function aoFalarLoot(nome, nivel, modo, texto) if type(texto) == 'string' and texto:find('^Loot of') then aoTexto(modo, texto) end end
aoTexto = function(mode, texto)
    if not sessao or type(texto) ~= 'string' then return end
    local primeira = texto:match('^[^\n]*')
    local nome, resto = primeira:match('^Loot of an? ([^:]+): (.*)$')
    if not nome then nome, resto = primeira:match('^Loot of ([^:]+): (.*)$') end
    if nome then lerLoot(nome, resto) end
    -- autoloot do servidor: "AutoLoot Colleted: 25 gold coins."
    local gold = texto:match('AutoLoot Colleted: (%d+) gold')
    if gold and sessao then sessao.loot = sessao.loot + tonumber(gold) end
end

local function aoFalar(nome, nivel, modo, texto)
    local c = C()
    if not c or not c.alarmePm then return end
    local player = g_game.getLocalPlayer()
    if modo == MessageModes.PrivateFrom and player and nome ~= player:getName() then
        alarme('pm' .. nome, 'Mensagem privada de ' .. nome .. ': ' .. tostring(texto):sub(1, 60))
    end
end

local function ehAmigo(c, nome)
    local lista = ',' .. (c.amigos or ''):lower():gsub('%s*,%s*', ',') .. ','
    return lista:find(',' .. nome:lower() .. ',', 1, true) ~= nil
end

local function tick(player, pausado)
    local c = C()
    if not c or not sessao then return end
    local t = MOTOR.agora()
    -- a experiencia chega do servidor depois do login: so comeca a contar quando ela aparece
    if (sessao.expInicio or 0) <= 0 and player:getExperience() > 0 then
        sessao.expInicio = player:getExperience()
        sessao.inicio = t
    end
    -- gasto de supplies (potions/runas/municao que sumiram das bags, a preco de compra no NPC)
    if t - ultimaAtualizacao >= 1000 then
        ultimaAtualizacao = t
        local qtd = MOTOR.contarItens()
        for id, antes in pairs(qtdAnterior) do
            local agora = qtd[id] or 0
            if agora < antes and not GOLD[id] then
                local p = precoCompra(id)
                -- so conta o que e supply (tem preco de compra) e sumiu aos poucos (nao foi guardado)
                if p and antes - agora <= 5 then sessao.gasto = sessao.gasto + (antes - agora) * p end
            end
        end
        qtdAnterior = qtd
        if painel and painel:isVisible() then HUNT.atualizar() end
    end
    -- seguranca
    if not MOTOR.morto(player) and c.alarmeHp and MOTOR.hp(player) <= (tonumber(c.alarmeHp) or 0) then
        alarme('hp', string.format('HP baixo (%d%%)', MOTOR.hp(player)))
    end
    if (c.alarmePlayer or c.alarmePk) and t - (HUNT.ultimaVarredura or 0) >= 500 then
        HUNT.ultimaVarredura = t
        local pp = player:getPosition()
        for _, cr in ipairs(g_map.getSpectators(pp, false)) do
            if cr:isPlayer() and not cr:isLocalPlayer() and not ehAmigo(c, cr:getName()) and cr:getShield() == ShieldNone then
                local skull = cr:getSkull()
                local pk = skull == SkullWhite or skull == SkullRed or skull == SkullBlack or skull == SkullYellow
                if pk and c.alarmePk then
                    alarme('pk' .. cr:getName(), 'PK na tela: ' .. cr:getName(), c.pausarComPk)
                elseif c.alarmePlayer and t - (vistos[cr:getName()] or -120000) > 120000 then
                    vistos[cr:getName()] = t
                    alarme('pl' .. cr:getName(), 'Player na tela: ' .. cr:getName(), c.pausarComPlayer)
                end
            end
        end
    end
end

---------------------------------------------------------------- aba Hunt
local function fmt(n)
    n = math.floor(n or 0)
    local s = tostring(math.abs(n)):reverse():gsub('(%d%d%d)', '%1.'):reverse():gsub('^%.', '')
    return (n < 0 and '-' or '') .. s
end

function HUNT.atualizar()
    if not painel or not sessao or not rotulos.tempo then return end
    local player = g_game.getLocalPlayer()
    local seg = math.max(1, (MOTOR.agora() - sessao.inicio) / 1000)
    local horas = math.max(seg, 120) / 3600
    local exp = player and (player:getExperience() - sessao.expInicio) or 0
    rotulos.tempo:setText(string.format('Tempo: %02d:%02d:%02d', seg / 3600, seg % 3600 / 60, seg % 60))
    rotulos.exp:setText(string.format('XP: %s   (%s por hora)', fmt(exp), fmt(exp / horas)))
    rotulos.loot:setText(string.format('Loot: %s gp   (%s por hora)', fmt(sessao.loot), fmt(sessao.loot / horas)))
    rotulos.gasto:setText(string.format('Gasto com supplies: %s gp   (%s por hora)', fmt(sessao.gasto), fmt(sessao.gasto / horas)))
    local lucro = sessao.loot - sessao.gasto
    rotulos.lucro:setText(string.format('Lucro: %s gp   (%s por hora)', fmt(lucro), fmt(lucro / horas)))
    rotulos.lucro:setColor(lucro >= 0 and '#80ff80' or '#ff7070')
    local m = {}
    for nome, n in pairs(sessao.mortos) do m[#m + 1] = {nome, n} end
    table.sort(m, function(a, b) return a[2] > b[2] end)
    local t = {}
    for i = 1, math.min(8, #m) do t[#t + 1] = m[i][2] .. 'x ' .. m[i][1] end
    rotulos.mortos:setText('Monstros: ' .. (#t > 0 and table.concat(t, ', ') or '-'))
end

function HUNT.criarPainel(cont)
    painel = g_ui.createWidget('BrtPainelBot', cont)
    local col = UIX.coluna(painel)
    col:fill('parent')
    local c = C()
    local s1 = UIX.secao(col, 'Analisador da hunt')
    rotulos = {}
    rotulos.tempo = UIX.texto(s1, '', '#ffffff')
    rotulos.exp = UIX.texto(s1, '', '#c8e0ff')
    rotulos.loot = UIX.texto(s1, '', '#ffe08a')
    rotulos.gasto = UIX.texto(s1, '', '#ffb0a0')
    rotulos.lucro = UIX.texto(s1, '', '#80ff80')
    rotulos.mortos = UIX.texto(s1, '', '#c8c8c8')
    local l0 = UIX.linha(s1, 22)
    UIX.botao(l0, 'Zerar (nova hunt)', HUNT.zerar)
    UIX.texto(s1, 'Loot pelo preco que os NPCs do servidor pagam; gasto pelo preco de compra das potions/runas/municao.', '#8a8a8a')

    local s2 = UIX.secao(col, 'Seguranca', '#e0505066')
    local l1 = UIX.linha(s2, 22)
    UIX.check(l1, 'Alarme de player na tela', c.alarmePlayer, function(v) c.alarmePlayer = v salvarCfg() end, 200)
    UIX.check(l1, 'e pausar tudo', c.pausarComPlayer, function(v) c.pausarComPlayer = v salvarCfg() end, 120)
    local l2 = UIX.linha(s2, 22)
    UIX.check(l2, 'Alarme de PK (skull) na tela', c.alarmePk, function(v) c.alarmePk = v salvarCfg() end, 200)
    UIX.check(l2, 'e pausar tudo', c.pausarComPk, function(v) c.pausarComPk = v salvarCfg() end, 120)
    local l3 = UIX.linha(s2, 22)
    UIX.check(l3, 'Alarme de mensagem privada', c.alarmePm, function(v) c.alarmePm = v salvarCfg() end, 230)
    UIX.texto(l3, 'Alarme de HP abaixo de (%):')
    UIX.edit(l3, tostring(c.alarmeHp or 30), 40, function(t) c.alarmeHp = UIX.numero(t, 30, 0, 99) salvarCfg() end)
    local l4 = UIX.linha(s2, 22)
    UIX.texto(l4, 'Amigos (nao avisam; separados por virgula):')
    UIX.edit(l4, c.amigos or '', 320, function(t) c.amigos = t salvarCfg() end)
    UIX.texto(s2, 'Pausar tudo = cura, alvos e cavebot param (tecla Pause volta). O cavebot tambem para em PZ de PK.', '#8a8a8a')
    HUNT.atualizar()
    return painel
end

function HUNT.iniciar()
    disconnect(g_game, {onTalk = aoFalarLoot})
    disconnect(g_game, {onTextMessage = aoTexto, onTalk = aoFalar})
    if cfg then
        cfg.hunt = type(cfg.hunt) == 'table' and cfg.hunt or HUNT.padrao()
        for k, v in pairs(HUNT.padrao()) do if cfg.hunt[k] == nil then cfg.hunt[k] = v end end
    end
    HUNT.zerar()
    vistos, ultimoAlarme = {}, {}
    MOTOR.registrar('hunt', 50, tick)
    connect(g_game, {onTalk = aoFalarLoot})
    connect(g_game, {onTextMessage = aoTexto, onTalk = aoFalar})
end

function HUNT.parar()
    MOTOR.remover('hunt')
    disconnect(g_game, {onTalk = aoFalarLoot})
    connect(g_game, {onTextMessage = aoTexto, onTalk = aoFalar})
    painel, rotulos = nil, {}
end

function HUNT.resumo()
    if not sessao then return nil end
    local horas = math.max(120, (MOTOR.agora() - sessao.inicio) / 1000) / 3600
    local player = g_game.getLocalPlayer()
    local exp = player and (player:getExperience() - sessao.expInicio) or 0
    return {expH = exp / horas, lucroH = (sessao.loot - sessao.gasto) / horas}
end
