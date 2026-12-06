-- BRTibia Assistente - Cavebot nativo
-- Executa o cavebot riscado no mapa (editor "Cavebot no mapa"): o editor grava a lista de acoes em
-- /brt_cavebot/<nome>.acoes.json e aqui ela e executada passo a passo, no motor unico.
-- Espera enquanto os Alvos estao ocupados (atacando ou pegando loot), volta ao refil quando falta
-- supply ou cap, e mostra no mapa do editor onde esta e para onde vai.

CAVE = {}

local acoes = {}          -- {tipo, valor, pos, exato}
local labels = {}
local indice = 1
local estado = {}         -- dados do passo atual (tentativas, tempo...)
local projetoAtual
local painel, statusLabel
local ultimoStatus = ''

local LOOT_BOOK = 37053

local function C() return cfg and cfg.cave end

function CAVE.padrao()
    return {ligado = false, projeto = '', capMin = 100, supplies = {}}
end

local function status(t)
    ultimoStatus = t
    if statusLabel and not statusLabel:isDestroyed() then statusLabel:setText(t) end
end

local function aviso(t)
    if modules.game_textmessage then modules.game_textmessage.displayFailureMessage('[Cavebot] ' .. t) end
end

local function parsePos(s)
    local x, y, z, resto = s:match('^%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*(.*)$')
    if not x then return nil end
    return {x = tonumber(x), y = tonumber(y), z = tonumber(z)}, resto
end

