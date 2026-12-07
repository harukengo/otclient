-- BRTibia - icones de tela com hotkeys (caca e war). Configuracao em config_icones.lua.
-- Barra: arraste pelo titulo; clique direito no titulo = menu (vertical/horizontal, travar,
-- esconder, colunas). Hotkeys funcionam com a barra escondida.
-- Icone com auto = {...} (config) e liga/desliga como os icones do bot do OTCv8: clique ou hotkey
-- liga (verde) e ele age sozinho enquanto estiver ligado; os outros fazem a acao uma vez por clique.

local barras = {}          -- [id] = {janela, botoes = {}, def = {...}}
local teclasLigadas = {}   -- combos registrados (para desligar no logout)
local eventoContagem
local eventoModos
local pintarModo
local amigo = ''

local CFG = ICONES_CONFIG or {}
local TAM = math.max(28, math.min(60, tonumber(CFG.tamanho) or 44))
local ESP = math.max(0, math.min(16, tonumber(CFG.espaco) or 6))
local COM_ROTULO = CFG.rotulos ~= false
local CW = COM_ROTULO and (TAM + 16) or TAM          -- largura da celula
local CH = COM_ROTULO and (TAM + 13) or TAM          -- altura da celula
local modosAtivos = {}
local lider = ''
local ultimoAlvoPlayer = ''

local SLOTS = {anel = InventorySlotFinger, amuleto = InventorySlotNeck}

-- aneis que trocam de id quando equipados (id na bag -> id no dedo), mesma tabela do vBot
local ATIVO = {[3049] = 3086, [3050] = 3087, [3051] = 3088, [3052] = 3089, [3053] = 3090, [3091] = 3094,
    [3092] = 3095, [3093] = 3096, [3097] = 3099, [3098] = 3100, [16114] = 16264}
local INATIVO = {}
for k, v in pairs(ATIVO) do INATIVO[v] = k end
local function idNaBag(id) return INATIVO[id] or id end

---------------------------------------------------------------- utilidades
local function msg(texto, falha)
    local tm = modules.game_textmessage
    if not tm then return end
    if falha then tm.displayFailureMessage(texto) else tm.displayStatusMessage(texto) end
end

local function abreviar(tecla)
    if not tecla or tecla == '' then return '' end
    local t = tecla:gsub('Ctrl%+', 'C'):gsub('Alt%+', 'A'):gsub('Shift%+', 'S')
    return t
end

local function mapa() return modules.game_interface.getMapPanel() end

-- piso/criatura sob o mouse (mesma regra do gerenciador de hotkeys do cliente)
local function tileSobMouse()
    local mp = mapa()
    if not mp then return nil end
    local mouse = g_window.getMousePosition()
    if not mp:containsPoint(mouse) then return nil end
    local pos = mp:getPosition(mouse)
    if not pos then return nil end
    local player = g_game.getLocalPlayer()
    if player and pos.z ~= player:getPosition().z then
        local dz = pos.z - player:getPosition().z
        pos.x, pos.y, pos.z = pos.x + dz, pos.y + dz, player:getPosition().z
    end
    return g_map.getTile(pos)
end

local function criaturaPorNome(nome)
    local player = g_game.getLocalPlayer()
    if not player or nome == '' then return nil end
    nome = nome:lower()
    for _, c in ipairs(g_map.getSpectators(player:getPosition(), false)) do
        if c:getName():lower() == nome then return c end
    end
    return nil
end

local function usarItemEm(itemId, alvo)
    if g_game.getClientVersion() >= 780 then
        g_game.useInventoryItemWith(itemId, alvo)
    else
        local it = g_game.findPlayerItem(itemId, -1)
        if it then g_game.useWith(it, alvo) end
    end
end

local function abrirMira(itemId)
    modules.game_interface.startUseWith(Item.create(itemId))
end

local function salvarAmigo(nome)
    amigo = nome or ''
    g_settings.set('brtIconesAmigo', amigo)
    for _, b in pairs(barras) do
        for _, bt in ipairs(b.botoes) do
            if bt.def.tipo == 'sioamigo' or bt.def.tipo == 'noamigo' then
                bt:setTooltip(bt.textoTooltip .. (amigo ~= '' and ('\nAmigo: ' .. amigo) or '\nAmigo: (nenhum)'))
            end
        end
    end
end

function rotuloDe(def)
    if def.rotulo then return def.rotulo end
    if def.texto then
        local t = def.texto:lower()
        return (t:gsub('^%l', string.upper))
    end
    local n = (def.nome or '?'):gsub('%s*%b()', ''):gsub(' em si.*', ''):gsub(' no .*', ''):gsub(' sob .*', '')
        :gsub('^Equipar ', ''):gsub(' potion', ' pot')
    return n:sub(1, 11)
end

---------------------------------------------------------------- modos (liga/desliga)
local SLOT_DE = {ringswap = InventorySlotFinger, amuletswap = InventorySlotNeck}
local trocaEstado = {}   -- [modo] = {trocado = bool, original = id, t = ms}
local ultimoModo = {}

local function hpPct(player)
    -- 8.60 manda a vida em 16 bits: acima de 65535 os numeros chegam cortados; vale a % da criatura
    local m, h, p = player:getMaxHealth(), player:getHealth(), player:getHealthPercent()
    if m <= 0 or h > m then return p end
    local conta = h * 100 / m
    if p and p > 0 and math.abs(conta - p) > 5 then return p end
    return conta
end

local function tickTroca(modo, player)
    local c = (modo == 'ringswap') and (CFG.ringSwap or {}) or (CFG.amuletSwap or {})
    local item, abaixo, volta = tonumber(c.item), tonumber(c.hp) or 40, tonumber(c.volta) or 70
    if not item then return end
    local slot = SLOT_DE[modo]
    local st = trocaEstado[modo] or {trocado = false}
    trocaEstado[modo] = st
    local agora = g_clock.millis()
    if st.t and agora - st.t < 1500 then return end
    local hp = hpPct(player)
    local atual = player:getInventoryItem(slot)
    if not st.trocado and hp <= abaixo then
        local it = g_game.findPlayerItem(item, -1)
        if it then
            -- anel ativo volta para a bag com o id "desligado" (life ring 3089 -> 3052)
            st.original = atual and idNaBag(atual:getId()) or nil
            g_game.move(it, {x = 65535, y = slot, z = 0}, 1)
            st.trocado, st.t = true, agora
        end
    elseif st.trocado and hp >= volta then
        st.trocado, st.t = false, agora
        if st.original then
            local it = g_game.findPlayerItem(st.original, -1)
            if it then g_game.move(it, {x = 65535, y = slot, z = 0}, 1) end
        end
    end
end


local alternarModo
---------------------------------------------------------------- AntiPush e Flores (configuraveis)
-- config por personagem; a janela de cada um abre pelo clique direito no icone ou pela aba Icones
local CFG_MODO_PADRAO = {
    antipush = {estilo = 'pegar', auto = 'off', itens = {3031, 3035}, qtd = 1, parado = 300, trocarGold = true, bp = 0},
    flores = {auto = 'off', dirs = {N = true, E = true, S = true, W = true}, itens = {2981, 2983, 2984, 2985}, parado = 300, bp = 0},
    swapenergy = {hp = 50, volta = 80},
    swapmight = {hp = 40, volta = 70},
    swapssa = {hp = 40, volta = 70},
}
-- swaps: item e slot padrao (o item pode ser trocado na aba Icones)
local SWAPS = {
    swapenergy = {item = 3051, slot = 'anel', tirar = true},   -- energy ring gasta mana: sem anel anterior, tira
    swapmight = {item = 3048, slot = 'anel'},
    swapssa = {item = 3081, slot = 'amuleto'},
}
local DIRS = {N = {0, -1}, E = {1, 0}, S = {0, 1}, W = {-1, 0}, NE = {1, -1}, SE = {1, 1}, SW = {-1, 1}, NW = {-1, -1}}
local ORDEM_DIRS = {'N', 'E', 'S', 'W', 'NE', 'SE', 'SW', 'NW'}

local function copia(t)
    if type(t) ~= 'table' then return t end
    local r = {}
    for k, v in pairs(t) do r[k] = copia(v) end
    return r
end
local function chaveCfgModo() return 'brtIconesModo_' .. ((g_game.getCharacterName() or 'padrao'):gsub('[^%w]', '_')) end
local function lerCfgModos()
    local ok, t = pcall(function() return json.decode(g_settings.getString(chaveCfgModo(), '')) end)
    return (ok and type(t) == 'table') and t or {}
end
function cfgModo(modo)
    local salvo = lerCfgModos()[modo]
    local c = copia(CFG_MODO_PADRAO[modo] or {})
    if type(salvo) == 'table' then for k, v in pairs(salvo) do c[k] = copia(v) end end
    -- valores sempre dentro do limite (config editada ou antiga)
    c.qtd = math.max(1, math.min(10, math.floor(tonumber(c.qtd) or 1)))
    c.parado = math.max(100, math.min(3000, math.floor(tonumber(c.parado) or 300)))
    c.bp = math.floor(tonumber(c.bp) or 0)
    local itens = {}
    for _, id in ipairs(type(c.itens) == 'table' and c.itens or {}) do
        id = tonumber(id)
        if id and id >= 100 and id <= 65000 and #itens < 12 then itens[#itens + 1] = math.floor(id) end
    end
    c.itens = itens
    if type(c.dirs) ~= 'table' then c.dirs = {} end
    return c
end
local function salvarCfgModo(modo, c)
    local t = lerCfgModos()
    t[modo] = c
    local ok, txt = pcall(json.encode, t)
    if ok then g_settings.set(chaveCfgModo(), txt) end
