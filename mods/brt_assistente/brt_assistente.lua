-- BRTibia Assistente: o bot do BRTibia. Cura, suporte e lista de magias + as abas do bot (vBot:
-- principal, ferramentas, cavebot, alvos, vida/mana...). O editor de riscar o cavebot no mapa abre
-- por aqui (botao 'Riscar cavebot no mapa'). Abre com Alt+B, Ctrl+Alt+V ou pelo botao no painel.

-- grava e confere de verdade: writeFileContents devolve false (sem erro) quando nao consegue gravar
local function gravarArquivo(arq, txt)
    local ok, r = pcall(g_resources.writeFileContents, arq, txt)
    return ok and r ~= false
end

janela = nil
cfg = nil
local paineis, abas = {}, {}
local abasBot = {}        -- ['bot1'] = {tab = aba do vBot, nome}
local abaMostrada
local eventoVigia
local assinaturaCfg = ''
local eventoCura
local botao
local ultimo = {cura = 0, pot = 0, sup = 0, comida = 0}

VOCACOES = {{'Knight', 'k'}, {'Paladin', 'p'}, {'Sorcerer', 's'}, {'Druid', 'd'}}

POTIONS = {
    {'Health potion', 266}, {'Strong health potion', 236}, {'Great health potion', 239},
    {'Ultimate health potion', 7643}, {'Mana potion', 268}, {'Strong mana potion', 237},
    {'Great mana potion', 238}, {'Great spirit potion', 7642}, {'Ultimate healing rune', 3160},
    {'Intense healing rune', 3152},
}
COMIDAS = {{'Ham', 3582}, {'Meat', 3577}, {'Dragon ham', 3583}, {'Brown mushroom', 3725}, {'Fire mushroom', 3731}}

---------------------------------------------------------------- utilidades
function agora() return g_clock.millis() end

function msg(texto, falha)
    local tm = modules.game_textmessage
    if not tm then return end
    if falha then tm.displayFailureMessage(texto) else tm.displayStatusMessage(texto) end
end

function dica(texto)
    if janela then janela:getChildById('dica'):setText(texto or '') end
end

local function chaveCfg()
    local nome = g_game.getCharacterName() or 'padrao'
    return 'brtAssist_' .. nome:gsub('[^%w]', '_')
end

local function cfgPadrao()
    return {
        ligado = false, voc = 'k',
        magias = {{ativo = true, w = 'exura ico', lim = 80}},
        potions = {{ativo = true, id = 236, cond = 'hp', lim = 50}, {ativo = true, id = 237, cond = 'mp', lim = 30}},
        suporte = {
            haste = {ativo = false, w = 'utani hur'},
            shield = {ativo = false, w = 'utamo vita'},
            paralyze = {ativo = true, w = 'utani hur'},
            pox = {ativo = true, w = 'exana pox'},
            flam = {ativo = false, w = 'exana flam'},
            vis = {ativo = false, w = 'exana vis'},
            mort = {ativo = false, w = 'exana mort'},
            comida = {ativo = false, id = 3582},
        },
    }
end

function salvarCfg()
    if not cfg then return end
    local ok, txt = pcall(json.encode, cfg)
    if ok then g_settings.set(chaveCfg(), txt) end
end

local function carregarCfg()
    cfg = cfgPadrao()
    local txt = g_settings.getString(chaveCfg(), '')
    if txt ~= '' then
        local ok, t = pcall(json.decode, txt)
        if ok and type(t) == 'table' then
            for k, v in pairs(t) do cfg[k] = v end
            local base = cfgPadrao().suporte
            cfg.suporte = type(cfg.suporte) == 'table' and cfg.suporte or {}
            for k, v in pairs(base) do if type(cfg.suporte[k]) ~= 'table' then cfg.suporte[k] = v end end
            if type(cfg.magias) ~= 'table' then cfg.magias = {} end
            if type(cfg.potions) ~= 'table' then cfg.potions = {} end
        end
    end
end

function magiaPorPalavras(w)
    for _, m in ipairs(BRT_MAGIAS) do if m.w == w then return m end end
    return nil
end