---------------------------------------------------------------- carregar
function CAVE.projetos()
    local r = {}
    if g_resources.directoryExists('/brt_cavebot') then
        for _, f in ipairs(g_resources.listDirectoryFiles('/brt_cavebot', false, false)) do
            local n = f:match('^(.+)%.acoes%.json$')
            if n then r[#r + 1] = n end
        end
    end
    table.sort(r)
    return r
end

function CAVE.carregar(nome)
    acoes, labels, indice, estado = {}, {}, 1, {}
    projetoAtual = nil
    ALVOS.proibidas = {}
    local arq = '/brt_cavebot/' .. (nome or '') .. '.acoes.json'
    if not nome or nome == '' or not g_resources.fileExists(arq) then return false end
    local ok, d = pcall(function() return json.decode(g_resources.readFileContents(arq)) end)
    if not ok or type(d) ~= 'table' or type(d.acoes) ~= 'table' then
        aviso('arquivo do cavebot invalido: ' .. nome)
        return false
    end
    for _, linha in ipairs(d.acoes) do
        if type(linha) == 'string' then
            local tipo, valor = linha:match('^([%w]+):(.*)$')
            if tipo then
                local a = {tipo = tipo, valor = valor}
                if tipo == 'goto' or tipo == 'use' or tipo == 'OpenDoors' then
                    local p, resto = parsePos(valor)
                    a.pos = p
                    a.exato = resto and resto:find('0') ~= nil
                    if tipo == 'use' and not p then a.item = tonumber(valor) end
                elseif tipo == 'usewith' then
                    local id, resto = valor:match('^%s*(%d+)%s*,(.*)$')
                    a.item = tonumber(id)
                    a.pos = resto and parsePos(resto)
                elseif tipo == 'label' then
                    labels[valor] = #acoes + 1
                end
                acoes[#acoes + 1] = a
            end
        end
    end
    -- escada/buraco: o goto antes de uma troca de andar tem que pisar exato no sqm
    local ultimoGoto
    for i, a in ipairs(acoes) do
        if a.tipo == 'goto' and a.pos then
            if ultimoGoto and ultimoGoto.pos.z ~= a.pos.z then ultimoGoto.exato = true end
            ultimoGoto = a
        elseif a.tipo ~= 'label' then
            ultimoGoto = nil
        end
    end
    for _, ar in ipairs(type(d.proibidas) == 'table' and d.proibidas or {}) do
        if tonumber(ar.x1) and tonumber(ar.z) then
            ALVOS.proibidas[#ALVOS.proibidas + 1] = {x1 = math.min(ar.x1, ar.x2), x2 = math.max(ar.x1, ar.x2),
                y1 = math.min(ar.y1, ar.y2), y2 = math.max(ar.y1, ar.y2), z = ar.z}
        end
    end
    projetoAtual = nome
    return #acoes > 0
end

-- comeca do waypoint mais perto do personagem (no mesmo andar)
local function waypointMaisPerto()
    local player = g_game.getLocalPlayer()
    if not player then return 1 end
    local pp = player:getPosition()
    local melhor, md = 1, nil
    for i, a in ipairs(acoes) do
        if a.tipo == 'goto' and a.pos and a.pos.z == pp.z then
            local d = MOTOR.dist(a.pos, pp)
            if not md or d < md then melhor, md = i, d end
        end
    end
    return melhor
end

---------------------------------------------------------------- supplies
local function nomeItem(id)
    for _, l in ipairs(BRT_LOJAS or {}) do if l.nomes and l.nomes[id] then return l.nomes[id] end end
    return 'item ' .. id
end

local function suppliesOk()
    local c = C()
    local player = g_game.getLocalPlayer()
    if not player then return true end
    if player:getFreeCapacity() < (tonumber(c.capMin) or 0) then return false, 'cap baixa' end
    local qtd = MOTOR.contarItens()
    for _, s in ipairs(c.supplies) do
        if (qtd[s.id] or 0) < (tonumber(s.min) or 0) then return false, 'pouco ' .. nomeItem(s.id) end
    end
    return true
end

---------------------------------------------------------------- passos
local function proximo() indice = indice + 1 estado = {} end
local function irPara(i) indice = i estado = {} end

local function vizinhoLivre(pos, pp)
    local melhor, md
    for dx = -1, 1 do
        for dy = -1, 1 do
            if dx ~= 0 or dy ~= 0 then
                local p = {x = pos.x + dx, y = pos.y + dy, z = pos.z}
                local tile = g_map.getTile(p)
                if tile and tile:isWalkable() then
                    local d = MOTOR.dist(p, pp)
                    if not md or d < md then melhor, md = p, d end
                end
            end
        end
    end
    return melhor
end

-- anda ate pos; devolve true quando chegou
local function andar(player, pos, precisao)
    local pp = player:getPosition()
    if pp.z == pos.z and MOTOR.dist(pp, pos) <= precisao then return true end
    local t = MOTOR.agora()
    estado.inicio = estado.inicio or t
    if pp.z ~= pos.z then return false end
    if player:isWalking() then
        estado.ultimoMov = t
        return false
    end
    if not estado.ultimoPedido or t - estado.ultimoPedido > 900 then
        estado.ultimoPedido = t
        estado.pedidos = (estado.pedidos or 0) + 1
        local alvo = pos
        local tile = g_map.getTile(pos)
        if precisao >= 1 and tile and not tile:isWalkable() then alvo = vizinhoLivre(pos, pp) or pos end
        player:autoWalk(alvo)
    end
    return false
end

local function usarNoChao(item, pos)
    local tile = g_map.getTile(pos)
    if not tile then return false end
    local coisa = tile:getTopUseThing() or tile:getGround()
    if not coisa then return false end
    if item then g_game.useWith(item, coisa) else g_game.use(coisa) end
    return true
end

-- compra no NPC (potions/runas/municao que ele vende), ate o maximo de cada supply
local npcTrade, dinheiro
local function aoAbrirTrade(itens) npcTrade = itens end
local function aoGoods(money) dinheiro = tonumber(money) end

local function passoComprar(player, a)
    local c = C()
    local t = MOTOR.agora()
    estado.inicio = estado.inicio or t
    if t - estado.inicio > 25000 then
        pcall(g_game.closeNpcTrade)
        aviso('nao consegui comprar no ' .. a.valor)
        return proximo()
    end
    if not estado.falou then
        estado.falou, npcTrade = t, nil
        g_game.talk('hi')
        return
    end
    if not estado.pediuTrade and t - estado.falou > 1200 then
        estado.pediuTrade = t
        g_game.talkChannel(MessageModes.NpcTo, 0, 'trade')
        return
    end
    if not npcTrade then
        if estado.pediuTrade and t - estado.pediuTrade > 3000 and not estado.repetiu then
            estado.repetiu = true
            g_game.talk('trade')
        end
        return
    end
    if t - (estado.ultimaCompra or 0) < 500 then return end
    local qtd = MOTOR.contarItens()
    for _, s in ipairs(c.supplies) do
        local falta = (tonumber(s.max) or 0) - (qtd[s.id] or 0) - (estado.comprado and estado.comprado[s.id] or 0)
        local itemNpc, preco
        for _, it in ipairs(npcTrade) do
            local item = it[1]
            if item and item:getId() == s.id and (tonumber(it[4]) or 0) > 0 then itemNpc, preco = item, tonumber(it[4]) break end
        end
        if falta > 0 and itemNpc then
            local n = math.min(falta, 100)
            -- so compra o que o gold paga (o servidor recusaria tudo)
            if dinheiro and preco then
                local gasto = 0
                for id, q in pairs(estado.gastoPor or {}) do gasto = gasto + q end
                n = math.min(n, math.floor((dinheiro - gasto) / preco))
            end
            if n <= 0 then
                aviso('sem gold para comprar ' .. nomeItem(s.id) .. '.')
                estado.comprado = estado.comprado or {}
                estado.comprado[s.id] = (estado.comprado[s.id] or 0) + falta
                return
            end
            estado.gastoPor = estado.gastoPor or {}
            estado.gastoPor[s.id] = (estado.gastoPor[s.id] or 0) + n * (preco or 0)
            estado.comprado = estado.comprado or {}
            estado.comprado[s.id] = (estado.comprado[s.id] or 0) + n
            estado.ultimaCompra = t
            g_game.buyItem(itemNpc, n, false, false)
            return
        end
    end
    pcall(g_game.closeNpcTrade)
    g_game.talk('bye')
    proximo()
end

local function executar(player)
    local a = acoes[indice]
    if not a then irPara(1) return end
    local t = MOTOR.agora()
    local pp = player:getPosition()
    if a.tipo == 'label' then return proximo() end
    if a.tipo == 'gotolabel' then
        local i = labels[a.valor]
        if not i then aviso('label nao existe: ' .. a.valor) return proximo() end
        return irPara(i)
    end
    if a.tipo == 'delay' then
        estado.inicio = estado.inicio or t
        if t - estado.inicio >= (tonumber(a.valor) or 1000) then proximo() end
        return
    end
    if a.tipo == 'say' then g_game.talk(a.valor) return proximo() end
    if a.tipo == 'supplyCheck' then
        local ok, motivo = suppliesOk()
        if ok then
            local i = labels[a.valor]
            if i then return irPara(i) end
            return proximo()
        end
        status('Indo ao refil (' .. tostring(motivo) .. ')')
        return proximo()
    end
    if a.tipo == 'BuySupplies' then return passoComprar(player, a) end
    if a.tipo == 'use' and a.item then
        g_game.useInventoryItem(a.item)
        return proximo()
    end
    if a.tipo == 'esperar' then   -- esperar respawn (continua atacando o que aparecer)
        estado.inicio = estado.inicio or t
        if t - estado.inicio >= (tonumber(a.valor) or 20) * 1000 then proximo() end
        return
    end
    if a.tipo == 'lure' then      -- puxar: espera juntar N monstros perto (ou 20 s)
        estado.inicio = estado.inicio or t
        local n = 0
        for _, cr in ipairs(g_map.getSpectatorsInRange(pp, false, 3, 3)) do if cr:isMonster() then n = n + 1 end end
        if n >= (tonumber(a.valor) or 3) or t - estado.inicio > 20000 then proximo() end
        return
    end
    if a.tipo == 'magia' then g_game.talk(a.valor) return proximo() end
    if not a.pos then return proximo() end

    -- acoes com posicao
    if a.pos.z ~= pp.z then
        -- trocou de andar (escada) ou se perdeu: procura o proximo passo no andar atual
        estado.perdido = estado.perdido or t
        if t - estado.perdido > 2500 then
            for k = 1, 12 do
                local b = acoes[indice + k]
                if b and b.pos and b.pos.z == pp.z then return irPara(indice + k) end
            end
            local i = waypointMaisPerto()
            if acoes[i] and acoes[i].pos and acoes[i].pos.z == pp.z then
                status('Retomando do waypoint mais perto')
                return irPara(i)
            end
            if t - estado.perdido > 15000 then
                aviso('perdido (andar ' .. pp.z .. '). Cavebot desligado.')
                CAVE.ligar(false)
            end
        end
        return
    end
    if a.tipo == 'goto' then
        local chegou = andar(player, a.pos, a.exato and 0 or 1)
        if chegou then return proximo() end
        if estado.inicio and t - estado.inicio > 20000 then
            status('Nao consegui chegar em ' .. a.valor .. ': pulando')
            return proximo()
        end
        return
    end
    -- use / usewith / porta: chega do lado e usa
    if MOTOR.dist(pp, a.pos) > 1 then
        andar(player, a.pos, 1)
        if estado.inicio and t - estado.inicio > 20000 then return proximo() end
        return
    end
    if estado.usou and t - estado.usou < 1200 then return end
    estado.tentativas = (estado.tentativas or 0) + 1
    if estado.tentativas > 4 then return proximo() end
    estado.usou = t
    if a.tipo == 'usewith' then
        local item = g_game.findPlayerItem(a.item, -1)
        if not item then aviso('sem o item ' .. tostring(a.item) .. ' nas bags') return proximo() end
        usarNoChao(item, a.pos)
        if a.item ~= 3180 then return end   -- corda/pa: espera trocar de andar (o passo seguinte trata)
        return proximo()
    end
    if a.tipo == 'OpenDoors' then
        local tile = g_map.getTile(a.pos)
        if tile and not tile:isWalkable() then usarNoChao(nil, a.pos) return end
        return proximo()
    end
    usarNoChao(nil, a.pos)   -- escada de mao, bueiro, alavanca
end

local function tick(player, pausado)
    local c = C()
    if not c or not c.ligado or pausado or player:getHealth() <= 0 then return end
    if #acoes == 0 then
        if not CAVE.carregar(c.projeto) then
            aviso('escolha um cavebot salvo no editor do mapa.')
            CAVE.ligar(false)
            return
        end
        irPara(waypointMaisPerto())
    end
    if ALVOS.ocupado() then
        estado.ultimoPedido = nil
        return
    end
    local a = acoes[indice]
    if a then
        local txt = string.format('Passo %d/%d: %s %s', indice, #acoes, a.tipo, a.valor or '')
        if txt ~= ultimoStatus and not ultimoStatus:find('^Indo ao refil') then status(txt) end
    end
    executar(player)
end

---------------------------------------------------------------- estado (para o mapa do editor e o painel)
function CAVE.estado()
    local c = C()
    local a = acoes[indice]
    return {ligado = c and c.ligado, projeto = projetoAtual, indice = indice, total = #acoes,
        destino = a and a.pos, acao = a and a.tipo}
end

function CAVE.ligado() local c = C() return c and c.ligado end

function CAVE.ligar(v)
    local c = C()
    if not c then return end
    if v == nil then v = not c.ligado end
    c.ligado = v and true or false
    salvarCfg()
    if c.ligado then
        if CAVE.carregar(c.projeto) then
            irPara(waypointMaisPerto())
            status('Ligado: ' .. c.projeto)
            if not ALVOS.ligado() then aviso('os Alvos estao desligados: o cavebot vai andar sem atacar (ligue na aba Alvos).') end
            if #c.supplies == 0 then aviso('nenhum supply configurado: o cavebot nao vai ao refil.') end
        else
            c.ligado = false
            aviso('escolha um cavebot salvo (Riscar cavebot no mapa > Salvar).')
        end
    else
        status('Desligado')
        local player = g_game.getLocalPlayer()
        if player then pcall(function() player:stopAutoWalk() end) end
    end
    if CAVE.aoMudar then CAVE.aoMudar() end
    if painel then CAVE.atualizar() end
end

---------------------------------------------------------------- aba Cavebot
local montar

local function linhaSupply(lista, s)
    local l = UIX.linha(lista, 22)
    local it = g_ui.createWidget('UIItem', l)
    it:setSize({width = 20, height = 20})
    it:setVirtual(true)
    it:setItemId(s.id)
    UIX.texto(l, nomeItem(s.id), '#e0e0e0', 190)
    UIX.texto(l, 'ir ao refil com menos de')
    UIX.edit(l, tostring(s.min or 0), 50, function(t) s.min = UIX.numero(t, 0, 0) salvarCfg() end)
    UIX.texto(l, 'comprar ate')
    UIX.edit(l, tostring(s.max or 0), 50, function(t) s.max = UIX.numero(t, 0, 0) salvarCfg() end)
    UIX.botao(l, 'x', function()
        for i, x in ipairs(C().supplies) do if x == s then table.remove(C().supplies, i) break end end
        salvarCfg() montar()
    end, 22)
end

local function menuSupplies()
    local vistos, itens = {}, {}
    for _, l in ipairs(BRT_LOJAS or {}) do
        for id, preco in pairs(l.vende or {}) do
            local nome = l.nomes and l.nomes[id] or tostring(id)
            if not vistos[id] and (l.tipo:find('muni') or nome:find('potion') or nome:find('health') or nome:find('mana')
                or nome:find('spirit') or (SpellRunesData and SpellRunesData[id])) then
                vistos[id] = true
                itens[#itens + 1] = {id = id, nome = nome, preco = preco}
            end
        end
    end
    table.sort(itens, function(a, b) return a.nome < b.nome end)
    local m = {}
    for _, it in ipairs(itens) do
        m[#m + 1] = {string.format('%s (%d gp)', it.nome, it.preco), function()
            table.insert(C().supplies, {id = it.id, min = 20, max = 100})
            salvarCfg() montar()
        end}
    end
    UIX.menu(m)
end

montar = function()
    if not painel then return end
    painel:destroyChildren()
    local c = C()
    if not c then return end
    local col = UIX.coluna(painel)
    col:fill('parent')
    local s1 = UIX.secao(col, 'Cavebot')
    local l1 = UIX.linha(s1, 24)
    UIX.check(l1, 'Cavebot ligado', c.ligado, function(v) CAVE.ligar(v) end, 130)
    UIX.texto(l1, 'Cavebot:')
    local ops = {{'(escolha)', ''}}
    for _, n in ipairs(CAVE.projetos()) do ops[#ops + 1] = {n, n} end
    UIX.combo(l1, ops, c.projeto or '', function(v)
        c.projeto = v salvarCfg()
        if c.ligado then CAVE.ligar(true) else CAVE.carregar(v) end
    end, 200)
    UIX.botao(l1, 'Riscar / editar no mapa', function()
        if modules.brt_cavebot and modules.brt_cavebot.abrir then
            alternarJanela()
            modules.brt_cavebot.abrir('bot', c.projeto)
        end
    end)
    UIX.botao(l1, 'Atualizar lista', function() montar() end)
    statusLabel = UIX.texto(s1, ultimoStatus ~= '' and ultimoStatus or 'Desligado', '#e8c15a')
    if #CAVE.projetos() == 0 then UIX.texto(s1, 'Nenhum cavebot salvo ainda: clique em "Riscar / editar no mapa".', '#ffb060') end

    local s2 = UIX.secao(col, 'Supplies (o cavebot vai ao refil quando algum fica abaixo do minimo)')
    local ls = UIX.lista(s2, 150)
    for _, s in ipairs(c.supplies) do linhaSupply(ls, s) end
    if #c.supplies == 0 then UIX.texto(ls, 'Nenhum supply: o cavebot nunca vai ao refil. Adicione abaixo.', '#ffb060') end
    local l2 = UIX.linha(s2, 22)
    UIX.botao(l2, '+ Adicionar supply', menuSupplies)
    UIX.texto(l2, 'Ir ao refil com cap abaixo de:')
    UIX.edit(l2, tostring(c.capMin or 100), 60, function(t) c.capMin = UIX.numero(t, 100, 0) salvarCfg() end)
    local s3 = UIX.secao(col, 'Como usar', '#ffffff22')
    UIX.texto(s3, 'Como usar: risque a hunt no mapa, gere os waypoints e o refil, salve, escolha aqui e ligue.\n'
        .. 'O cavebot espera os Alvos (ataque e loot) e compra no NPC do refil o que faltar ate o maximo.\n'
        .. 'Areas proibidas e pontos especiais (esperar respawn, puxar) sao marcados no mapa.', '#8a8a8a')
end

function CAVE.criarPainel(cont)
    painel = g_ui.createWidget('BrtPainelBot', cont)
    montar()
    return painel
end

function CAVE.atualizar() montar() end

function CAVE.iniciar()
    disconnect(g_game, {onOpenNpcTrade = aoAbrirTrade, onPlayerGoods = aoGoods})
    if cfg then
        cfg.cave = type(cfg.cave) == 'table' and cfg.cave or CAVE.padrao()
        for k, v in pairs(CAVE.padrao()) do if cfg.cave[k] == nil then cfg.cave[k] = v end end
        cfg.cave.ligado = false   -- nunca liga sozinho ao entrar
    end
    acoes, labels, indice, estado = {}, {}, 1, {}
    MOTOR.registrar('cave', 40, tick)
    connect(g_game, {onOpenNpcTrade = aoAbrirTrade, onPlayerGoods = aoGoods})
end

function CAVE.parar()
    MOTOR.remover('cave')
    disconnect(g_game, {onOpenNpcTrade = aoAbrirTrade, onPlayerGoods = aoGoods})
    painel, statusLabel = nil, nil
end