end

local function conjunto(lista) local r = {} for _, id in ipairs(lista) do r[id] = true end return r end

-- players perto (ate raio sqm, mesmo andar); soInimigo ignora party, guild verde, amigo e lider
local function playersPerto(player, raio, soInimigo)
    local pp = player:getPosition()
    for _, c in ipairs(g_map.getSpectators(pp, false)) do
        if c:isPlayer() and not c:isLocalPlayer() then
            local q = c:getPosition()
            if q and q.z == pp.z and math.max(math.abs(q.x - pp.x), math.abs(q.y - pp.y)) <= raio then
                if not soInimigo then return true end
                local nome = c:getName():lower()
                local aliado = c:getShield() ~= ShieldNone or c:getEmblem() == EmblemGreen
                    or (amigo ~= '' and nome == amigo:lower()) or (lider ~= '' and nome == lider:lower())
                if not aliado then return true end
            end
        end
    end
    return false
end

local function condicaoOk(c, player)
    if c.auto == 'inimigo' then return playersPerto(player, 7, true) end
    if c.auto == 'qualquer' then return playersPerto(player, 7, false) end
    return true
end

-- item da lista nas bags abertas (a BP escolhida primeiro)
local function acharDaLista(set, bp)
    local outras
    for _, cont in pairs(g_game.getContainers()) do
        local ci = cont:getContainerItem()
        local preferida = bp > 0 and ci and ci:getId() == bp
        for _, it in pairs(cont:getItems()) do
            if set[it:getId()] then
                if preferida or bp <= 0 then return it end
                outras = outras or it
            end
        end
    end
    return outras
end

local function semItens(tag, agora, texto)
    if not ultimoModo[tag] or agora - ultimoModo[tag] > 15000 then
        ultimoModo[tag] = agora
        msg(texto, true)
    end
end

local function tickAntiPush(player, agora)
    local c = cfgModo('antipush')
    if not condicaoOk(c, player) or agora - (ultimoModo.mov or 0) < c.parado then return end
    if agora - (ultimoModo.ap or 0) < 350 then return end
    ultimoModo.ap = agora
    local pp = player:getPosition()
    local tile = g_map.getTile(pp)
    if not tile then return end
    local set = conjunto(c.itens)
    if not next(set) then return end
    local noChao, topo = 0, nil
    for _, it in ipairs(tile:getItems() or {}) do
        if set[it:getId()] then noChao = noChao + math.max(1, it:getCount()) topo = topo or it end
    end
    -- soltar e pegar: o que foi solto volta para a mochila no tique seguinte
    if c.estilo == 'pegar' and topo and ultimoModo.apSoltou then
        g_game.move(topo, {x = 65535, y = InventorySlotBack, z = 0}, math.max(1, topo:getCount()))
        ultimoModo.apSoltou = false
        return
    end
    -- soltar e segurar: mantem a quantidade no chao
    if c.estilo == 'segurar' and noChao >= c.qtd then return end
    local it = acharDaLista(set, c.bp)
    if not it then
        if c.trocarGold and set[3031] then
            local pl = acharDaLista({[3035] = true}, c.bp)
            if pl then g_game.use(pl) return end
        end
        semItens('apAviso', agora, 'AntiPush: nenhum item da lista nas bags abertas.')
        return
    end
    g_game.move(it, pp, math.min(c.qtd, math.max(1, it:getCount())))
    ultimoModo.apSoltou = true
end

local function tickFlores(player, agora)
    local c = cfgModo('flores')
    if not condicaoOk(c, player) or agora - (ultimoModo.mov or 0) < c.parado then return end
    if agora - (ultimoModo.fl or 0) < 300 then return end
    local set = conjunto(c.itens)
    if not next(set) then return end
    local pp = player:getPosition()
    for _, d in ipairs(ORDEM_DIRS) do
        if c.dirs[d] then
            local o = DIRS[d]
            local q = {x = pp.x + o[1], y = pp.y + o[2], z = pp.z}
            local tile = g_map.getTile(q)
            if tile and tile:isWalkable() and not tile:getTopCreature() then
                local tem = false
                for _, it in ipairs(tile:getItems() or {}) do if set[it:getId()] then tem = true break end end
                if not tem then
                    local it = acharDaLista(set, c.bp)
                    if not it then semItens('flAviso', agora, 'Flores: nenhuma flor da lista nas bags abertas.') return end
                    ultimoModo.fl = agora
                    g_game.move(it, q, 1)
                    return   -- uma por vez (o servidor limita os movimentos)
                end
            end
        end
    end
end

---------------------------------------------------------------- janela de configuracao (AntiPush / Flores)
local janelaCfgModo
local function wRotulo(pai, txt, cor, larg)
    local l = g_ui.createWidget('Label', pai)
    l:setFont('verdana-11px-rounded')
    l:setText(txt)
    l:setColor(cor or '#c8c8c8')
    if larg then l:setWidth(larg) l:setTextAutoResize(false) else l:setTextAutoResize(true) end
    return l
end
local function wLinha(pai, alt)
    local p = g_ui.createWidget('Panel', pai)
    p:setHeight(alt or 22)
    local lay = UIHorizontalLayout.create(p)
    lay:setSpacing(6)
    p:setLayout(lay)
    return p
end
local function wBotao(pai, txt, larg, fn)
    local b = g_ui.createWidget('Button', pai)
    b:setText(txt)
    b:setFont('verdana-11px-rounded')
    b:setWidth(larg or (b:getTextSize().width + 18))
    b:setHeight(20)
    b.onClick = function() if fn then fn(b) end end
    return b
end
local function wEdit(pai, txt, larg, fn)
    local e = g_ui.createWidget('TextEdit', pai)
    e:setWidth(larg or 60)
    e:setText(txt or '')
    e.onTextChange = function(_, t) if fn then fn(t) end end
    return e