function magiasDe(cat, voc)
    local r = {}
    for _, m in ipairs(BRT_MAGIAS) do
        if (not cat or m.cat == cat) and (not voc or m.voc:find(voc, 1, true)) then r[#r + 1] = m end
    end
    table.sort(r, function(a, b) if a.lv ~= b.lv then return a.lv < b.lv end return a.n < b.n end)
    return r
end

local function textoMagia(m) return string.format('%s  (%s)  %dmp', m.n, m.w, m.mp) end

local function nomeItem(id)
    for _, p in ipairs(POTIONS) do if p[2] == id then return p[1] end end
    return 'item ' .. id
end

---------------------------------------------------------------- motor de cura (100 ms)
local function pct(a, b) return b > 0 and (a * 100 / b) or 100 end

local function podeFalar(m, player)
    return m and player:getMana() >= (m.mp or 0)
end

local function falar(w) g_game.talk(w) end

-- recusa do servidor (vocacao/level errados para a potion ou magia): a regra fica de lado 1 min e o jogador
-- e avisado (o caso comum: vocacao errada na aba Cura, entao a cura usava potion/magia de outra vocacao)
recusadas = setmetatable({}, {__mode = 'k'})
ultimoUso = nil
local ultimoAvisoRecusa = 0
local NOMES_VOC_CURA = {k = 'Knight', p = 'Paladin', s = 'Sorcerer', d = 'Druid'}
function aoFalaRecusa(nome, nivel, modo, texto)
    local p = g_game.getLocalPlayer()
    if p and nome == p:getName() then aoRecusaCura(modo, texto) end
end
function aoRecusaCura(mode, texto)
    if type(texto) ~= 'string' or not ultimoUso or agora() - ultimoUso.t > 1500 then return end
    local recusa = texto:find('^Only ') or texto:find('vocation', 1, true) or texto:find('You cannot use this', 1, true)
        or texto:find('You do not have enough mana', 1, true) or texto:find('You need to learn this spell', 1, true)
        or texto:find('do not have this object', 1, true)
    if not recusa then return end
    -- recusa de potion fala de "fluid"/"object"; a de magia nao (evita culpar a regra errada: os icones tambem usam potion)
    local dePotion = texto:find('fluid', 1, true) or texto:find('object', 1, true)
    if (ultimoUso.pot and not dePotion) or (not ultimoUso.pot and dePotion) then return end
    recusadas[ultimoUso.r] = agora() + 60000
    if agora() - ultimoAvisoRecusa > 20000 then
        ultimoAvisoRecusa = agora()
        msg(string.format('[Assistente] Cura: o servidor recusou %s (%s). Vou usar as outras regras. Confira a vocacao na aba Cura (esta: %s).',
            tostring(ultimoUso.nome), texto:sub(1, 80), NOMES_VOC_CURA[cfg and cfg.voc] or '?'), true)
    end
    ultimoUso = nil
end

-- cura e suporte: roda dentro do motor unico (motor.lua), com os grupos de exhaust compartilhados
local function tickCura(player, pausado)
    if not cfg then return end
    local hp = MOTOR.hp(player)
    local mp = MOTOR.mp(player)
    local t = agora()

    if janela and janela:isVisible() and paineis.cura and t - (ultimo.barras or 0) > 300 then
        ultimo.barras = t
        local bh, bm = paineis.cura:getChildById('barraHp'), paineis.cura:getChildById('barraMp')
        bh:setPercent(math.floor(hp)) bh:setText(string.format('HP %d%%', hp))
        bm:setPercent(math.floor(mp)) bm:setText(string.format('MP %d%%', mp))
    end
    if not cfg.ligado or pausado or MOTOR.morto(player) then return end

    -- 1) magia de cura: menor limite primeiro (regra recusada pelo servidor fica de lado 1 min)
    if MOTOR.livre('cura') then
        local melhor
        for _, r in ipairs(cfg.magias) do
            if r.ativo and hp <= r.lim and (recusadas[r] or 0) < t and (not melhor or r.lim < melhor.lim) then
                local m = magiaPorPalavras(r.w)
                if podeFalar(m, player) then melhor = r end
            end
        end
        if melhor and MOTOR.reservar('cura') then falar(melhor.w) ultimoUso = {r = melhor, t = t, nome = melhor.w} end
    end

    -- 2) potion (grupo de exaustao separado); sem a potion nas bags nao tenta
    if MOTOR.livre('item') then
        local melhor
        for _, r in ipairs(cfg.potions) do
            local v = (r.cond == 'mp') and mp or hp
            if r.ativo and v <= r.lim and (recusadas[r] or 0) < t then
                -- HP tem prioridade sobre MP; dentro do mesmo tipo, o menor limite
                local peso = (r.cond == 'mp' and 1000 or 0) + r.lim
                -- mochila fechada: o cliente nao ve a potion, mas o servidor acha (usar pelo id, como hotkey)
                local tem = g_game.findPlayerItem(r.id, -1) or next(g_game.getContainers()) == nil
                if (not melhor or peso < melhor.peso) and tem then melhor = {r = r, peso = peso} end
            end
        end
        if melhor and MOTOR.reservar('item') then
            g_game.useInventoryItemWith(melhor.r.id, player)
            ultimoUso = {r = melhor.r, t = t, nome = nomeItem(melhor.r.id), pot = true}
        end
    end

    -- 3) suporte (haste e magic shield so fora de PZ)
    if MOTOR.livre('suporte') and t - (MOTOR.ultimaCura or 0) >= 300 then
        local s = cfg.suporte
        local naPz = player:hasState(PlayerStates.Pz)
        local function tentar(item, cond)
            if item and item.ativo and cond then
                local m = magiaPorPalavras(item.w)
                local grupo = (m and m.cat == 'cura') and 'cura' or 'suporte'
                if m and podeFalar(m, player) and MOTOR.reservar(grupo) then falar(item.w) return true end
            end
            return false
        end
        local _ = tentar(s.paralyze, player:hasState(PlayerStates.Paralyze))
            or tentar(s.pox, player:hasState(PlayerStates.Poison))
            or tentar(s.flam, player:hasState(PlayerStates.Burn))
            or tentar(s.vis, player:hasState(PlayerStates.Energy))
            or tentar(s.mort, player:hasState(PlayerStates.Cursed))
            or tentar(s.shield, not naPz and not player:hasState(PlayerStates.ManaShield))
            or tentar(s.haste, not naPz and not player:hasState(PlayerStates.Haste) and not player:hasState(PlayerStates.Paralyze))
    end

    -- 4) comida a cada 2 min
    local c = cfg.suporte.comida
    if c and c.ativo and t - ultimo.comida >= 120000 and MOTOR.reservar('comida') then
        ultimo.comida = t
        g_game.useInventoryItem(c.id)
    end
end

---------------------------------------------------------------- aba Cura
local function atualizarStatus()
    if not janela then return end
    local st = janela:recursiveGetChildById('status')
    if cfg and cfg.ligado then st:setText('Cura: LIGADA') st:setColor('#9fe09f')
    else st:setText('Cura: desligada') st:setColor('#a0a0a0') end
end

local montarListasCura

local function linhaRegra(lista, regra, tipo)
    local w = g_ui.createWidget('BrtRegra', lista)
    w.ativo:setChecked(regra.ativo ~= false)
    w.ativo.onCheckChange = function(_, v) regra.ativo = v salvarCfg() end
    local esc = w.escolha
    if tipo == 'magia' then
        w.icone:setItemId(0)
        for _, m in ipairs(magiasDe('cura', cfg.voc)) do esc:addOption(textoMagia(m), m.w) end
        if not magiaPorPalavras(regra.w) then regra.w = esc:getCurrentOption() and esc:getCurrentOption().data or regra.w end
        esc:setCurrentOptionByData(regra.w, true)
        esc.onOptionChange = function(_, _, data) regra.w = data salvarCfg() end
        w.condicao:addOption('HP', 'hp')
        w.condicao:setEnabled(false)
    else
        for _, p in ipairs(POTIONS) do esc:addOption(p[1], p[2]) end
        esc:setCurrentOptionByData(regra.id, true)
        w.icone:setItemId(regra.id)
        esc.onOptionChange = function(_, _, data) regra.id = data w.icone:setItemId(data) salvarCfg() end
        w.condicao:addOption('HP', 'hp') w.condicao:addOption('MP', 'mp')
        w.condicao:setCurrentOptionByData(regra.cond or 'hp', true)
        w.condicao.onOptionChange = function(_, _, data) regra.cond = data salvarCfg() end
    end
    w.limite:setValue(regra.lim or 50)
    w.valor:setText('< ' .. (regra.lim or 50) .. '%')
    w.limite.onValueChange = function(_, v) regra.lim = v w.valor:setText('< ' .. v .. '%') salvarCfg() end
    w.remover.onClick = function()
        local t = tipo == 'magia' and cfg.magias or cfg.potions
        for i, r in ipairs(t) do if r == regra then table.remove(t, i) break end end
        salvarCfg()
        montarListasCura()
    end
    w.onHoverChange = function(_, h)
        if h then dica(tipo == 'magia' and 'Usa a magia quando o HP fica abaixo do %.' or 'Usa a potion/runa em voce quando HP ou MP fica abaixo do %.') end
    end
end

montarListasCura = function()
    local p = paineis.cura
    if not p then return end
    local lm, lp = p:getChildById('listaMagias'), p:getChildById('listaPotions')
    lm:destroyChildren() lp:destroyChildren()
    for _, r in ipairs(cfg.magias) do linhaRegra(lm, r, 'magia') end
    for _, r in ipairs(cfg.potions) do linhaRegra(lp, r, 'potion') end
    p:getChildById('addMagia'):setEnabled(#cfg.magias < 5)
    p:getChildById('addPotion'):setEnabled(#cfg.potions < 5)
end

local function criarCura(cont)
    local p = g_ui.createWidget('BrtPainelCura', cont)
    paineis.cura = p
    local function textoLigado()
        p.ligado:setText(cfg.ligado and 'Cura LIGADA' or 'Cura desligada (clique para ligar)')
        p.ligado:setColor(cfg.ligado and '#60ff60' or '#c0c0c0')
    end
    p.ligado:setChecked(cfg.ligado)
    textoLigado()
    p.ligado.onCheckChange = function(_, v) cfg.ligado = v salvarCfg() atualizarStatus() textoLigado() end
    for _, v in ipairs(VOCACOES) do p.vocacao:addOption(v[1], v[2]) end
    p.vocacao:setCurrentOptionByData(cfg.voc, true)
    p.vocacao.onOptionChange = function(_, _, data)
        cfg.voc = data
        cfg.vocOk = true
        -- troca magias que a nova vocacao nao tem pela primeira disponivel
        local lista = magiasDe('cura', data)
        for _, r in ipairs(cfg.magias) do
            local m = magiaPorPalavras(r.w)
            if not m or not m.voc:find(data, 1, true) then r.w = lista[1] and lista[1].w or r.w end
        end
        salvarCfg() montarListasCura()
        if paineis.magias then paineis.magias.recarregar() end
        if paineis.suporte then paineis.suporte.recarregar() end
    end
    p.addMagia.onClick = function()
        local l = magiasDe('cura', cfg.voc)
        table.insert(cfg.magias, {ativo = true, w = l[1] and l[1].w or 'exura', lim = 70})
        salvarCfg() montarListasCura()
    end
    p.addPotion.onClick = function()
        table.insert(cfg.potions, {ativo = true, id = 236, cond = 'hp', lim = 50})
        salvarCfg() montarListasCura()
    end
    local perfil = g_ui.createWidget('Button', p)
    perfil:setText('Montar pela vocacao e level')
    perfil:setFont('verdana-11px-rounded')
    perfil:setSize({width = 190, height = 20})
    perfil:addAnchor(AnchorVerticalCenter, 'vocacao', AnchorVerticalCenter)
    perfil:addAnchor(AnchorLeft, 'vocacao', AnchorRight)
    perfil:setMarginLeft(8)
    perfil:setTooltip('Monta cura, potions e suporte com as magias do servidor que a sua vocacao e level ja usam')
    local caixaPerfil
    perfil.onClick = function()
        if caixaPerfil and not caixaPerfil:isDestroyed() then caixaPerfil:raise() return end
        -- displayGeneralBox nao fecha sozinho: cada botao fecha a caixa
        local function fechar()
            if caixaPerfil and not caixaPerfil:isDestroyed() then caixaPerfil:destroy() end
            caixaPerfil = nil
        end
        local function sim()
            fechar()
            montarPerfil() montarListasCura()
            if paineis.suporte then paineis.suporte.recarregar() end
        end
        caixaPerfil = displayGeneralBox('Montar pela vocacao', 'Trocar as regras de cura, potions e suporte pelas recomendadas para ' ..
            ((({k = 'Knight', p = 'Paladin', s = 'Sorcerer', d = 'Druid'})[cfg.voc]) or '?') .. '?', {
            {text = 'Sim', callback = sim},
            {text = 'Nao', callback = fechar}}, sim, fechar)
    end
    montarListasCura()
end

-- regras recomendadas por vocacao/level (so magias que existem no servidor)
function montarPerfil(silencioso)
    local player = g_game.getLocalPlayer()
    local lvl = player and player:getLevel() or 8
    local voc = cfg.voc or 'k'
    local curas = {}
    for _, m in ipairs(magiasDe('cura', voc)) do
        if m.lv <= lvl and not m.w:find('sio') and not m.w:find('mas') and not m.w:find('exana') then curas[#curas + 1] = m end
    end
    table.sort(curas, function(a, b) return a.mp > b.mp end)
    cfg.magias = {}
    if curas[1] then table.insert(cfg.magias, {ativo = true, w = curas[1].w, lim = curas[2] and 50 or 70}) end
    if curas[2] then table.insert(cfg.magias, {ativo = true, w = curas[2].w, lim = 85}) end
    local function pot(lista)
        for _, e in ipairs(lista) do if lvl >= e[1] then return e[2] end end
        return lista[#lista][2]
    end
    cfg.potions = {}
    if voc == 'k' then
        table.insert(cfg.potions, {ativo = true, id = pot({{130, 7643}, {80, 239}, {50, 236}, {0, 266}}), cond = 'hp', lim = 45})
        -- servidor: knight so bebe mana potion comum (strong/great mana sao de paladino e mago)
        table.insert(cfg.potions, {ativo = true, id = 268, cond = 'mp', lim = 30})
    elseif voc == 'p' then
        table.insert(cfg.potions, {ativo = true, id = pot({{80, 7642}, {50, 236}, {0, 266}}), cond = 'hp', lim = 45})
        table.insert(cfg.potions, {ativo = true, id = pot({{80, 7642}, {50, 237}, {0, 268}}), cond = 'mp', lim = 40})
    else
        table.insert(cfg.potions, {ativo = true, id = pot({{80, 238}, {50, 237}, {0, 268}}), cond = 'mp', lim = 50})
        table.insert(cfg.potions, {ativo = true, id = 266, cond = 'hp', lim = 30})
    end
    local s = cfg.suporte
    local temGranHur = false
    for _, m in ipairs(magiasDe(nil, voc)) do if m.w == 'utani gran hur' and m.lv <= lvl then temGranHur = true end end
    s.haste.ativo, s.haste.w = true, temGranHur and 'utani gran hur' or 'utani hur'
    s.paralyze.ativo, s.paralyze.w = true, (voc == 's' or voc == 'd') and (temGranHur and 'utani gran hur' or 'utani hur') or 'utani hur'
    s.pox.ativo = true
    salvarCfg()
    if not silencioso then msg('Assistente: regras montadas para a sua vocacao e level. Confira as porcentagens.') end
end

---------------------------------------------------------------- aba Suporte
local SUPORTE = {
    {'haste',    'Manter haste',               'hur',  'fora de PZ'},
    {'shield',   'Manter magic shield',        'utamo','fora de PZ'},
    {'paralyze', 'Tirar paralyze com',         'cura+hur', 'na hora'},
    {'pox',      'Curar veneno (exana pox)',   nil,    ''},
    {'flam',     'Curar queimadura (exana flam)', nil, ''},
    {'vis',      'Curar eletrificado (exana vis)', nil, ''},
    {'mort',     'Curar maldicao (exana mort)', nil,   ''},
}

local function opcoesSuporte(filtro)
    local r = {}
    for _, m in ipairs(BRT_MAGIAS) do
        if m.voc:find(cfg.voc, 1, true) then
            local ok = (filtro == 'hur' and m.w:find('hur', 1, true) and m.w:find('utani', 1, true))
                or (filtro == 'utamo' and m.w:find('utamo vita', 1, true))
                or (filtro == 'cura+hur' and ((m.cat == 'cura' and not m.w:find('sio', 1, true) and not m.w:find('exana', 1, true))
                    or (m.w:find('utani', 1, true) and m.w:find('hur', 1, true))))
            if ok then r[#r + 1] = m end
        end
    end
    table.sort(r, function(a, b) return a.lv < b.lv end)
    return r
end

local function criarSuporte(cont)
    local p = g_ui.createWidget('BrtPainelSuporte', cont)
    paineis.suporte = p
    p.recarregar = function()
        p:destroyChildren()
        local titulo = g_ui.createWidget('BrtTitulo', p)
        titulo:setText('Magias de suporte automaticas')
        for _, def in ipairs(SUPORTE) do
            local chave, item = def[1], cfg.suporte[def[1]]
            local l = g_ui.createWidget('BrtLinhaSuporte', p)
            l.ativo:setText(def[2])
            l.ativo:setChecked(item.ativo)
            l.ativo.onCheckChange = function(_, v) item.ativo = v salvarCfg() end
            if def[3] then
                local ops = opcoesSuporte(def[3])
                for _, m in ipairs(ops) do l.escolha:addOption(textoMagia(m), m.w) end
                if #ops == 0 then l.escolha:addOption('(sua vocacao nao tem)', '') l.ativo:setEnabled(false)
                else
                    if not l.escolha:isOption(textoMagia(magiaPorPalavras(item.w) or ops[1])) then item.w = ops[1].w end
                    l.escolha:setCurrentOptionByData(item.w, true)
                end
                l.escolha.onOptionChange = function(_, _, data) if data ~= '' then item.w = data salvarCfg() end end
            else
                l.escolha:hide()
                local m = magiaPorPalavras(item.w)
                if not m or not m.voc:find(cfg.voc, 1, true) then
                    l.ativo:setEnabled(false) l.ativo:setChecked(false) item.ativo = false
                    l.extra:setText('(sua vocacao nao tem)')
                end
            end
            if def[4] ~= '' and l.extra:getText() == '' then l.extra:setText(def[4]) end
        end
        local titulo2 = g_ui.createWidget('BrtTitulo', p)
        titulo2:setText('Comida')
        titulo2:setMarginTop(12)
        local l = g_ui.createWidget('BrtLinhaSuporte', p)
        local c = cfg.suporte.comida
        l.ativo:setText('Comer a cada 2 minutos')
        l.ativo:setChecked(c.ativo)
        l.ativo.onCheckChange = function(_, v) c.ativo = v salvarCfg() end
        for _, f in ipairs(COMIDAS) do l.escolha:addOption(f[1], f[2]) end
        l.escolha:setCurrentOptionByData(c.id, true)
        l.escolha.onOptionChange = function(_, _, data) c.id = data salvarCfg() end
        local obs = g_ui.createWidget('BrtTexto', p)
        obs:setMarginTop(14)
        obs:setColor('#8a8a8a')
        obs:setText('Haste e magic shield nao sao recolocados dentro de PZ. Paralyze tem prioridade sobre tudo.')
    end
    p.recarregar()
end

---------------------------------------------------------------- aba Magias (lista)
local function criarMagias(cont)
    local p = g_ui.createWidget('BrtPainelMagias', cont)
    paineis.magias = p
    local det = p.detalhe
    local sel
    for _, c in ipairs({{'Todas', ''}, {'Cura', 'cura'}, {'Suporte', 'suporte'}, {'Ataque', 'ataque'}, {'Runas/conjurar', 'conjurar'}}) do
        p.categoria:addOption(c[1], c[2])
    end
    local function mostrar(m)
        sel = m
        if not m then det.nome:setText('Escolha uma magia') det.info:setText('') det.usar:setEnabled(false) det.addCura:setEnabled(false) return end
        det.nome:setText(m.n)
        local vocs = {}
        for _, v in ipairs(VOCACOES) do if m.voc:find(v[2], 1, true) then vocs[#vocs + 1] = v[1] end end
        det.info:setText(string.format('Palavras: %s\nMana: %d\nLevel: %d\nTipo: %s\nEspera: %.1f s\nVocacoes: %s',
            m.w, m.mp, m.lv, m.cat, (m.cd or 1000) / 1000, table.concat(vocs, ', ')))
        det.usar:setEnabled(true)
        det.addCura:setEnabled(m.cat == 'cura' and #cfg.magias < 5)
    end
    p.recarregar = function()
        p.lista:destroyChildren()
        local cat = p.categoria:getCurrentOption() and p.categoria:getCurrentOption().data or ''
        local busca = (p.busca:getText() or ''):lower()
        local player = g_game.getLocalPlayer()
        local lvl = player and player:getLevel() or 9999
        for _, m in ipairs(magiasDe(cat ~= '' and cat or nil, cfg.voc)) do
            if (busca == '' or m.n:lower():find(busca, 1, true) or m.w:find(busca, 1, true))
                and (not p.soMeuLevel:isChecked() or m.lv <= lvl) then
                local l = g_ui.createWidget('BrtMagiaLinha', p.lista)
                l:setText(string.format('%s   -   %s   -   %d mp   -   lv %d', m.n, m.w, m.mp, m.lv))
                l:setColor(m.cat == 'cura' and '#9fe09f' or m.cat == 'ataque' and '#ff9f7f' or m.cat == 'conjurar' and '#c8a8ff' or '#9fd0ff')
                if m.lv > lvl then l:setOpacity(0.55) end
                l.magia = m
                l.onDoubleClick = function() falar(m.w) end
            end
        end
        mostrar(nil)
    end
    p.lista.onChildFocusChange = function(_, foco) mostrar(foco and foco.magia) end
    p.categoria.onOptionChange = function() p.recarregar() end
    p.busca.onTextChange = function() p.recarregar() end
    p.soMeuLevel.onCheckChange = function() p.recarregar() end
    det.usar.onClick = function() if sel then falar(sel.w) end end
    det.addCura.onClick = function()
        if sel and sel.cat == 'cura' and #cfg.magias < 5 then
            table.insert(cfg.magias, {ativo = true, w = sel.w, lim = 70})
            salvarCfg() montarListasCura()
            msg('Adicionada na cura: ' .. sel.n .. ' (ajuste o % na aba Cura).')
            mostrar(sel)
        end
    end
    p.recarregar()
end

---------------------------------------------------------------- janela / abas
local DICAS = {
    alvos = 'Alvos: escolhe e ataca os monstros, usa magias/runas de ataque e pega o loot.',
    cave = 'Cavebot: executa o que voce riscou no mapa. Supplies abaixo do minimo = vai ao refil.',
    hunt = 'Hunt: lucro e xp por hora, alarmes de player/PK/PM. Tecla Pause pausa tudo.',
    icones = 'Icones: marque o que aparece na tela, clique na tecla para trocar a hotkey. Salvo por personagem.',
    cura = 'Dica: ligue a cura em cima. Desligue a cura da aba Vida/Mana para nao curar em dobro.',
    suporte = 'Marque o que deve ficar sempre ativo.',
    magias = 'Duplo clique numa magia = usar. Verde = cura, azul = suporte, vermelho = ataque.',
}

local montarAbasBot
local pausaCaca      -- {cave, alvos}: estado antes do icone "Pausa caca"

function mostrarAba(id)
    if not janela then return end
    local ab = abasBot[id]
    if not ab then
        if not paineis[id] or id == 'bot' then id = 'cura' end
        BOT.devolver()
    end
    for k, painel in pairs(paineis) do painel:setVisible(k == id or (ab ~= nil and k == 'bot')) end
    for k, b in pairs(abas) do b:setChecked(k == id) end
    abaMostrada = id
    if ab then
        -- espera o layout dar o tamanho da area antes de dividir em colunas
        addEvent(function()
            if not janela or abaMostrada ~= id or not abasBot[id] then return end
            if not BOT.mostrar(abasBot[id].tab, paineis.bot) then montarAbasBot() end
        end)
        dica('Controles do bot (' .. ab.nome .. '). Setup abre a janela de cada funcao.')
    else
        dica(DICAS[id])
    end
end

local function usarVbot() return g_settings.getBoolean('brtUsarVbot', false) end

local function atualizarBarra()
    if not janela then return end
    local b = janela:recursiveGetChildById('barraBot')
    b.pausa:setText(MOTOR.pausado and 'CONTINUAR' or 'PAUSAR')
    b.pausa:setColor(MOTOR.pausado and '#ff7070' or '#ffffff')
    local v = usarVbot()
    b.usarVbot:setChecked(v)
    for _, id in ipairs({'lblBot', 'config', 'liga', 'editar'}) do b[id]:setVisible(v) end
    local ligado = BOT.ligado()
    b.liga:setText(ligado and 'Bot: LIGADO' or 'Bot: desligado')
    b.liga:setColor(ligado and '#3FD23F' or '#FF5555')
    local ass = BOT.assinaturaConfig()
    if ass ~= assinaturaCfg then
        assinaturaCfg = ass
        BOT.preencherConfig(b.config, function()
            BOT.devolver()
            scheduleEvent(function() if montarAbasBot then montarAbasBot() end end, 400)
        end)
    end
    local cura = cfg and cfg.ligado
    b.status:setText((cura and 'Cura: LIGADA' or 'Cura: desligada'))
    b.status:setColor(cura and '#9fe09f' or '#a0a0a0')
    local st = BOT.status()
    if st and usarVbot() and abasBot[abaMostrada] == nil and #BOT.abas() == 0 and abaMostrada ~= 'magias' then
        dica('Bot: ' .. st:gsub('\n', ' '))
    end
end

-- cria os botoes das abas do bot (refeito quando o bot recarrega)
montarAbasBot = function()
    if not janela then return end
    local nomeAntes = abasBot[abaMostrada] and abasBot[abaMostrada].nome
    BOT.devolver()
    for k, ab in pairs(abasBot) do
        if abas[k] and not abas[k]:isDestroyed() then abas[k]:destroy() end
        abas[k] = nil
    end
    abasBot = {}
    local barra = janela:recursiveGetChildById('abas')
    local escolher
    for i, tab in ipairs(usarVbot() and BOT.abas() or {}) do
        local id = 'bot' .. i
        local nome = BOT.nomeAba(tab)
        local b = g_ui.createWidget('BrtAbaBot', barra)
        b:setText(nome)
        b:setTooltip('Bot: ' .. tab:getText())
        b.onClick = function() mostrarAba(id) end
        abas[id] = b
        abasBot[id] = {tab = tab, nome = nome}
        if nome == nomeAntes then escolher = id end
    end
    if nomeAntes then mostrarAba(escolher or 'cura') end
    atualizarBarra()
end

local function vigiar()
    eventoVigia = nil
    if not janela or not janela:isVisible() then return end
    local n = 0
    for _ in pairs(abasBot) do n = n + 1 end
    local tabs = usarVbot() and BOT.abas() or {}
    local mudou = BOT.desatualizado() or #tabs ~= n
    if not mudou then
        for _, ab in pairs(abasBot) do if ab.tab:isDestroyed() then mudou = true break end end
    end
    if mudou then montarAbasBot() end
    atualizarBarra()
    eventoVigia = scheduleEvent(vigiar, 700)
end

local function criarJanela()
    janela = g_ui.createWidget('BrtAssistente', rootWidget)
    janela:hide()
    local cont = janela:getChildById('conteudo')
    criarCura(cont)
    criarSuporte(cont)
    criarMagias(cont)
    paineis.alvos = ALVOS.criarPainel(cont)
    paineis.cave = CAVE.criarPainel(cont)
    paineis.hunt = HUNT.criarPainel(cont)
    paineis.icones = ICONES_ABA.criarPainel(cont)
    paineis.bot = g_ui.createWidget('BrtPainelBot', cont)
    abas = {cura = janela.abas.abaCura, suporte = janela.abas.abaSuporte, magias = janela.abas.abaMagias,
        alvos = janela.abas.abaAlvos, cave = janela.abas.abaCave, hunt = janela.abas.abaHunt, icones = janela.abas.abaIcones}
    for id, b in pairs(abas) do b.onClick = function() mostrarAba(id) end end
    local barra = janela.barraBot
    barra.liga.onClick = function()
        BOT.devolver()
        BOT.alternarLigado()
        scheduleEvent(function() if janela then montarAbasBot() if not abasBot[abaMostrada] and abasBot.bot1 then mostrarAba('bot1') end end end, 400)
    end
    barra.editar.onClick = function() BOT.editar() end
    barra.pausa.onClick = function() MOTOR.pausar() atualizarBarra() end
    barra.opcoes.onClick = menuConfig
    barra.usarVbot.onCheckChange = function(_, v)
        if v == usarVbot() then return end
        g_settings.set('brtUsarVbot', v)
        -- desligando: o vBot para de rodar (tudo fica com o Assistente)
        if not v and BOT.ligado() then BOT.devolver() BOT.alternarLigado() end
        scheduleEvent(function() if janela then montarAbasBot() atualizarBarra() end end, 400)
    end
    barra.riscar.onClick = function()
        if modules.brt_cavebot and modules.brt_cavebot.abrir then
            alternarJanela()
            modules.brt_cavebot.abrir('bot')
        else
            msg('Editor de cavebot (brt_cavebot) nao encontrado.', true)
        end
    end
    barra.riscar:setEnabled(modules.brt_cavebot ~= nil)
    assinaturaCfg = ''
    mostrarAba('cura')
    montarAbasBot()
end

local function arqExport(nome) return '/brt_assistente/' .. nome:gsub('[^%w]', '_') .. '.json' end

local function exportar()
    pcall(g_resources.makeDir, '/brt_assistente') -- sempre cria: a pasta pode "existir" so na leitura (mods/ fica na raiz)
    local ok, txt = pcall(json.encode, cfg)
    if ok and gravarArquivo(arqExport(g_game.getCharacterName() or 'padrao'), txt) then
        msg('Configuracao exportada para ' .. g_resources.getWriteDir() .. arqExport(g_game.getCharacterName() or 'padrao'):sub(2))
    else
        msg('Nao consegui exportar a configuracao.', true)
    end
end

local function aplicarCfg(t)
    if type(t) ~= 'table' then return false end
    local base = cfgPadrao()
    for k, v in pairs(t) do if k ~= 'ligado' then cfg[k] = v end end
    for k, v in pairs(base) do if cfg[k] == nil then cfg[k] = v end end
    cfg.ligado = false
    if type(cfg.cave) == 'table' then cfg.cave.ligado = false end
    if type(cfg.alvos) == 'table' then cfg.alvos.ligado = false end
    salvarCfg()
    ALVOS.iniciar() CAVE.iniciar() HUNT.iniciar()
    if janela then BOT.devolver() janela:destroy() janela = nil paineis = {} abas = {} abasBot = {} alternarJanela() end
    return true
end

local function importarDe(arq)
    local ok, t = pcall(function() return json.decode(g_resources.readFileContents(arq)) end)
    if ok and aplicarCfg(t) then msg('Configuracao importada (cura, alvos e cavebot ficam desligados ate voce ligar).')
    else msg('Arquivo de configuracao invalido.', true) end
end

local function menuImportar()
    local itens = {}
    if g_resources.directoryExists('/brt_assistente') then
        for _, f in ipairs(g_resources.listDirectoryFiles('/brt_assistente', false, false)) do
            if f:match('%.json$') then itens[#itens + 1] = {f:gsub('%.json$', ''), function() importarDe('/brt_assistente/' .. f) end} end
        end
    end
    if #itens == 0 then itens[1] = {'(nenhuma exportada ainda: use Exportar no outro personagem)', function() end} end
    UIX.menu(itens)
end

-- le as regras do HealBot do vBot (HP%/MP% com magia ou item) e poe na aba Cura
local function importarVbot()
    local achou = 0
    local arqs = {}
    for prof = 1, 5 do arqs[#arqs + 1] = '/bot/vBot_4.8/vBot_configs/profile_' .. prof .. '/HealBot.json' end
    for _, arq in ipairs(arqs) do
        if achou == 0 and g_resources.fileExists(arq) then
            local ok, t = pcall(function() return json.decode(g_resources.readFileContents(arq)) end)
            if ok and type(t) == 'table' then
                for _, painel in pairs(t) do
                    if type(painel) == 'table' then
                        local perfil = painel[tonumber(t.currentHealBotProfile) or 1] or painel[1]
                        if type(perfil) == 'table' then
                            for _, e in ipairs(perfil.spellTable or {}) do
                                if type(e.spell) == 'string' and e.origin == 'HP%' and #cfg.magias < 5 then
                                    table.insert(cfg.magias, {ativo = true, w = e.spell:lower(), lim = tonumber(e.value) or 70})
                                    achou = achou + 1
                                end
                            end
                            for _, e in ipairs(perfil.itemTable or {}) do
                                if tonumber(e.item) and (e.origin == 'HP%' or e.origin == 'MP%') and #cfg.potions < 5 then
                                    table.insert(cfg.potions, {ativo = true, id = tonumber(e.item), cond = e.origin == 'MP%' and 'mp' or 'hp', lim = tonumber(e.value) or 50})
                                    achou = achou + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    salvarCfg()
    if janela then BOT.devolver() janela:destroy() janela = nil paineis = {} abas = {} abasBot = {} alternarJanela() end
    msg(achou > 0 and ('Importadas ' .. achou .. ' regras de cura do vBot.') or 'Nao achei regras de cura no vBot.', achou == 0)
end

function menuConfig()
    UIX.menu({
        {'Exportar a configuracao deste personagem', exportar},
        {'Importar configuracao (de um personagem exportado)', menuImportar},
        {'Importar a cura do vBot (HealBot)', importarVbot},
        '-',
        {'Mostrar o painel de status na tela', function() HUD.mostrar() end},
        {'Montar a cura pela vocacao e level', function() montarPerfil() if janela then BOT.devolver() janela:destroy() janela = nil paineis = {} abas = {} abasBot = {} alternarJanela() end end},
    })
end

local function tamanhoJanela()
    local r = rootWidget:getSize()
    janela:setSize({width = math.max(760, math.min(1120, r.width - 40)), height = math.max(520, math.min(740, r.height - 40))})
end

function alternarJanela()
    if not g_game.isOnline() then return end
    if not janela then criarJanela() end
    if janela:isVisible() then
        BOT.devolver()
        janela:hide()
        if eventoVigia then removeEvent(eventoVigia) eventoVigia = nil end
    else
        tamanhoJanela()
        janela:show() janela:raise() janela:focus()
        montarAbasBot()
        if abaMostrada then mostrarAba(abaMostrada) end
        if eventoVigia then removeEvent(eventoVigia) end
        eventoVigia = scheduleEvent(vigiar, 700)
    end
    -- o botao do painel acompanha a janela (antes ficava sempre apagado)
    if botao then botao:setOn(janela:isVisible()) end
end

-- mensagens do bot (erros e avisos dos scripts) aparecem na linha de dica, em cor
local COR_MSG = {error = '#ff6060', warn = '#ffd060', info = '#ffffff'}
function mensagemBot(categoria, texto)
    if not janela or not janela:isVisible() then return end
    local d = janela:getChildById('dica')
    if not d then return end
    d:setText('Bot: ' .. tostring(texto):gsub('\n', ' '):sub(1, 140))
    d:setColor(COR_MSG[categoria] or '#ffffff')
    scheduleEvent(function() if d and not d:isDestroyed() then d:setColor('#8a8a8a') end end, 6000)
end

-- abre direto numa aba do bot (botao "Bot" antigo, Ctrl+Alt+V)
function abrirBot()
    if not g_game.isOnline() then return end
    if not janela or not janela:isVisible() then alternarJanela() end
    if not janela then return end
    if not abasBot[abaMostrada] then
        if abasBot.bot1 then mostrarAba('bot1')
        else dica('O bot esta desligado: clique em "Bot: desligado" (em cima) para ligar.') end
    end
end

-- abre o Assistente numa aba do bot pelo nome (ex.: 'Cavebot' ao fechar o editor de riscar)
function abrirAba(nome)
    abrirBot()
    for id, ab in pairs(abasBot) do
        if ab.nome == nome then mostrarAba(id) return end
    end
end

local function aoEntrar()
    carregarCfg()
    ultimo = {cura = 0, pot = 0, sup = 0, comida = agora()}
    if janela then BOT.devolver() janela:destroy() janela = nil paineis = {} abas = {} abasBot = {} end
    if eventoCura then removeEvent(eventoCura) eventoCura = nil end
    MOTOR.registrar('cura', 10, tickCura)
    ALVOS.iniciar()
    CAVE.iniciar()
    HUNT.iniciar()
    MOTOR.iniciar()
    HUD.criar()
    -- vBot desligado no Assistente: garante que ele nao fique rodando por baixo
    if not usarVbot() then
        scheduleEvent(function() if g_game.isOnline() and not usarVbot() and BOT.ligado() then BOT.alternarLigado() end end, 1500)
    end
    -- uma vez so: o painel lateral esquerdo era do vBot. Se ficou vazio, esconde (o jogador pode
    -- abrir de novo pelas setinhas do lado do mapa ou nas Opcoes)
    if not g_settings.getBoolean('brtBotSaiuDoPainel', false) then
        scheduleEvent(function()
            if not g_game.isOnline() then return end
            g_settings.set('brtBotSaiuDoPainel', true)
            local gi = modules.game_interface
            local painel = gi and gi.getLeftPanel and gi.getLeftPanel()
            if not painel or not modules.client_options then return end
            for _, w in ipairs(painel:getChildren()) do if w:isExplicitlyVisible() then return end end
            if modules.client_options.getOption('showLeftPanel') and not modules.client_options.getOption('showLeftExtraPanel') then
                pcall(modules.client_options.setOption, 'showLeftPanel', false)
            end
        end, 2500)
    end
end

local function aoSair()
    if eventoCura then removeEvent(eventoCura) eventoCura = nil end
    MOTOR.parar()
    MOTOR.pausado = false
    pcall(ALVOS.parar) pcall(CAVE.parar) pcall(HUNT.parar) pcall(ICONES_ABA.parar)
    HUD.destruir()
    if eventoVigia then removeEvent(eventoVigia) eventoVigia = nil end
    -- devolve os controles do bot antes de destruir a janela (senao iriam junto)
    BOT.devolver()
    if ROTAS then ROTAS.destruir() end
    if janela then janela:destroy() janela = nil end
    paineis, abas, abasBot, abaMostrada = {}, {}, {}, nil
    pausaCaca = nil
    if botao then botao:setOn(false) end
end

---------------------------------------------------------------- Cacar (hunt pronta: um botao e funciona)
-- supplies sugeridos pela vocacao e level (o jogador pode mudar depois na aba Cavebot)
function suppliesSugeridos()
    local player = g_game.getLocalPlayer()
    local lvl = player and player:getLevel() or 8
    local voc = cfg.voc or 'k'
    local function pot(lista)
        for _, e in ipairs(lista) do if lvl >= e[1] then return e[2] end end
        return lista[#lista][2]
    end
    if voc == 'k' then
        return {{id = pot({{130, 7643}, {80, 239}, {50, 236}, {0, 266}}), min = 30, max = 150}, {id = 268, min = 20, max = 100}}
    elseif voc == 'p' then
        if lvl >= 80 then return {{id = 7642, min = 40, max = 200}} end
        return {{id = pot({{50, 236}, {0, 266}}), min = 25, max = 120}, {id = pot({{50, 237}, {0, 268}}), min = 25, max = 120}}
    end
    return {{id = pot({{80, 238}, {50, 237}, {0, 268}}), min = 50, max = 250}, {id = 266, min = 10, max = 30}}
end

-- vocacao: o protocolo 8.60 nao manda a vocacao; a primeira vez o Cacar pergunta (o perfil e a cura dependem dela)
local caixaVoc
local function perguntarVoc(depois)
    if caixaVoc and not caixaVoc:isDestroyed() then caixaVoc:destroy() end
    local palpite = PERFIL and PERFIL.palpiteVoc and PERFIL.palpiteVoc()
    local dica = palpite == 'k' and '\nPela sua vida/mana parece Knight.' or palpite == 'p' and '\nPela sua vida/mana parece Paladin.'
        or palpite == 'm' and '\nPela sua vida/mana parece Sorcerer ou Druid.' or ''
    local function escolher(v)
        if caixaVoc and not caixaVoc:isDestroyed() then caixaVoc:destroy() end
        caixaVoc = nil
        cfg.voc, cfg.vocOk = v, true
        salvarCfg()
        msg('Assistente: vocacao ' .. (PERFIL.NOMES_VOC[v] or v) .. ' (troque na aba Cura se precisar).')
        if depois then depois() end
    end
    local function fechar() if caixaVoc and not caixaVoc:isDestroyed() then caixaVoc:destroy() end caixaVoc = nil end
    caixaVoc = displayGeneralBox('Qual a sua vocacao?', 'A cura, as potions, as magias e as runas do Cacar dependem da vocacao.' .. dica, {
        {text = 'Knight', callback = function() escolher('k') end},
        {text = 'Paladin', callback = function() escolher('p') end},
        {text = 'Sorcerer', callback = function() escolher('s') end},
        {text = 'Druid', callback = function() escolher('d') end},
        {text = 'Cancelar', callback = fechar}}, nil, fechar)
end

-- h = hunt pronta (do editor); nome = cavebot ja gravado em /brt_cavebot
function cacar(h, nome)
    if not g_game.isOnline() or not cfg then return end
    if not cfg.vocOk then return perguntarVoc(function() cacar(h, nome) end) end
    local player = g_game.getLocalPlayer()
    local lvl = player and player:getLevel() or 8
    local avisos = {}
    if h.lvl > lvl + 10 then avisos[#avisos + 1] = 'ATENCAO: area acima do seu level (sugerido ~' .. h.lvl .. ').' end
    if h.vip then avisos[#avisos + 1] = 'ATENCAO: a rota passa por porta so para VIP. Sem VIP o cavebot para nela.' end
    if h.porta then avisos[#avisos + 1] = 'A rota passa por porta(s): o cavebot sempre tenta abrir; se o servidor recusar (chave, level, quest, VIP) ele para e avisa.' end
    local usaCorda = false
    for _, a in ipairs(h.acoes or {}) do if a:find('^usewith:3003,') then usaCorda = true break end end
    if usaCorda and not CAVE.temFerramenta(3003) then
        avisos[#avisos + 1] = 'ATENCAO: a rota usa corda e nao achei a sua corda na mochila (confira o id na aba Cavebot).'
    end
    local pp = player and player:getPosition()
    local longe = pp and h.x and (pp.z ~= h.z or math.max(math.abs(pp.x - h.x), math.abs(pp.y - h.y)) > 30)
    local A = pp and CAVE.temploPerto(pp)
    local saida
    if h.templo and A == h.templo then
        saida = 'Saida: daqui do templo de ' .. A .. ' (compra os supplies no NPC e vai para a caca).'
    elseif h.templo and A and CAVE.viagem(A, h.templo) then
        local r = CAVE.viagem(A, h.templo)
        saida = string.format('Saida: viagem do templo de %s ate o templo de %s%s, depois compra e vai para a caca.', A, h.templo,
            (r.barcos or 0) > 0 and string.format(' (%d barco(s), %d gp: leve o gold)', r.barcos, r.gp or 0) or ' (a pe)')
    elseif h.templo and A then
        avisos[#avisos + 1] = string.format('Do templo de %s nao ha viagem pronta ate %s: va para o templo de %s e aperte Cacar de novo.', A, h.templo, h.templo)
    elseif h.templo and longe then
        avisos[#avisos + 1] = 'Voce esta longe da caca: o mais facil e ir para um templo (de preferencia o de ' .. h.templo .. ') e apertar Cacar de novo.\n'
            .. 'De um templo ele sabe o caminho, inclusive de barco. Daqui ele tenta calcular o caminho andando.'
    elseif longe then
        avisos[#avisos + 1] = 'Esta caca fica numa ilha sem barco a partir dos templos: leve o personagem para perto dela (Ver no mapa) e ligue de novo.'
    end
    local temSupply = #((cfg.cave and cfg.cave.supplies) or {}) > 0
    local CB = modules.brt_cavebot
    local vds = A and CB and CB.vendas and CB.vendas()
    if vds and vds[A] and saida and cfg.cave.vender ~= false then
        saida = saida .. '\nAntes vende o loot (so o que veio de loot) no ' .. vds[A].npc .. ' da cidade.'
    end
    local palpite = PERFIL and PERFIL.palpiteVoc and PERFIL.palpiteVoc()
    if palpite and ((palpite == 'm' and cfg.voc ~= 's' and cfg.voc ~= 'd') or (palpite ~= 'm' and palpite ~= cfg.voc)) then
        avisos[#avisos + 1] = 'ATENCAO: pela sua vida/mana a vocacao nao parece ' .. (PERFIL.NOMES_VOC[cfg.voc] or '?')
            .. '. Confira na aba Cura: com a vocacao errada a cura usa potion/magia que o servidor recusa.'
    end
    if h.caminho and h.caminho ~= '' then
        avisos[#avisos + 1] = 'No caminho do refil/templo tambem nascem: ' .. h.caminho .. ' (o Alvos ataca o que aparecer).'
    end
    local previa = PERFIL and PERFIL.previa(h) or ''
    local texto = string.format('Cacar em %s?\n\nMonstros: %s\nLoot que vale: %s\nRefil: %s%s (%d sqm)\nLevel sugerido: ~%d (cobre o caminho ate o NPC)%s\n\n%s\n\n'
        .. '"Cacar com perfil" troca cura, ataque e supplies pelos do perfil.\n"Minhas configs" mantem o que voce ja configurou (sem supplies, usa os sugeridos).%s',
        h.cidade ~= '' and h.cidade or 'area', h.mons, (h.loot and h.loot ~= '') and h.loot or '-', h.npc,
        h.cidade ~= '' and (' em ' .. h.cidade) or '', h.ida, h.lvl, saida and ('\n' .. saida) or '', previa,
        #avisos > 0 and ('\n\n' .. table.concat(avisos, '\n')) or '')
    local caixa
    local function comecar(comPerfil)
        if caixa then caixa:destroy() caixa = nil end
        if not g_game.isOnline() or not cfg then return end
        -- alvos: os monstros da area, loot ligado
        local lista = {}
        for n in (h.nomes or ''):gmatch('[^|]+') do lista[#lista + 1] = {nome = n, prio = 1} end
        cfg.alvos.lista, cfg.alvos.todos, cfg.alvos.ligado = lista, true, true
        cfg.alvos.loot.ligado = true
        local resumo
        if comPerfil and PERFIL then
            resumo = PERFIL.aplicar(h)
        else
            if cfg.alvos.modo == 'parado' then cfg.alvos.modo = 'perseguir' end
            -- supplies: mantem os do jogador; sem nenhum, usa os sugeridos
            if not temSupply then cfg.cave.supplies = suppliesSugeridos() end
            if #cfg.magias == 0 and #cfg.potions == 0 then montarPerfil(true) end
        end
        cfg.ligado = true
        cfg.cave.projeto = nome
        salvarCfg()
        if MOTOR.pausado then MOTOR.pausar(false) end
        -- caca nova: tira a "Pausa caca" (senao o icone voltaria o estado antigo)
        if pausaCaca then
            pausaCaca = nil
            local I = modules.brt_icones
            if I and I.forcarModo then pcall(I.forcarModo, 'pausacaca', false) end
        end
        CAVE.ligar(true)
        ALVOS.atualizar()
        CAVE.atualizar()
        if paineis.cura and montarListasCura then pcall(montarListasCura) end
        HUD.mostrar()
        msg('Cacando: ' .. h.mons .. ' (refil ' .. h.npc .. ')' .. (comPerfil and ' com o perfil da vocacao' or '') .. '. Pause = pausar tudo.')
    end
    local function cancelar() if caixa then caixa:destroy() caixa = nil end end
    caixa = displayGeneralBox('Cacar', texto, {
        {text = 'Cacar com perfil', callback = function() comecar(true) end},
        {text = 'Minhas configs', callback = function() comecar(false) end},
        {text = 'Cancelar', callback = cancelar}}, function() comecar(true) end, cancelar)
end

-- icone "Pausa caca": desliga cavebot e alvos (a cura continua); de novo = volta como estava
function pausarCaca(v)
    if not cfg then return end
    if v then
        if pausaCaca then return end
        pausaCaca = {cave = CAVE.ligado() and true or false, alvos = ALVOS.ligado() and true or false}
        if pausaCaca.alvos then ALVOS.alternar() end
        if pausaCaca.cave then CAVE.ligar(false) end
        msg('Cavebot e Alvos pausados (a cura continua). Use o icone de novo para voltar.')
    else
        local p = pausaCaca
        pausaCaca = nil
        if p then
            if p.alvos and not ALVOS.ligado() then ALVOS.alternar() end
            if p.cave and not CAVE.ligado() then CAVE.ligar(true) end
            msg('Cavebot e Alvos de volta.')
        end
    end
    HUD.atualizar()
end
function cacaPausada() return pausaCaca ~= nil end

function pausaGeral()
    if not g_game.isOnline() then return end
    MOTOR.pausar()
    if janela then atualizarBarra() end
    HUD.atualizar()
end

function init()
    g_ui.importStyle('brt_assistente')
    connect(g_game, {onGameStart = aoEntrar, onGameEnd = aoSair, onTextMessage = aoRecusaCura, onTalk = aoFalaRecusa})
    g_keyboard.bindKeyDown('Alt+B', alternarJanela)
    g_keyboard.bindKeyDown('Ctrl+Alt+V', abrirBot)
    g_keyboard.bindKeyDown('Pause', pausaGeral)
    if modules.game_mainpanel and modules.game_mainpanel.addToggleButton then
        botao = modules.game_mainpanel.addToggleButton('brtAssistenteBotao', tr('BRTibia Assistente - bot (Alt+B)'),
            '/images/options/button_spells', alternarJanela, false, 99998)
    end
    if g_game.isOnline() then
        aoEntrar()
        -- recarregado com o jogo aberto (Ctrl+Shift+R): o motor e novo, entao os icones automaticos
        -- (que carregam antes do Assistente) precisam se registrar de novo
        addEvent(function()
            local ic = modules.brt_icones
            if ic and ic.recriar then pcall(ic.recriar) end
        end)
    end
end

function terminate()
    disconnect(g_game, {onGameStart = aoEntrar, onGameEnd = aoSair, onTextMessage = aoRecusaCura, onTalk = aoFalaRecusa})
    g_keyboard.unbindKeyDown('Alt+B', alternarJanela)
    g_keyboard.unbindKeyDown('Ctrl+Alt+V', abrirBot)
    g_keyboard.unbindKeyDown('Pause', pausaGeral)
    aoSair()
    if botao then botao:destroy() botao = nil end
end