end
-- grupo de opcoes (uma escolhida): a escolhida fica verde
local function wGrupo(pai, opcoes, atual, fn, larg)
    local l = wLinha(pai, 22)
    local bs = {}
    local function pintar(v)
        for _, b in ipairs(bs) do
            local on = b.valor == v
            b:setColor(on and '#70ff98' or '#a8a8a8')
            b:setText((on and '> ' or '') .. b.texto)
        end
    end
    for _, o in ipairs(opcoes) do
        local b = wBotao(l, o[1], larg or 130, function(b) pintar(b.valor) fn(b.valor) end)
        b.valor, b.texto = o[2], o[1]
        bs[#bs + 1] = b
    end
    pintar(atual)
    return l
end
local function wItens(pai, lista)
    local l = wLinha(pai, 34)
    for _, id in ipairs(lista) do
        local it = g_ui.createWidget('UIItem', l)
        it:setSize({width = 32, height = 32})
        it:setVirtual(true)
        it:setItemId(id)
        it:setTooltip('id ' .. id)
    end
    if #lista == 0 then wRotulo(l, '(nenhum item)', '#ff8080') end
    return l
end

function configurarModo(modo)
    if not CFG_MODO_PADRAO[modo] then return end
    if janelaCfgModo and not janelaCfgModo:isDestroyed() then janelaCfgModo:destroy() end
    local c = cfgModo(modo)
    local root = rootWidget
    local w = g_ui.createWidget('MainWindow', root)
    janelaCfgModo = w
    w:setText(modo == 'antipush' and 'AntiPush' or 'Flores')
    w:setSize({width = 530, height = modo == 'antipush' and 420 or 400})
    w:setPosition({x = math.floor((root:getWidth() - 530) / 2), y = math.floor((root:getHeight() - 400) / 2)})
    local col = g_ui.createWidget('Panel', w)
    col:fill('parent')
    local lay = UIVerticalLayout.create(col)
    lay:setSpacing(5)
    col:setLayout(lay)
    local function salvar() salvarCfgModo(modo, c) end
    local function montar() end

    local tecla = ''
    for _, b in pairs(barras) do for _, bt in ipairs(b.botoes) do if bt.def.modo == modo then tecla = bt.def.tecla or '' end end end
    wRotulo(col, 'Hotkey: ' .. (tecla ~= '' and tecla or 'nenhuma') .. '   (troque na aba Icones do Assistente)', '#9a9a9a')
    if modo == 'antipush' then
        wRotulo(col, 'Estilo do AntiPush:', '#e8c15a')
        wGrupo(col, {{'Soltar e pegar', 'pegar'}, {'Soltar e segurar', 'segurar'}, {'Apenas soltar', 'soltar'}}, c.estilo,
            function(v) c.estilo = v salvar() end, 158)
    end
    wRotulo(col, 'Quando agir (com o icone ligado):', '#e8c15a')
    wGrupo(col, {{'Sempre', 'off'}, {'Perto de inimigo', 'inimigo'}, {'Perto de qualquer um', 'qualquer'}}, c.auto,
        function(v) c.auto = v salvar() end, 158)
    if modo == 'flores' then
        wRotulo(col, 'Direcoes (onde soltar as flores em volta de voce):', '#e8c15a')
        for _, grupo in ipairs({{'N', 'E', 'S', 'W'}, {'NE', 'SE', 'SW', 'NW'}}) do
            local l = wLinha(col, 22)
            for _, d in ipairs(grupo) do
                local b
                b = wBotao(l, d, 118, function()
                    c.dirs[d] = not c.dirs[d] or nil
                    b:setColor(c.dirs[d] and '#70ff98' or '#a8a8a8')
                    salvar()
                end)
                b:setColor(c.dirs[d] and '#70ff98' or '#a8a8a8')
            end
        end
    end
    wRotulo(col, modo == 'antipush' and 'Itens (ids separados por virgula):' or 'Flores (ids separados por virgula):', '#e8c15a')
    local previa
    local lIds = wLinha(col, 22)
    local textoIds = table.concat(c.itens, ', ')
    wEdit(lIds, textoIds, 300, function(t)
        local novos = {}
        for id in t:gmatch('%d+') do novos[#novos + 1] = tonumber(id) end
        c.itens = novos
        salvar()
        c = cfgModo(modo)
        if previa and not previa:isDestroyed() then previa:destroy() end
        previa = wItens(col, c.itens)
        -- a previa fica logo abaixo do campo
        col:moveChildToIndex(previa, col:getChildIndex(lIds) + 1)
    end)
    previa = wItens(col, c.itens)
    local l2 = wLinha(col, 22)
    if modo == 'antipush' then
        wRotulo(l2, 'Qtd de drop (1-10):')
        wEdit(l2, tostring(c.qtd), 40, function(t) if tonumber(t) then c.qtd = tonumber(t) salvar() end end)
    end
    wRotulo(l2, 'Tempo parado (ms):')
    wEdit(l2, tostring(c.parado), 50, function(t) if tonumber(t) then c.parado = tonumber(t) salvar() end end)
    local l3 = wLinha(col, 22)
    wRotulo(l3, modo == 'antipush' and 'BP do AntiPush (id da backpack, 0 = qualquer):' or 'BP de flores (id da backpack, 0 = qualquer):')
    wEdit(l3, tostring(c.bp), 60, function(t) if tonumber(t) then c.bp = tonumber(t) salvar() end end)
    if modo == 'antipush' then
        local cb = g_ui.createWidget('CheckBox', col)
        cb:setText('Trocar gold: sem gold coin, usa 1 platinum para virar 100 gold')
        cb:setChecked(c.trocarGold and true or false)
        cb.onCheckChange = function(_, v) c.trocarGold = v salvar() end
    end
    wRotulo(col, modo == 'antipush' and 'Solta no seu sqm depois de ficar parado o tempo acima.'
        or 'Uma flor por vez em cada direcao livre, apos ficar parado.', '#8a8a8a')
    local lb = wLinha(col, 24)
    wBotao(lb, 'Redefinir', 90, function()
        local t = lerCfgModos() t[modo] = nil
        local ok, txt = pcall(json.encode, t)
        if ok then g_settings.set(chaveCfgModo(), txt) end
        addEvent(function() configurarModo(modo) end)
    end)
    wBotao(lb, (modosAtivos[modo] and 'Desligar' or 'Ligar') .. ' agora', 110, function(b)
        alternarModo(modo)
        b:setText((modosAtivos[modo] and 'Desligar' or 'Ligar') .. ' agora')
    end)
    wBotao(lb, 'Fechar', 90, function() w:destroy() janelaCfgModo = nil end)
    w.onEscape = function() w:destroy() janelaCfgModo = nil end
    w:raise()
    w:focus()
end

-- swap: HP abaixo de hp% equipa o item; HP acima de volta% recoloca o anterior (ou tira, energy ring)
local function itemDoSwap(modo)
    for _, b in pairs(barras) do
        for _, bt in ipairs(b.botoes) do if bt.def.modo == modo and tonumber(bt.def.item) then return tonumber(bt.def.item) end end
    end
    return SWAPS[modo].item
end
local function tickSwap(modo, player, agora)
    local sw = SWAPS[modo]
    local c = cfgModo(modo)
    local abaixo = math.max(5, math.min(95, tonumber(c.hp) or 40))
    local volta = math.max(abaixo + 5, math.min(99, tonumber(c.volta) or 70))
    local item = itemDoSwap(modo)
    local slot = SLOTS[sw.slot] or InventorySlotFinger
    local st = trocaEstado[modo] or {trocado = false}
    trocaEstado[modo] = st
    if st.t and agora - st.t < 1200 then return end
    local hp = hpPct(player)
    local atual = player:getInventoryItem(slot)
    local temNoSlot = atual and (atual:getId() == item or idNaBag(atual:getId()) == item)
    if not st.trocado and hp <= abaixo then
        if temNoSlot then st.trocado, st.original, st.t = true, nil, agora return end
        local it = g_game.findPlayerItem(item, -1)
        if it then
            st.original = atual and idNaBag(atual:getId()) or nil
            g_game.move(it, {x = 65535, y = slot, z = 0}, 1)
            st.trocado, st.t = true, agora
        end
    elseif st.trocado and hp >= volta then
        st.trocado, st.t = false, agora
        if st.original then
            local it = g_game.findPlayerItem(st.original, -1)
            if it then g_game.move(it, {x = 65535, y = slot, z = 0}, 1) return end
        end
        if sw.tirar and temNoSlot then g_game.move(atual, {x = 65535, y = InventorySlotBack, z = 0}, 1) end
    end
end

local function tickModos(_, pausado)
    if pausado or not g_game.isOnline() then return end
    local player = g_game.getLocalPlayer()
    if not player then return end
    local alvo = g_game.getAttackingCreature()
    if alvo and alvo:isPlayer() then ultimoAlvoPlayer = alvo:getName() end
    local agora = g_clock.millis()
    -- parado: o tempo conta desde o ultimo passo (AntiPush e Flores so agem parado)
    local pp = player:getPosition()
    local pa = ultimoModo.posMov
    if player:isWalking() or not pa or pa.x ~= pp.x or pa.y ~= pp.y or pa.z ~= pp.z then
        ultimoModo.mov, ultimoModo.posMov = agora, {x = pp.x, y = pp.y, z = pp.z}
    end
    for modo in pairs(SWAPS) do if modosAtivos[modo] then tickSwap(modo, player, agora) end end
    if modosAtivos.antipush then tickAntiPush(player, agora) end
    if modosAtivos.flores then tickFlores(player, agora) end
    if modosAtivos.ringswap then tickTroca('ringswap', player) end
    if modosAtivos.amuletswap then tickTroca('amuletswap', player) end
    if modosAtivos.fullchase and g_game.getChaseMode() ~= ChaseOpponent then g_game.setChaseMode(ChaseOpponent) end
    if modosAtivos.seguirlider and lider ~= '' and agora - (ultimoModo.lider or 0) > 1000 then
        ultimoModo.lider = agora
        if not g_game.getAttackingCreature() then
            local seg = g_game.getFollowingCreature()
            if not seg or seg:getName():lower() ~= lider:lower() then
                local c = criaturaPorNome(lider)
                if c then g_game.follow(c) end
            end
        end
    end
    -- segurar alvo: o alvo saiu da tela (ou o ataque caiu); quando ele aparece de novo, ataca de novo
    if modosAtivos.seguraralvo then
        if alvo then
            ultimoModo.alvoId = alvo:getId()
        elseif ultimoModo.alvoId and agora - (ultimoModo.segurar or 0) > 500 then
            ultimoModo.segurar = agora
            local c = g_map.getCreatureById(ultimoModo.alvoId)
            local pp = player:getPosition()
            if c and not c:isDead() and c:getHealthPercent() > 0 and c:getPosition() and c:getPosition().z == pp.z and c:canBeSeen() then
                g_game.attack(c)
            end
        end
    end
    -- trocar dinheiro: usa as pilhas de 100 gold/platinum (o servidor troca pela moeda maior)
    if modosAtivos.trocardinheiro and agora - (ultimoModo.troca or 0) > 1200 then
        ultimoModo.troca = agora
        for _, cont in pairs(g_game.getContainers()) do
            for _, it in pairs(cont:getItems()) do
                local id = it:getId()
                if (id == 3031 or id == 3035) and it:getCount() == 100 then
                    g_game.use(it)
                    return
                end
            end
        end
    end
    if modosAtivos.voltarpos and ultimoModo.pos and agora - (ultimoModo.volta or 0) > 1500 then
        ultimoModo.volta = agora
        local pp, alvoPos = player:getPosition(), ultimoModo.pos
        if not g_game.getAttackingCreature() and not player:isWalking() and pp.z == alvoPos.z
            and math.max(math.abs(pp.x - alvoPos.x), math.abs(pp.y - alvoPos.y)) > 1 then
            player:autoWalk(alvoPos)
        end
    end
end

local NOMES_MODO = {
    ringswap = 'Troca de anel', amuletswap = 'Troca de amuleto', fullchase = 'Perseguir sempre',
    seguirlider = 'Seguir lider', voltarpos = 'Voltar para a posicao',
    seguraralvo = 'Segurar alvo', trocardinheiro = 'Trocar dinheiro',
    antipush = 'AntiPush', flores = 'Flores',
    swapenergy = 'Swap energy ring', swapmight = 'Swap might ring', swapssa = 'Swap stone skin amulet',
    pausacaca = 'Cavebot e Alvos pausados',
}

alternarModo = function(modo)
    local v = not modosAtivos[modo]
    modosAtivos[modo] = v or nil
    local player = g_game.getLocalPlayer()
    if modo == 'voltarpos' and v and player then ultimoModo.pos = player:getPosition() end
    if modo == 'seguirlider' and v and lider == '' then
        msg('Defina o lider primeiro (mouse em cima dele + icone/tecla "Definir lider").', true)
        modosAtivos[modo] = nil v = false
    end
    if not v then trocaEstado[modo] = nil end
    -- AntiPush "soltar e pegar" desligado: recolhe o que ficou no seu sqm
    if modo == 'antipush' and not v and player then
        local c = cfgModo('antipush')
        if c.estilo == 'pegar' then
            local set = conjunto(c.itens)
            local function recolher()
                local tile = g_map.getTile(player:getPosition())
                for _, it in ipairs(tile and tile:getItems() or {}) do
                    if set[it:getId()] then g_game.move(it, {x = 65535, y = InventorySlotBack, z = 0}, math.max(1, it:getCount())) return end
                end
            end
            recolher()
            scheduleEvent(recolher, 400)
        end
        ultimoModo.apSoltou = false
    end
    -- dois swaps de anel ao mesmo tempo brigam pelo dedo: liga um, desliga o outro
    local outroAnel = ({swapenergy = 'swapmight', swapmight = 'swapenergy'})[modo]
    if v and outroAnel and modosAtivos[outroAnel] then
        modosAtivos[outroAnel] = nil
        trocaEstado[outroAnel] = nil
        msg((NOMES_MODO[outroAnel] or outroAnel) .. ': desligado (so um swap de anel por vez)')
    end
    if modo == 'pausacaca' then
        local A = modules.brt_assistente
        if A and A.pausarCaca then A.pausarCaca(v) else modosAtivos[modo] = nil v = false end
    end
    if modo == 'seguraralvo' then
        local a = g_game.getAttackingCreature()
        ultimoModo.alvoId = v and a and a:getId() or nil
    end
    msg((NOMES_MODO[modo] or modo) .. (v and ': LIGADO' or ': desligado'))
    for _, b in pairs(barras) do
        for _, bt in ipairs(b.botoes) do if bt.def.tipo == 'modo' then pintarModo(bt) end end
    end
end

-- outro modulo marca/desmarca um modo sem os efeitos do clique (ex.: Cacar de novo tira a "Pausa caca")
function forcarModo(modo, v)
    modosAtivos[modo] = v and true or nil
    for _, b in pairs(barras) do
        for _, bt in ipairs(b.botoes) do if bt.def.tipo == 'modo' then pintarModo(bt) end end
    end
end
function modoLigado(modo) return modosAtivos[modo] == true end

-- clique direito nos swaps: ligar/desligar e as porcentagens (salvas por personagem)
function menuSwap(modo, pos)
    local c = cfgModo(modo)
    local menu = g_ui.createWidget('PopupMenu')
    menu:setGameMenu(true)
    menu:addOption(modosAtivos[modo] and 'Desligar' or 'Ligar', function() alternarModo(modo) end)
    menu:addSeparator()
    for _, v in ipairs({20, 30, 40, 50, 60, 70, 80}) do
        menu:addOption(string.format('Equipar com vida abaixo de %d%%%s', v, v == tonumber(c.hp) and '  (atual)' or ''), function()
            local x = cfgModo(modo) x.hp = v
            if (tonumber(x.volta) or 0) <= v then x.volta = math.min(99, v + 20) end
            salvarCfgModo(modo, x)
            msg(string.format('%s: equipa abaixo de %d%%, tira acima de %d%%', NOMES_MODO[modo], v, x.volta))
        end)
    end
    menu:addSeparator()
    for _, v in ipairs({50, 60, 70, 80, 90, 95}) do
        menu:addOption(string.format('Tirar com vida acima de %d%%%s', v, v == tonumber(c.volta) and '  (atual)' or ''), function()
            local x = cfgModo(modo)
            if v <= (tonumber(x.hp) or 0) then msg('Tem que ser maior que o "equipar abaixo de" (' .. x.hp .. '%).', true) return end
            x.volta = v
            salvarCfgModo(modo, x)
            msg(string.format('%s: equipa abaixo de %d%%, tira acima de %d%%', NOMES_MODO[modo], x.hp, v))
        end)
    end
    menu:display(pos)
end

---------------------------------------------------------------- acoes de cliente
local function proximoPlayer()
    local player = g_game.getLocalPlayer()
    if not player then return end
    local pp = player:getPosition()
    local lista = {}
    for _, c in ipairs(g_map.getSpectators(pp, false)) do
        if c:isPlayer() and not c:isLocalPlayer() and c:getPosition().z == pp.z
            and c:getShield() == ShieldNone and c:getEmblem() ~= EmblemGreen and c:canBeSeen() then
            local p = c:getPosition()
            local inimigo = c:getEmblem() == EmblemRed and 0 or 1   -- guild inimiga primeiro
            lista[#lista + 1] = {c = c, ordem = inimigo * 100 + math.max(math.abs(p.x - pp.x), math.abs(p.y - pp.y))}
        end
    end
    if #lista == 0 then msg('Nenhum player na tela.', true) return end
    table.sort(lista, function(a, b) return a.ordem < b.ordem end)
    local atual = g_game.getAttackingCreature()
    local escolha = lista[1].c
    if atual then
        for i, v in ipairs(lista) do
            if v.c:getId() == atual:getId() then
                escolha = lista[i % #lista + 1].c
                break
            end
        end
    end
    g_game.attack(escolha)
end

local function definirAmigo(peloIcone)
    local c
    if not peloIcone then
        local tile = tileSobMouse()
        c = tile and tile:getTopCreature()
    end
    if not c then c = g_game.getFollowingCreature() or g_game.getAttackingCreature() end
    if not c or not c:isPlayer() or c:isLocalPlayer() then
        msg('Ponha o mouse em cima de um player (ou siga/ataque um) e use de novo.', true)
        return
    end
    salvarAmigo(c:getName())
    msg('Amigo definido: ' .. amigo)
end

local function proximaBp()
    local ultimo
    for _, c in pairs(g_game.getContainers()) do
        if not ultimo or c:getId() > ultimo:getId() then ultimo = c end
    end
    if not ultimo then msg('Abra uma backpack primeiro.', true) return end
    for _, it in ipairs(ultimo:getItems()) do
        if it:isContainer() then g_game.open(it, ultimo) return end
    end
    msg('Nao ha outra backpack dentro desta.', true)
end

local function abrirBp()
    local player = g_game.getLocalPlayer()
    local bp = player and player:getInventoryItem(InventorySlotBack)
    if bp then g_game.open(bp, nil) else msg('Sem backpack no slot.', true) end
end

local function exiva()
    local c = g_game.getAttackingCreature()
    local nome = (c and c:isPlayer()) and c:getName() or ultimoAlvoPlayer
    if nome == '' then msg('Ataque um player primeiro (ou ponha o mouse em cima e use de novo).', true) return end
    g_game.talk('exiva "' .. nome)
end

local function definirLider(peloIcone)
    local c
    if not peloIcone then
        local tile = tileSobMouse()
        c = tile and tile:getTopCreature()
    end
    if not c then c = g_game.getFollowingCreature() end
    if not c or not c:isPlayer() or c:isLocalPlayer() then
        msg('Ponha o mouse em cima do lider (ou siga ele) e use de novo.', true)
        return
    end
    lider = c:getName()
    g_settings.set('brtIconesLider', lider)
    msg('Lider definido: ' .. lider)
end

-- sqm em volta do alvo, comecando pela frente dele (para onde ele esta virado)
local FRENTE = {[North] = {0, -1}, [East] = {1, 0}, [South] = {0, 1}, [West] = {-1, 0},
    [NorthEast] = {1, -1}, [SouthEast] = {1, 1}, [SouthWest] = {-1, 1}, [NorthWest] = {-1, -1}}
local VOLTA = {{0, -1}, {1, -1}, {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}, {-1, -1}}

local function mwNoSqm(itemId, pos)
    local tile = g_map.getTile(pos)
    local coisa = tile and tile:getTopUseThing()
    if not coisa then return false end
    usarItemEm(itemId, coisa)
    return true
end

-- On Face: magic wall no sqm da frente do alvo
local function mwFrente(_, def)
    local alvo = g_game.getAttackingCreature()
    if not alvo or not alvo:getPosition() then msg('Ataque um alvo primeiro.', true) return end
    local d = FRENTE[alvo:getDirection()] or {0, 1}
    local p = alvo:getPosition()
    if not mwNoSqm(tonumber(def and def.item) or 3180, {x = p.x + d[1], y = p.y + d[2], z = p.z}) then
        msg('Nao da para por a magic wall na frente do alvo.', true)
    end
end

-- Trap: cada uso poe uma magic wall num sqm livre em volta do alvo (frente primeiro)
local function trap(_, def)
    local alvo = g_game.getAttackingCreature()
    local player = g_game.getLocalPlayer()
    if not alvo or not alvo:getPosition() or not player then msg('Ataque um alvo primeiro.', true) return end
    local p, pp = alvo:getPosition(), player:getPosition()
    local d = FRENTE[alvo:getDirection()] or {0, 1}
    local ordem = {d}
    for _, v in ipairs(VOLTA) do if v[1] ~= d[1] or v[2] ~= d[2] then ordem[#ordem + 1] = v end end
    for _, v in ipairs(ordem) do
        local q = {x = p.x + v[1], y = p.y + v[2], z = p.z}
        local tile = g_map.getTile(q)
        if tile and tile:isWalkable() and not tile:getTopCreature() and not (q.x == pp.x and q.y == pp.y) then
            if mwNoSqm(tonumber(def and def.item) or 3180, q) then return end
        end
    end
    msg('O alvo ja esta cercado (nenhum sqm livre em volta).', true)
end

-- usar o que esta no sqm sob o mouse (bueiro, escada, alavanca, porta)
local function usarSobMouse()
    local tile = tileSobMouse()
    local coisa = tile and tile:getTopUseThing()
    if coisa then g_game.use(coisa) else msg('Ponha o mouse em cima do bueiro/escada/alavanca e use de novo.', true) end
end

local ACOES = {
    mwfrente = mwFrente,
    trap = trap,
    usarsobmouse = usarSobMouse,
    refilagora = function()
        local A = modules.brt_assistente
        if A and A.CAVE and A.CAVE.refilAgora then A.CAVE.refilAgora() else msg('Assistente nao carregado.', true) end
    end,
    proximabp = proximaBp,
    abrirbp = abrirBp,
    exiva = exiva,
    definirlider = definirLider,
    proximo  = function() if modules.game_battle then modules.game_battle.attackNext(false) end end,
    anterior = function() if modules.game_battle then modules.game_battle.attackNext(true) end end,
    proximoplayer = proximoPlayer,
    definiramigo  = definirAmigo,
    parar  = function() g_game.cancelAttackAndFollow() ultimoModo.alvoId = nil end,
    seguir = function()
        local c = g_game.getAttackingCreature()
        if c then g_game.follow(c) else msg('Sem alvo para seguir.', true) end
    end,
    chase = function()
        local novo = g_game.getChaseMode() == ChaseOpponent and DontChase or ChaseOpponent
        g_game.setChaseMode(novo)
        msg(novo == ChaseOpponent and 'Perseguindo o alvo.' or 'Parado (nao persegue).')
    end,
    modo = function()
        local m = g_game.getFightMode() % 3 + 1
        g_game.setFightMode(m)
        msg(({'Modo ofensivo.', 'Modo equilibrado.', 'Modo defensivo.'})[m])
    end,
    seguro = function()
        local v = not g_game.isSafeFight()
        g_game.setSafeFight(v)
        msg(v and 'Modo seguro LIGADO (nao ataca players sem querer).' or 'Modo seguro DESLIGADO (PvP).', not v)
    end,
}

---------------------------------------------------------------- executar um icone
local function executar(def, peloIcone, automatico)
    if not g_game.isOnline() then return end
    local player = g_game.getLocalPlayer()
    if not player then return end
    local tipo, id = def.tipo, tonumber(def.item)

    if tipo == 'magia' then
        if def.palavras and def.palavras ~= '' then g_game.talk(def.palavras) end
    elseif tipo == 'usar' and id then
        g_game.useInventoryItem(id)
    elseif tipo == 'emsi' and id then
        usarItemEm(id, player)
    elseif tipo == 'noalvo' and id then
        local alvo = g_game.getAttackingCreature()
        if alvo and alvo:getTile() then usarItemEm(id, alvo) elseif not automatico then abrirMira(id) end
    elseif tipo == 'nocursor' and id then
        local tile = (not peloIcone) and tileSobMouse()
        if not tile then abrirMira(id) return end
        local virtual = Item.create(id)
        local coisa = (virtual:isFluidContainer() or virtual:isMultiUse()) and tile:getTopMultiUseThing() or tile:getTopUseThing()
        if coisa then usarItemEm(id, coisa) else abrirMira(id) end
    elseif tipo == 'mira' and id then
        abrirMira(id)
    elseif tipo == 'equipar' and id then
        local slot = SLOTS[def.slot or 'anel'] or InventorySlotFinger
        local atual = player:getInventoryItem(slot)
        if atual and (atual:getId() == id or idNaBag(atual:getId()) == id) then return end
        local it = g_game.findPlayerItem(id, -1)
        if not it then if not automatico then msg('Item nao encontrado nas bags abertas.', true) end return end
        g_game.move(it, {x = 65535, y = slot, z = 0}, 1)
    elseif tipo == 'noamigo' and id then
        local c = criaturaPorNome(amigo)
        if c then usarItemEm(id, c) else msg(amigo == '' and 'Defina um amigo primeiro.' or (amigo .. ' nao esta na tela.'), true) end
    elseif tipo == 'sioamigo' then
        if amigo == '' then msg('Defina um amigo primeiro.', true) return end
        g_game.talk('exura sio "' .. amigo)
    elseif tipo == 'acao' then
        local f = ACOES[def.acao]
        if f then f(peloIcone, def) end
    elseif tipo == 'modo' then
        if NOMES_MODO[def.modo] then alternarModo(def.modo) end
    end
end


---------------------------------------------------------------- liga/desliga automatico (estilo OTCv8)
local ligados = {}        -- [chave] = true
local ultimoUso = {}      -- [chave] = ms
local ultimoGrupo = {}    -- [grupo] = ms (exhaust compartilhado)
local apelidoEquip = {}   -- id que aparece no slot depois de equipar (anel ativo) -> id original
local equipPendente = {}  -- [slot] = {id, t}
local eventoAuto
local pintarAuto

local function chaveDe(barraId, def) return barraId .. '|' .. (def.nome or '?') end

-- ajustes do clique direito (lidos 1 vez; ler do arquivo de config a cada tique pesava)
local cacheLimites
local function limites()
    if not cacheLimites then cacheLimites = g_settings.getNode('brtIconesLimites') or {} end
    return cacheLimites
end
local function gravarLimites(l)
    cacheLimites = l
    g_settings.setNode('brtIconesLimites', l)
end

-- valor configurado (com o ajuste feito no clique direito, se houver)
local function limite(chave, campo, padrao)
    local l = limites()[chave]
    if type(l) == 'table' and tonumber(l[campo]) then return tonumber(l[campo]) end
    return padrao
end

local function salvarLigados()
    local player = g_game.getLocalPlayer()
    if not player then return end
    local todos = g_settings.getNode('brtIconesLigados') or {}
    local meus = {}
    for k in pairs(ligados) do meus[k] = true end
    todos[player:getName()] = meus
    g_settings.setNode('brtIconesLigados', todos)
end

local function carregarLigados()
    ligados = {}
    local player = g_game.getLocalPlayer()
    if not player then return end
    local todos = g_settings.getNode('brtIconesLigados') or {}
    for k, v in pairs(todos[player:getName()] or {}) do if v then ligados[k] = true end end
end

local function temEstado(player, flag)
    local st = player:getStates() or 0
    return math.floor(st / flag) % 2 == 1
end

local function mpPct(player)
    local m = player:getMaxMana()
    return m > 0 and player:getMana() * 100 / m or 100
end

local function monstrosPerto(player, raio)
    local n = 0
    local pp = player:getPosition()
    for _, c in ipairs(g_map.getSpectatorsInRange(pp, false, raio, raio)) do
        if c:isMonster() and not c:isDead() and c:getPosition().z == pp.z and c:getHealthPercent() > 0 then n = n + 1 end
    end
    return n
end

-- grupo de exhaust (no 8.60 potions/runas/magias tem 1 a 2 s entre um uso e outro)
local function grupoDe(def, a)
    if a.grupo then return a.grupo end
    if def.tipo == 'usar' then return 'comida' end
    if def.tipo == 'emsi' or def.tipo == 'noamigo' then return 'item' end
    if def.tipo == 'noalvo' then return 'runa' end
    if def.tipo == 'equipar' then return 'equip' end
    if a.quando == 'hp' or a.quando == 'amigo' or a.quando == 'hpmp' then return 'cura' end
    return 'magia'
end
local EXHAUST = {item = 1050, runa = 2050, cura = 1050, magia = 2050, equip = 1500, comida = 1000}
local OFENSIVO = {monstros = true, atacando = true}

local function equipado(player, def)
    local slot = SLOTS[def.slot or 'anel'] or InventorySlotFinger
    local it = player:getInventoryItem(slot)
    if not it then return false end
    local id = it:getId()
    local quer = tonumber(def.item)
    if id == quer or idNaBag(id) == quer or apelidoEquip[id] == quer then return true end
    -- anel/amuleto que muda de id ao ser equipado (energy ring, life ring...): aprende o novo id
    local p = equipPendente[slot]
    -- so aprende se o item do slot mudou depois de mandar equipar (senao um anel qualquer que ja
    -- estava no slot seria confundido com o que o icone quer)
    if p and p.id == quer and id ~= p.antes and g_clock.millis() - p.t < 3000 then
        apelidoEquip[id] = quer
        equipPendente[slot] = nil
        return true
    end
    return false
end

-- dados da magia (lista de magias do servidor em gamelib/spells.lua): level e mana
local cacheMagia = {}
local function dadosMagia(palavras)
    if not palavras or palavras == '' then return nil end
    local w = palavras:lower():gsub('%s*".*$', '')
    if cacheMagia[w] == nil then
        local ok, d = pcall(function() return Spells and Spells.getSpellByWords and Spells.getSpellByWords(w) end)
        cacheMagia[w] = (ok and d) or false
    end
    return cacheMagia[w] or nil
end

-- sem mana ou level para a magia: o automatico espera (antes ficava falando e recebendo
-- "You do not have enough mana" a cada 2 s)
local function podeLancar(def, player)
    if def.tipo ~= 'magia' then return true end
    local d = dadosMagia(def.palavras)
    if not d then return true end
    if (tonumber(d.mana) or 0) > player:getMana() then return false end
    if (tonumber(d.level) or 0) > player:getLevel() then return false end
    return true
end

local function deveAgir(chave, def, a, player)
    if not podeLancar(def, player) then return false end
    local q = a.quando
    if OFENSIVO[q] and temEstado(player, PlayerStates.Pz) then return false end
    if q == 'hp' then return hpPct(player) <= limite(chave, 'abaixo', tonumber(a.abaixo) or 70)
    elseif q == 'mp' then return mpPct(player) <= limite(chave, 'abaixo', tonumber(a.abaixo) or 50)
    elseif q == 'hpmp' then
        return hpPct(player) <= limite(chave, 'hp', tonumber(a.hp) or 60) or mpPct(player) <= limite(chave, 'mp', tonumber(a.mp) or 50)
    elseif q == 'sempre' then return true
    elseif q == 'semhaste' then return not temEstado(player, PlayerStates.Haste) and not temEstado(player, PlayerStates.Pz)
    elseif q == 'semshield' then return not temEstado(player, PlayerStates.ManaShield)
    elseif q == 'veneno' then return temEstado(player, PlayerStates.Poison)
    elseif q == 'paralisado' then return temEstado(player, PlayerStates.Paralyze)
    elseif q == 'monstros' then
        return monstrosPerto(player, tonumber(a.raio) or 1) >= limite(chave, 'minimo', tonumber(a.minimo) or 1)
    elseif q == 'atacando' then
        local alvo = g_game.getAttackingCreature()
        if not alvo or alvo:isDead() or not alvo:getTile() then return false end
        local pp, ap = player:getPosition(), alvo:getPosition()
        return ap.z == pp.z and math.max(math.abs(ap.x - pp.x), math.abs(ap.y - pp.y)) <= 7
    elseif q == 'equipado' then return not equipado(player, def)
    elseif q == 'amigo' then
        if amigo == '' then return false end
        local c = criaturaPorNome(amigo)
        return c ~= nil and c:getHealthPercent() > 0 and c:getHealthPercent() <= limite(chave, 'abaixo', tonumber(a.abaixo) or 50)
    end
    return false
end

-- ordem: curas primeiro (vida, amigo, spirit), depois o resto
local PRIORIDADE = {hp = 1, amigo = 2, hpmp = 3, paralisado = 4, veneno = 5, semshield = 6}
local filaAuto = {}

local function montarFilaAuto()
    filaAuto = {}
    for bid, b in pairs(barras) do
        for _, bt in ipairs(b.botoes) do
            if type(bt.def.auto) == 'table' then
                filaAuto[#filaAuto + 1] = {chave = chaveDe(bid, bt.def), def = bt.def, a = bt.def.auto, bt = bt,
                    p = PRIORIDADE[bt.def.auto.quando] or 10}
            end
        end
    end
    table.sort(filaAuto, function(x, y) return x.p < y.p end)
end


-- motor unico do Assistente (exhaust compartilhado com a cura dele e pausa geral), se existir
local function motor()
    local a = modules.brt_assistente
    return a and a.MOTOR
end

local function grupoLivre(g, agora)
    local m = motor()
    if m then return m.livre(g == 'cura' and 'cura' or g) end
    return agora - (ultimoGrupo[g] or 0) >= (EXHAUST[g] or 1000)
end

local function usarGrupo(g, agora)
    local m = motor()
    if m then m.usar(g) end
    ultimoGrupo[g] = agora
end

-- o servidor recusou o ultimo automatico (potion de outra vocacao, level baixo...): espera 60 s
local ultimoPorTipo = {}     -- 'item' (potion/runa/comida) ou 'magia' -> {e, t}
local RECUSAS = {{'may drink this fluid', 'item'}, {'You cannot use this', 'item'}, {'level is too low', 'item'},
    {'You do not have enough mana', 'magia'}, {'You need to learn this spell', 'magia'}, {'Your vocation cannot', 'magia'}}
local function aoRecusa(mode, texto)
    if type(texto) ~= 'string' then return end
    for _, r in ipairs(RECUSAS) do
        if texto:find(r[1], 1, true) then
            local u = ultimoPorTipo[r[2]]
            if not u or g_clock.millis() - u.t > 1500 then return end
            local e = u.e
            ultimoPorTipo[r[2]] = nil
            ultimoUso[e.chave] = g_clock.millis() + 60000
            msg(rotuloDe(e.def) .. ': o servidor recusou (' .. texto:sub(1, 50) .. '). Tento de novo em 1 min.', true)
            return
        end
    end
end

-- a recusa de potion vem como fala laranja do proprio personagem (onTalk), as outras como mensagem
local function aoFalaRecusa(nome, nivel, modo, texto) aoRecusa(modo, texto) end

local function tickAuto(_, pausado)
    if pausado or not g_game.isOnline() or next(ligados) == nil then return end
    local player = g_game.getLocalPlayer()
    if not player or player:getHealth() <= 0 then return end
    local agora = g_clock.millis()
    local usouGrupo = {}
    for _, e in ipairs(filaAuto) do
        if ligados[e.chave] then
            local g = grupoDe(e.def, e.a)
            local intervalo = (tonumber(e.a.intervalo) or 0) * 1000
            if not usouGrupo[g] and grupoLivre(g, agora)
                and agora - (ultimoUso[e.chave] or 0) >= math.max(intervalo, EXHAUST[g] or 1000)
                and deveAgir(e.chave, e.def, e.a, player) then
                local pode = true
                local t = e.def.tipo
                if (t == 'emsi' or t == 'usar' or t == 'noalvo' or t == 'noamigo') and tonumber(e.def.item)
                    and not g_game.findPlayerItem(tonumber(e.def.item), -1) then
                    -- sem o item nas bags: nao tenta (nem gasta a vez da potion/runa)
                    pode = false
                    ultimoUso[e.chave] = agora
                elseif t == 'equipar' then
                    -- sem o item nas bags abertas nao faz nada (e nao gasta a vez dos outros)
                    if g_game.findPlayerItem(tonumber(e.def.item), -1) then
                        local slot = SLOTS[e.def.slot or 'anel'] or InventorySlotFinger
                        local atual = player:getInventoryItem(slot)
                        equipPendente[slot] = {id = tonumber(e.def.item), t = agora, antes = atual and atual:getId() or 0}
                    else
                        pode = false
                        ultimoUso[e.chave] = agora
                    end
                end
                if pode then
                    ultimoPorTipo[e.def.tipo == 'magia' and 'magia' or 'item'] = {e = e, t = agora}
                    ultimoUso[e.chave], usouGrupo[g] = agora, true
                    usarGrupo(g, agora)
                    executar(e.def, true, true)
                end
            end
        end
    end
end

local function alternarAuto(barraId, bt)
    local chave = chaveDe(barraId, bt.def)
    local v = not ligados[chave]
    ligados[chave] = v or nil
    salvarLigados()
    if pintarAuto then pintarAuto(bt) end
    if v and bt.def.auto.quando == 'amigo' and amigo == '' then
        msg('Defina o amigo primeiro (mouse em cima dele + icone "Amigo").', true)
    end
    msg(rotuloDe(bt.def) .. (v and ': LIGADO' or ': desligado'))
end

---------------------------------------------------------------- interface
local function estaLigado(bt)
    if not bt.def then return false end
    if bt.def.tipo == 'modo' then return modosAtivos[bt.def.modo] and true or false end
    if type(bt.def.auto) == 'table' then return ligados[chaveDe(bt.barraId, bt.def)] and true or false end
    return false
end

local function corBorda(bt)
    if estaLigado(bt) then return '#48e070' end
    return '#26406e'
end

pintarModo = function(bt)
    if not bt.caixa or bt.caixa:isDestroyed() then return end
    local on = estaLigado(bt)
    bt.caixa:setBorderColor(corBorda(bt))
    bt.caixa:setBorderWidth(on and 2 or 1)
    bt.caixa:setBackgroundColor(on and '#144726dd' or '#081020dd')
    if bt.rotulo then bt.rotulo:setColor(on and '#70ff98' or '#dbe6f7') end
    -- faixa de status (como o OTCv8): verde ligado, vermelho desligado
    if bt.status then bt.status:setBackgroundColor(on and '#30d050' or '#c03030') end
end
pintarAuto = pintarModo

local function piscar(bt)
    local cx = bt.caixa or bt
    cx:setBorderColor('#f5d77a')
    scheduleEvent(function()
        if not cx:isDestroyed() then cx:setBorderColor(corBorda(bt)) end
    end, 150)
end

local function salvarPos(b)
    local p = b.janela:getPosition()
    g_settings.set('brtIcones2_' .. b.id .. '_x', p.x)
    g_settings.set('brtIcones2_' .. b.id .. '_y', p.y)
end

local function limitarNaTela(b)
    local root = modules.game_interface.getRootPanel()
    local r, w = root:getRect(), b.janela:getSize()
    local p = b.janela:getPosition()
    local x = math.max(r.x, math.min(p.x, r.x + r.width - w.width))
    local y = math.max(r.y, math.min(p.y, r.y + r.height - w.height))
    b.janela:setPosition({x = x, y = y})
end

local function organizar(b)
    local n = #b.botoes
    local col = b.colunas
    if b.horizontal then col = math.ceil(n / math.max(1, b.colunas)) end
    col = math.max(1, math.min(col, n))
    local linhas = math.ceil(n / col)
    local esp = ESP
    for i, bt in ipairs(b.botoes) do
        local c, l = (i - 1) % col, math.floor((i - 1) / col)
        bt:setMarginLeft(3 + c * (CW + esp))
        bt:setMarginTop(19 + l * (CH + esp))
    end
    b.janela:setSize({width = math.max(6 + col * (CW + esp) - esp, 40), height = 22 + linhas * (CH + esp) - esp})
end

local function moverPara(b, x, y)
    b.janela:setPosition({x = x, y = y})
end

local function menuTitulo(b, pos)
    local menu = g_ui.createWidget('PopupMenu')
    menu:setGameMenu(true)
    menu:addOption(b.horizontal and 'Ficar vertical' or 'Ficar horizontal', function()
        b.horizontal = not b.horizontal
        g_settings.set('brtIcones2_' .. b.id .. '_horiz', b.horizontal)
        organizar(b) limitarNaTela(b)
    end)
    menu:addOption('Colunas: ' .. b.colunas .. ' (mudar)', function()
        b.colunas = b.colunas % 4 + 1
        g_settings.set('brtIcones2_' .. b.id .. '_col', b.colunas)
        organizar(b) limitarNaTela(b)
    end)
    menu:addOption(b.travada and 'Destravar posição' or 'Travar posição', function()
        b.travada = not b.travada
        g_settings.set('brtIcones2_' .. b.id .. '_trava', b.travada)
    end)
    menu:addSeparator()
    menu:addOption('Esconder (' .. (b.teclaMostrar or '') .. ' mostra de novo)', function()
        b.janela:hide()
        g_settings.set('brtIcones2_' .. b.id .. '_oculta', true)
    end)
    menu:display(pos)
end


-- clique direito num icone liga/desliga: usar uma vez, ajustar a porcentagem
local AJUSTES = {hp = {'abaixo', 'Vida abaixo de'}, mp = {'abaixo', 'Mana abaixo de'}, amigo = {'abaixo', 'Vida do amigo abaixo de'}}
local function menuIcone(barraId, bt, pos)
    local def, a = bt.def, bt.def.auto
    local chave = chaveDe(barraId, def)
    local menu = g_ui.createWidget('PopupMenu')
    menu:setGameMenu(true)
    menu:addOption(ligados[chave] and 'Desligar' or 'Ligar', function() alternarAuto(barraId, bt) end)
    menu:addOption('Usar agora (uma vez)', function() piscar(bt) executar(def, true) end)
    local function opcoesPct(campo, texto, padrao)
        menu:addSeparator()
        local atual = limite(chave, campo, padrao)
        for _, v in ipairs({20, 30, 40, 50, 60, 70, 80, 90}) do
            menu:addOption(string.format('%s %d%%%s', texto, v, v == atual and '  (atual)' or ''), function()
                local l = limites()
                l[chave] = type(l[chave]) == 'table' and l[chave] or {}
                l[chave][campo] = v
                gravarLimites(l)
                msg(string.format('%s: %s %d%%', rotuloDe(def), texto, v))
            end)
        end
    end
    local aj = AJUSTES[a.quando]
    if aj then opcoesPct(aj[1], aj[2], tonumber(a.abaixo) or 50) end
    if a.quando == 'hpmp' then
        opcoesPct('hp', 'Vida abaixo de', tonumber(a.hp) or 60)
        opcoesPct('mp', 'Mana abaixo de', tonumber(a.mp) or 50)
    end
    if a.quando == 'monstros' then
        menu:addSeparator()
        local atual = limite(chave, 'minimo', tonumber(a.minimo) or 1)
        for v = 1, 6 do
            menu:addOption(string.format('Com %d monstro(s) perto%s', v, v == atual and '  (atual)' or ''), function()
                local l = limites()
                l[chave] = type(l[chave]) == 'table' and l[chave] or {}
                l[chave].minimo = v
                gravarLimites(l)
                msg(string.format('%s: com %d monstro(s) perto', rotuloDe(def), v))
            end)
        end
    end
    menu:display(pos)
end

local function criarBarra(id, titulo, lista, xPadrao, yPadrao, teclaMostrar)
    local root = modules.game_interface.getRootPanel()
    local b = {id = id, botoes = {}, teclaMostrar = teclaMostrar}
    b.colunas = g_settings.getNumber('brtIcones2_' .. id .. '_col', tonumber(CFG.colunas) or 3)
    b.horizontal = g_settings.getBoolean('brtIcones2_' .. id .. '_horiz', false)
    b.travada = g_settings.getBoolean('brtIcones2_' .. id .. '_trava', false)

    local j = g_ui.createWidget('UIWidget', root)
    j:setId('brtIcones_' .. id)
    local alfa = math.floor(255 * math.max(0.84, math.min(1, tonumber(CFG.opacidade) or 0.90)))
    j:setBackgroundColor(string.format('#0b1426%02x', alfa))
    j:setBorderWidth(1)
    j:setBorderColor('#c9a24b')
    j:setPhantom(false)
    b.janela = j

    local t = g_ui.createWidget('UIWidget', j)
    t:setText(titulo)
    t:setFont('verdana-11px-rounded')
    t:setColor('#e8c15a')
    t:setBackgroundColor('#11203de6')
    t:setBorderWidthBottom(1)
    t:setBorderColorBottom('#c9a24b66')
    t:setTextAlign(AlignCenter)
    t:setHeight(17)
    t:addAnchor(AnchorTop, 'parent', AnchorTop)
    t:addAnchor(AnchorLeft, 'parent', AnchorLeft)
    t:addAnchor(AnchorRight, 'parent', AnchorRight)
    t:setDraggable(true)
    t:setTooltip('Arraste para mover. Clique direito: opções.')
    t.onDragEnter = function(self, mousePos)
        if b.travada then return false end
        local p = j:getPosition()
        self.desloc = {x = mousePos.x - p.x, y = mousePos.y - p.y}
        return true
    end
    t.onDragMove = function(self, mousePos)
        if not self.desloc then return false end
        moverPara(b, mousePos.x - self.desloc.x, mousePos.y - self.desloc.y)
        return true
    end
    t.onDragLeave = function(self)
        self.desloc = nil
        limitarNaTela(b) salvarPos(b)
        return true
    end
    t.onMouseRelease = function(self, mousePos, button)
        if button == MouseRightButton then menuTitulo(b, mousePos) return true end
        return false
    end
    b.titulo = t

    for _, def in ipairs(lista) do
        local cel = g_ui.createWidget('UIWidget', j)
        cel:setSize({width = CW, height = CH})
        cel:addAnchor(AnchorTop, 'parent', AnchorTop)
        cel:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        local bt = g_ui.createWidget('UIWidget', cel)   -- a caixa do icone
        bt:setSize({width = TAM, height = TAM})
        bt:addAnchor(AnchorTop, 'parent', AnchorTop)
        bt:addAnchor(AnchorHorizontalCenter, 'parent', AnchorHorizontalCenter)
        bt:setBackgroundColor('#081020dd')
        bt:setBorderWidth(1)
        bt:setBorderColor('#26406e')
        cel.caixa = bt
        if COM_ROTULO then
            local rt = g_ui.createWidget('UIWidget', cel)
            rt:setText(rotuloDe(def))
            rt:setFont('verdana-9px-bold')
            rt:setColor('#dbe6f7')
            rt:setTextAlign(AlignCenter)
            rt:setPhantom(true)
            rt:setHeight(12)
            rt:addAnchor(AnchorBottom, 'parent', AnchorBottom)
            rt:addAnchor(AnchorLeft, 'parent', AnchorLeft)
            rt:addAnchor(AnchorRight, 'parent', AnchorRight)
            cel.rotulo = rt
        end
        bt:setPhantom(true)
        cel.def = def
        cel.barraId = id
        cel.textoTooltip = (def.nome or '?') .. ((def.tecla and def.tecla ~= '') and ('  [' .. def.tecla .. ']') or '')
        if type(def.auto) == 'table' then
            cel.textoTooltip = cel.textoTooltip .. '\nLiga/desliga (verde = ligado). Clique direito: opcoes.'
            local st = g_ui.createWidget('UIWidget', bt)
            st:setPhantom(true)
            st:setHeight(3)
            st:addAnchor(AnchorBottom, 'parent', AnchorBottom)
            st:addAnchor(AnchorLeft, 'parent', AnchorLeft)
            st:addAnchor(AnchorRight, 'parent', AnchorRight)
            st:setMarginLeft(1) st:setMarginRight(1) st:setMarginBottom(1)
            cel.status = st
        end
        cel:setTooltip(cel.textoTooltip)

        if tonumber(def.item) then
            local it = g_ui.createWidget('UIItem', bt)
            it:setVirtual(true)
            it:setItemId(tonumber(def.item))
            it:setPhantom(true)
            it:fill('parent')
            it:setMargin(1)
            cel.icone = it
            local q = g_ui.createWidget('UIWidget', bt)
            q:setFont('verdana-9px-bold')
            q:setColor('#ffffff')
            q:setTextAlign(AlignBottomRight)
            q:setPhantom(true)
            q:fill('parent')
            q:setMarginRight(2)
            cel.qtd = q
        else
            local l = g_ui.createWidget('UIWidget', bt)
            if def.tipo == 'magia' and Spells and Spells.getSpellByWords and not dadosMagia(def.palavras) then
                -- palavras que nao sao de nenhuma magia do servidor (erro de digitacao, magia desativada)
                l:setOpacity(0.4)
                cel.textoTooltip = cel.textoTooltip .. '\nAtencao: estas palavras nao sao de nenhuma magia do servidor.'
                g_logger.warning('[brt_icones] magia nao existe no servidor: ' .. tostring(def.palavras))
                cel:setTooltip(cel.textoTooltip)
            end
            local txtCurto = (def.texto or '?'):sub(1, 5)
            l:setText(txtCurto)
            local fonteTxt = (#txtCurto >= 5) and 'verdana-9px-bold' or (TAM >= 40 and 'verdana-11px-rounded' or (TAM >= 36 and 'verdana-9px-bold' or 'small-9px'))
            l:setFont(fonteTxt)
            l:setColor(def.tipo == 'magia' and '#8ec8ff' or def.tipo == 'modo' and '#70ff98' or '#f5d27a')
            l:setTextAlign(AlignCenter)
            l:setPhantom(true)
            l:fill('parent')
            l:setMarginTop(5)
        end
        if CFG.mostrarTecla ~= false and def.tecla and def.tecla ~= '' then
            local k = g_ui.createWidget('UIWidget', bt)
            k:setText(abreviar(def.tecla))
            k:setFont('small-9px')
            k:setColor('#e8c15a')
            k:setTextAlign(AlignTopLeft)
            k:setPhantom(true)
            k:fill('parent')
            k:setMarginLeft(2)
            k:setMarginTop(1)
        end
        cel.onClick = function(self)
            if type(def.auto) == 'table' then alternarAuto(id, self) return end
            piscar(self)
            executar(def, true)
        end
        cel.onMouseRelease = function(self, mousePos, button)
            if button == MouseRightButton and def.tipo == 'modo' and SWAPS[def.modo] then menuSwap(def.modo, mousePos) return true end
            if button == MouseRightButton and def.tipo == 'modo' and CFG_MODO_PADRAO[def.modo] then configurarModo(def.modo) return true end
            if button ~= MouseRightButton or type(def.auto) ~= 'table' then return false end
            menuIcone(id, self, mousePos)
            return true
        end
        pintarModo(cel)
        b.botoes[#b.botoes + 1] = cel
    end

    local x = g_settings.getNumber('brtIcones2_' .. id .. '_x', -1)
    local y = g_settings.getNumber('brtIcones2_' .. id .. '_y', -1)
    if x < 0 or y < 0 then x, y = xPadrao(), yPadrao() end
    organizar(b)
    moverPara(b, x, y)
    limitarNaTela(b)
    if g_settings.getBoolean('brtIcones2_' .. id .. '_oculta', false) then j:hide() end
    barras[id] = b
    return b
end

---------------------------------------------------------------- contagem de itens (1x por segundo)
local function atualizarContagem()
    local player = g_game.getLocalPlayer()
    if not player then return end
    local algumaVisivel = false
    for _, b in pairs(barras) do if b.janela:isVisible() then algumaVisivel = true break end end
    if not algumaVisivel then return end
    local qtd = {}
    for i = InventorySlotFirst, InventorySlotLast do
        local it = player:getInventoryItem(i)
        if it then
            local id = idNaBag(it:getId())
            qtd[id] = (qtd[id] or 0) + math.max(1, it:getCount())
        end
    end
    for _, cont in pairs(g_game.getContainers()) do
        for _, it in pairs(cont:getItems()) do
            qtd[it:getId()] = (qtd[it:getId()] or 0) + math.max(1, it:getCount())
        end
    end
    for _, b in pairs(barras) do
        if b.janela:isVisible() then
            for _, bt in ipairs(b.botoes) do
                if bt.qtd then
                    local n = qtd[tonumber(bt.def.item)] or 0
                    bt.qtd:setText(n > 0 and (n > 999 and '999+' or tostring(n)) or '')
                    bt.icone:setOpacity(n > 0 and 1 or 0.35)
                end
            end
        end
    end
end

---------------------------------------------------------------- hotkeys
local function ligarTecla(tecla, f)
    if not tecla or tecla == '' then return end
    local root = modules.game_interface.getRootPanel()
    g_keyboard.bindKeyDown(tecla, f, root)
    teclasLigadas[#teclasLigadas + 1] = {tecla, f}
end

local function alternar(id)
    local b = barras[id]
    if not b then return end
    local v = not b.janela:isVisible()
    b.janela:setVisible(v)
    g_settings.set('brtIcones2_' .. id .. '_oculta', not v)
    if v then limitarNaTela(b) atualizarContagem() end
end

local function destruir()
    if eventoModos then removeEvent(eventoModos) eventoModos = nil end
    if eventoAuto then removeEvent(eventoAuto) eventoAuto = nil end
    local m = motor()
    if m then m.remover('icones') m.remover('icones_modos') end
    modosAtivos, trocaEstado, ultimoModo = {}, {}, {}
    ligados, ultimoUso, ultimoGrupo, equipPendente, filaAuto = {}, {}, {}, {}, {}
    cacheLimites = nil
    local root = modules.game_interface and modules.game_interface.getRootPanel()
    for _, par in ipairs(teclasLigadas) do
        -- passa a funcao: desliga so a NOSSA ligacao, nunca hotkeys suas com a mesma tecla
        if root then g_keyboard.unbindKeyDown(par[1], par[2], root) end
    end
    teclasLigadas = {}
    if eventoContagem then removeEvent(eventoContagem) eventoContagem = nil end
    for _, b in pairs(barras) do
        if b.janela and not b.janela:isDestroyed() then b.janela:destroy() end
    end
    barras = {}
end

local criarTudo
---------------------------------------------------------------- preferencias (aba Icones do Assistente)
-- por personagem: icone desligado (sai da tela e a hotkey para), hotkey trocada, item trocado
local function chavePref() return 'brtIconesPref_' .. ((g_game.getCharacterName() or 'padrao'):gsub('[^%w]', '_')) end
local function lerPrefs()
    local ok, t = pcall(function() return json.decode(g_settings.getString(chavePref(), '')) end)
    if not ok or type(t) ~= 'table' then t = {} end
    t.off = type(t.off) == 'table' and t.off or {}
    t.tecla = type(t.tecla) == 'table' and t.tecla or {}
    t.item = type(t.item) == 'table' and t.item or {}
    return t
end
function prefs() return lerPrefs() end
function salvarPrefs(t)
    if type(t) ~= 'table' then return end
    local ok, txt = pcall(json.encode, t)
    if ok then g_settings.set(chavePref(), txt) end
end

local function preparar(barraId, lista)
    local p = lerPrefs()
    local r = {}
    for _, def in ipairs(lista) do
        local k = barraId .. '|' .. (def.nome or '?')
        if not p.off[k] then
            local d = {}
            for a, v in pairs(def) do d[a] = v end
            if type(p.tecla[k]) == 'string' then d.tecla = p.tecla[k] end
            if tonumber(p.item[k]) then d.item = tonumber(p.item[k]) end
            r[#r + 1] = d
        end
    end
    return r
end

-- lista completa para a aba Icones (inclui os desligados)
function listarIcones()
    local p = lerPrefs()
    local r = {}
    for _, par in ipairs({{'caca', ICONES_CACA or {}}, {'war', ICONES_WAR or {}}}) do
        for _, def in ipairs(par[1] and par[2]) do
            local k = par[1] .. '|' .. (def.nome or '?')
            r[#r + 1] = {barra = par[1], chave = k, def = def, ativo = not p.off[k],
                tecla = type(p.tecla[k]) == 'string' and p.tecla[k] or (def.tecla or ''),
                item = tonumber(p.item[k]) or tonumber(def.item),
                padraoTecla = def.tecla or '', padraoItem = tonumber(def.item)}
        end
    end
    return r
end

function teclasDasBarras() return CFG.teclaMostrarCaca or '', CFG.teclaMostrarWar or '' end
function recriar() if g_game.isOnline() then criarTudo() end end
function barraVisivel(id) local b = barras[id] return b ~= nil and b.janela:isVisible() end
function mostrarBarra(id, v) local b = barras[id] if b and b.janela:isVisible() ~= (v and true or false) then alternar(id) end end

criarTudo = function()
    destruir()
    amigo = g_settings.getString('brtIconesAmigo', CFG.amigo or '')
    lider = g_settings.getString('brtIconesLider', '')
    local mp = mapa()
    criarBarra('caca', 'CAÇA', preparar('caca', ICONES_CACA or {}),
        function() return mp:getX() + 6 end, function() return mp:getY() + 40 end, CFG.teclaMostrarCaca)
    criarBarra('war', 'WAR', preparar('war', ICONES_WAR or {}),
        function() return mp:getX() + mp:getWidth() - (6 + (tonumber(CFG.colunas) or 3) * (CW + ESP) + 6) end,
        function() return mp:getY() + 40 end, CFG.teclaMostrarWar)
    salvarAmigo(amigo)

    local usadas = {}
    for _, b in pairs(barras) do
        for _, bt in ipairs(b.botoes) do
            local tecla = bt.def.tecla
            if tecla and tecla ~= '' then
                if usadas[tecla] then
                    g_logger.warning('[brt_icones] tecla repetida ignorada: ' .. tecla .. ' (' .. (bt.def.nome or '?') .. ')')
                else
                    usadas[tecla] = true
                    local botao, def = bt, bt.def
                    ligarTecla(tecla, function()
                        if botao:isDestroyed() then return end
                        if type(def.auto) == 'table' then alternarAuto(botao.barraId, botao) return end
                        piscar(botao)
                        executar(def, false)
                    end)
                end
            end
        end
    end
    ligarTecla(CFG.teclaMostrarCaca, function() alternar('caca') end)
    ligarTecla(CFG.teclaMostrarWar, function() alternar('war') end)

    carregarLigados()
    montarFilaAuto()
    for _, b in pairs(barras) do for _, bt in ipairs(b.botoes) do pintarModo(bt) end end
    eventoContagem = cycleEvent(atualizarContagem, 1000)
    local m = motor()
    if m then
        -- um tique so: o motor do Assistente chama os automaticos dos icones depois da cura dele
        m.registrar('icones', 20, tickAuto)
        local ultimoModos = 0
        m.registrar('icones_modos', 25, function(p, pausado)
            local t = g_clock.millis()
            if t - ultimoModos >= 250 then ultimoModos = t tickModos(p, pausado) end
        end)
    else
        eventoModos = cycleEvent(tickModos, 250)
        eventoAuto = cycleEvent(tickAuto, 200)
    end
    atualizarContagem()
end

local function aoRedimensionar()
    for _, b in pairs(barras) do limitarNaTela(b) end
end

function init()
    connect(g_game, {onGameStart = criarTudo, onGameEnd = destruir, onTextMessage = aoRecusa, onTalk = aoFalaRecusa})
    local root = modules.game_interface.getRootPanel()
    if root then connect(root, {onGeometryChange = aoRedimensionar}) end
    if g_game.isOnline() then criarTudo() end
end

function terminate()
    disconnect(g_game, {onGameStart = criarTudo, onGameEnd = destruir, onTextMessage = aoRecusa, onTalk = aoFalaRecusa})
    local root = modules.game_interface and modules.game_interface.getRootPanel()
    if root then disconnect(root, {onGeometryChange = aoRedimensionar}) end
    destruir()
end
