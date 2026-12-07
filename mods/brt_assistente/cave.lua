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
-- "extras": passos calculados na hora para levar o personagem ate a rota (escadas, cordas, portas...)
local extras, extraIdx = nil, 1
local geracaoBusca = 0          -- invalida buscas antigas (desligou / recalculou)
local buscando = false
local tentativasAprox = 0       -- buscas seguidas sem conseguir entrar na rota
local pulosSeguidos = 0         -- gotos pulados seguidos (travado)
local projetoAtual
local painel, statusLabel
local ultimoStatus = ''
local emRefil = false           -- indo ao refil (o status mostra o motivo ate voltar a cacar)
local motivoRefil = ''
local temploRota                -- cacas prontas: cidade cujo templo tem rota ate a caca (label BRT_templo)
local recusaViagem              -- {motivo, t}: o NPC do barco recusou (gold, level, PZ)
local tentativasViagem = 0

local LOOT_BOOK = 37053

local function C() return cfg and cfg.cave end

function CAVE.padrao()
    return {ligado = false, projeto = '', capMin = 100, supplies = {}, corda = '3003', pa = '3457'}
end

-- corda e pa: o jogador escolhe os ids (pode por mais de um, separados por virgula)
local CORDA_PADRAO, PA_PADRAO = 3003, 3457
local function ferramenta(idPedido)
    local c = C()
    local lista
    if idPedido == CORDA_PADRAO then lista = c and c.corda
    elseif idPedido == PA_PADRAO then lista = c and c.pa end
    if lista then
        for id in tostring(lista):gmatch('%d+') do
            local it = g_game.findPlayerItem(tonumber(id), -1)
            if it then return it end
        end
    end
    return g_game.findPlayerItem(idPedido, -1)
end
function CAVE.temFerramenta(id) return ferramenta(id) ~= nil end

---------------------------------------------------------------- portas
-- o cavebot sempre tenta abrir; se o servidor recusar (level, quest, chave, VIP) ele avisa e para
local RECUSA_PORTA = {
    {'It is locked', 'trancada (precisa de chave)'}, {'You need a key', 'precisa de chave'},
    {'The key does not match', 'precisa de outra chave'}, {'Only the worthy may pass', 'porta de level/quest'},
    {'sealed against unwanted intruders', 'porta de quest'}, {'You must complete all quests', 'precisa completar quests'},
    {'only Outcenter VIP', 'so para VIP'},
}
local recusaPorta     -- {texto, t}: ultima recusa do servidor
local function ouvirRecusa(texto)
    if type(texto) ~= 'string' then return end
    for _, r in ipairs(RECUSA_PORTA) do
        if texto:find(r[1], 1, true) then recusaPorta = {motivo = r[2], texto = texto, t = MOTOR.agora()} return end
    end
    -- "level" sozinho tambem aparece em outras mensagens (ex.: pocao de outra vocacao): so vale junto de porta/passar
    local m = texto:lower()
    if m:find('level', 1, true) and (m:find('door', 1, true) or m:find('pass', 1, true)) and not m:find('fluid', 1, true) then
        recusaPorta = {motivo = 'porta de level', texto = texto, t = MOTOR.agora()}
    end
    if texto:find('Stay in front of the door', 1, true) then recusaPorta = {lado = true, t = MOTOR.agora()} end
    -- barco (StdModule.travel do servidor)
    if texto:find('enough money', 1, true) then recusaViagem = {motivo = 'sem gold suficiente para o barco', t = MOTOR.agora()}
    elseif texto:find('You must reach level', 1, true) then recusaViagem = {motivo = 'level baixo para essa viagem', t = MOTOR.agora()}
    elseif texto:find('blood stains', 1, true) then recusaViagem = {motivo = 'com PZ (luta recente); espere sair do PZ', t = MOTOR.agora()}
    elseif texto:find('need a premium account in order to travel', 1, true) then recusaViagem = {motivo = 'precisa de premium', t = MOTOR.agora()}
    elseif texto:find('You may not travel there yet', 1, true) then recusaViagem = {motivo = 'viagem bloqueada (quest)', t = MOTOR.agora()} end
end
local function aoMsgPorta(mode, texto) ouvirRecusa(texto) end
local function aoFalaPorta(nome, nivel, modo, texto) ouvirRecusa(texto) end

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
-- uma linha do arquivo de acoes ('goto:x,y,z', 'travel:palavra|x,y,z|NPC|gp', ...) -> passo
local function lerAcao(linha)
    if type(linha) ~= 'string' then return nil end
    local tipo, valor = linha:match('^([%w]+):(.*)$')
    if not tipo then return nil end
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
    elseif tipo == 'travel' then
        -- barco: sem a.pos (o destino fica em outro lugar; o passo cuida de chegar la)
        local kw, x, y, z, npc, gp = valor:match('^([^|]+)|(%d+),(%d+),(%d+)|?([^|]*)|?(%d*)')
        a.kw, a.npc, a.gp = kw, npc ~= '' and npc or nil, tonumber(gp) or 0
        a.dest = x and {x = tonumber(x), y = tonumber(y), z = tonumber(z)} or nil
    end
    return a
end

-- escada/buraco: o goto antes de uma troca de andar tem que pisar exato no sqm
local function marcarExatos(lista)
    local ultimoGoto
    for _, a in ipairs(lista) do
        if a.tipo == 'goto' and a.pos then
            if ultimoGoto and ultimoGoto.pos.z ~= a.pos.z then ultimoGoto.exato = true end
            ultimoGoto = a
        elseif a.tipo ~= 'label' then
            ultimoGoto = nil
        end
    end
end

-- dados de viagem entre templos (gerados do mapa e dos NPCs de barco do servidor)
local function viagens()
    local CB = modules.brt_cavebot
    if CB and CB.viagens then
        local ok, v, t = pcall(CB.viagens)
        if ok then return v, t end
    end
    return nil, nil
end

-- templo em que o personagem esta (ate 15 sqm do sqm do templo, mesmo andar)
function CAVE.temploPerto(pp)
    local _, templos = viagens()
    if not pp or not templos then return nil end
    for _, t in ipairs(templos) do
        if t[4] == pp.z and math.max(math.abs(t[2] - pp.x), math.abs(t[3] - pp.y)) <= 15 then return t[1] end
    end
    return nil
end

-- viagem pronta do templo A ate o templo B (ou nil)
function CAVE.viagem(A, B)
    local v = viagens()
    return v and A and B and v[A] and v[A][B] or nil
end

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
    extras, buscando, geracaoBusca = nil, false, geracaoBusca + 1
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
        local a = lerAcao(linha)
        if a then
            if a.tipo == 'label' then labels[a.valor] = #acoes + 1 end
            acoes[#acoes + 1] = a
        end
    end
    marcarExatos(acoes)
    temploRota = type(d.templo) == 'string' and d.templo ~= '' and d.templo or nil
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
local function waypointMaisPerto(lim)
    lim = lim or labels.BRT_templo
    local player = g_game.getLocalPlayer()
    if not player then return 1 end
    local pp = player:getPosition()
    if not pp then return 1 end
    local melhor, md = 1, nil
    for i, a in ipairs(acoes) do
        if lim and i >= lim then break end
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

local function atual()
    if extras then return extras[extraIdx] end
    return acoes[indice]
end
local function proximo()
    estado = {}
    if extras then
        extraIdx = extraIdx + 1
        if extraIdx > #extras then extras = nil status('Cheguei na rota: retomando o cavebot') end
        return
    end
    indice = indice + 1
end
local function irPara(i) extras = nil indice = i estado = {} end
local function cancelarAprox()
    extras, buscando, geracaoBusca = nil, false, geracaoBusca + 1
    local CAM = modules.brt_cavebot and modules.brt_cavebot.CAMINHO
    if CAM and CAM.cancelar then pcall(CAM.cancelar, 'cave') end
end

-- waypoint mais perto contando outros andares (cada andar "vale" 25 sqm)
local function waypointGlobal(lim)
    lim = lim or labels.BRT_templo
    local player = g_game.getLocalPlayer()
    if not player then return 1 end
    local pp = player:getPosition()
    if not pp then return 1 end
    local melhor, md = 1, nil
    for i, a in ipairs(acoes) do
        if lim and i >= lim then break end
        if a.tipo == 'goto' and a.pos then
            local d = MOTOR.dist(a.pos, pp) + math.abs(a.pos.z - pp.z) * 25
            if not md or d < md then melhor, md = i, d end
        end
    end
    return melhor
end

local function copiaPos(p) return {x = p.x, y = p.y, z = p.z} end

-- transforma o caminho do editor (CAMINHO.buscar) em passos do cavebot
local function passosDoCaminho(res)
    local r = {}
    local function ir(p, exato) r[#r + 1] = {tipo = 'goto', pos = copiaPos(p), exato = exato, valor = string.format('%d,%d,%d', p.x, p.y, p.z)} end
    for _, t in ipairs(res.trechos or {}) do
        if t.tipo == 'andar' then
            local n = #t.sqm
            for i, q in ipairs(t.sqm) do
                if i % 8 == 0 or i == n then ir(q, i == n) end
            end
        elseif t.p then
            local p = t.p
            if p.t == 'L' or p.t == 'G' then
                ir(t.de)
                r[#r + 1] = {tipo = 'use', pos = copiaPos(p)}
            elseif p.t == 'R' then
                ir(t.de)
                r[#r + 1] = {tipo = 'usewith', item = CORDA_PADRAO, pos = copiaPos(p)}
            elseif p.t == 'P' then
                ir(t.de)
                r[#r + 1] = {tipo = 'OpenDoors', pos = copiaPos(p)}
                if t.chega then ir(t.chega, true) end
            else
                ir(p, true)   -- escada, buraco, rampa, teleporte: pisa em cima
            end
        end
    end
    -- antes de trocar de andar o goto tem que ser exato
    for i = 1, #r - 1 do
        if r[i].tipo == 'goto' and r[i + 1].tipo == 'goto' and r[i + 1].pos.z ~= r[i].pos.z then r[i].exato = true end
    end
    return r
end

-- outros waypoints para tentar quando nao acha caminho ate o primeiro (os mais perto, espalhados pela rota)
local function alternativos(principal, pp)
    local cands = {}
    for i, a in ipairs(acoes) do
        if a.tipo == 'goto' and a.pos and i ~= principal then
            cands[#cands + 1] = {i = i, c = MOTOR.dist(a.pos, pp) + math.abs(a.pos.z - pp.z) * 25}
        end
    end
    table.sort(cands, function(x, y) return x.c < y.c end)
    local r, usados = {}, {acoes[principal] and acoes[principal].pos}
    for _, c in ipairs(cands) do
        local p = acoes[c.i].pos
        local longe = true
        for _, u in ipairs(usados) do if u and u.z == p.z and MOTOR.dist(u, p) < 15 then longe = false break end end
        if longe then
            r[#r + 1] = c.i
            usados[#usados + 1] = p
            if #r >= 3 then break end
        end
    end
    return r
end

-- calcula o caminho (com escadas/cordas/portas/teleportes) ate o passo "alvoIdx" da rota
-- (se nao achar, tenta outros pontos da rota antes de desistir)
local function aproximar(alvoIdx)
    local CAM = modules.brt_cavebot and modules.brt_cavebot.CAMINHO
    local player = g_game.getLocalPlayer()
    if not CAM or not CAM.buscar or not acoes[alvoIdx] or not acoes[alvoIdx].pos or not player then return false end
    tentativasAprox = tentativasAprox + 1
    if tentativasAprox > 4 then
        aviso('nao consegui chegar na rota da hunt. Leve o personagem para perto dela e ligue de novo.')
        CAVE.ligar(false)
        return true
    end
    local pp = player:getPosition()
    if not pp then return false end
    cancelarAprox()
    buscando = MOTOR.agora()
    indice, estado = alvoIdx, {}
    local minha = geracaoBusca
    local semCorda = not ferramenta(CORDA_PADRAO)
    local fila = {alvoIdx}
    for _, i in ipairs(alternativos(alvoIdx, pp)) do fila[#fila + 1] = i end
    local primeiro = acoes[alvoIdx].pos
    local function tentar(k)
        local idx = fila[k]
        local alvo = acoes[idx]
        status(string.format('Calculando caminho ate a rota%s...', k > 1 and (' (tentativa ' .. k .. ')') or ''))
        buscando = MOTOR.agora()
        CAM.buscar(copiaPos(pp), {copiaPos(alvo.pos)}, function(res, porque)
            if minha ~= geracaoBusca then return end
            local c = C()
            if not c or not c.ligado then buscando = false return end
            if not res then
                if fila[k + 1] then return tentar(k + 1) end
                buscando = false
                aviso(string.format('nao achei caminho andando ate a rota (%d sqm, andar %d -> %d; pode precisar de barco). '
                    .. '%s%s', MOTOR.dist(pp, primeiro), pp.z, primeiro.z,
                    temploRota and labels.BRT_templo and ('Va para um templo (de preferencia o de ' .. temploRota .. ') e ligue de novo: de la ele sabe o caminho, ate de barco.')
                        or string.format('Va para perto de %d, %d, %d e ligue de novo.', primeiro.x, primeiro.y, primeiro.z),
                    semCorda and ' (Sem corda na mochila: caminhos que precisam de corda ficaram de fora.)' or ''))
                CAVE.ligar(false)
                return
            end
            buscando = false
            local r = passosDoCaminho(res)
            indice = idx
            if #r == 0 then return end
            extras, extraIdx, estado = r, 1, {}
            status(string.format('Indo ate a rota (%d passos)', #r))
        end, {maxExpandir = 150, dono = 'cave', evitar = semCorda and {R = true} or nil})
    end
    tentar(1)
    return true
end

-- cacas prontas: no templo da cidade da caca sai pela rota do templo (compra e segue para a caca);
-- no templo de outra cidade, faz antes a viagem pronta (a pe e de barco) ate o templo certo
local function vendaDe(A)
    local CB = modules.brt_cavebot
    if not A or not CB or not CB.vendas then return nil end
    local ok, v = pcall(CB.vendas)
    return ok and v and v[A] or nil
end

-- do templo: (vende o loot no NPC da cidade) -> (viaja ate o templo da caca) -> NPC do refil -> caca
local function partirDoTemplo(pp)
    local li = labels.BRT_templo
    if not li or not temploRota then return false end
    local A = CAVE.temploPerto(pp)
    if not A then return false end
    local r = A ~= temploRota and CAVE.viagem(A, temploRota) or nil
    if A ~= temploRota and not r then return false end
    local lista = {}
    local function add(linhas)
        for _, linha in ipairs(linhas or {}) do
            local a = lerAcao(linha)
            if a and a.tipo ~= 'label' and a.tipo ~= 'gotolabel' then lista[#lista + 1] = a end
        end
    end
    local c = C()
    local v = vendaDe(A)
    local vende = v and c.vender ~= false and CAVE.temLootParaVender()
    if vende then
        add(v.ida)
        lista[#lista + 1] = {tipo = 'SellLoot', valor = v.npc}
        add(v.volta)
    end
    if r then add(r.acoes) end
    marcarExatos(lista)
    irPara(li)
    if #lista > 0 then extras, extraIdx = lista, 1 end
    local txt
    if r then
        txt = string.format('Viagem: templo de %s -> templo de %s%s', A, temploRota,
            (r.barcos or 0) > 0 and string.format(' (%d barco(s), %d gp)', r.barcos, r.gp or 0) or ' (a pe)')
    else
        txt = 'Saindo do templo de ' .. A .. ' (compra os supplies e vai para a caca)'
    end
    if vende then txt = 'Vendendo o loot no ' .. v.npc .. ', depois: ' .. txt end
    status(txt)
    msg(txt)
    return true
end

-- comeca do waypoint mais perto; se ele nao for alcancavel andando, calcula o caminho completo
local function comecar()
    tentativasAprox, pulosSeguidos, tentativasViagem = 0, 0, 0
    cancelarAprox()
    local player = g_game.getLocalPlayer()
    local pp = player and g_game.isOnline() and player:getPosition()
    if not pp then return irPara(1) end
    -- no templo sempre sai pela rota do templo (vende o loot, compra no NPC e so depois vai para a caca),
    -- mesmo que algum ponto da caca ou da volta do refil esteja perto do templo
    if partirDoTemplo(pp) then return end
    -- com supplies em dia comeca pela parte da caca (antes do label de refil), senao pode ser qualquer ponto
    local lim = labels.BRT_refil
    if lim and next(g_game.getContainers()) ~= nil and not suppliesOk() then lim = nil end
    -- mas se o personagem esta bem mais perto da parte do refil (ex.: na cidade, perto do NPC), entra por ela
    if lim then
        local function custo(k)
            local b = acoes[k]
            if not b or not b.pos then return math.huge end
            return MOTOR.dist(b.pos, pp) + math.abs(b.pos.z - pp.z) * 25
        end
        if custo(waypointGlobal()) + 40 < custo(waypointGlobal(lim)) then lim = nil end
    end
    local i = waypointMaisPerto(lim)
    local a = acoes[i]
    if a and a.pos and a.pos.z == pp.z then
        local d = MOTOR.dist(a.pos, pp)
        if d <= 1 then return irPara(i) end
        if d <= 12 then
            local ok, dirs, res = pcall(g_map.findPath, pp, a.pos, 200, 16)
            if ok and type(dirs) == 'table' and #dirs > 0 then return irPara(i) end
        end
    end
    if partirDoTemplo(pp) then return end
    if not aproximar(waypointGlobal(lim)) then irPara(i) end
end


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
        MOTOR.andar(player, alvo)
    end
    return false
end

local function portaFechada(pos)
    local tile = g_map.getTile(pos)
    return tile ~= nil and not tile:isWalkable(true)   -- true: monstro parado na porta aberta nao conta
end

local usarNoChao

-- devolve: 'aberta', 'esperando' ou 'bloqueada'
local function tentarPorta(player, pos)
    local t = MOTOR.agora()
    local e = estado.porta
    if not e or e.x ~= pos.x or e.y ~= pos.y or e.z ~= pos.z then
        e = {x = pos.x, y = pos.y, z = pos.z, tentativas = 0, inicio = t}
        estado.porta = e
    end
    if not portaFechada(pos) then return 'aberta' end
    if recusaPorta and recusaPorta.motivo and t - recusaPorta.t < 2500 and e.usou then
        e.motivo = recusaPorta.motivo
        return 'bloqueada'
    end
    local pp = player:getPosition()
    if MOTOR.dist(pp, pos) > 1 or (recusaPorta and recusaPorta.lado and t - recusaPorta.t < 2500) then
        -- chega do lado (de frente para a porta)
        recusaPorta = nil
        local melhor, md
        for _, v in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
            local q = {x = pos.x + v[1], y = pos.y + v[2], z = pos.z}
            local tile = g_map.getTile(q)
            if tile and tile:isWalkable() and not (q.x == pp.x and q.y == pp.y and e.mudouLado) then
                local d = MOTOR.dist(q, pp)
                if not md or d < md then melhor, md = q, d end
            end
        end
        if melhor and (melhor.x ~= pp.x or melhor.y ~= pp.y) then
            e.mudouLado = true
            if not player:isWalking() and t - (e.ultimoPasso or 0) > 900 then e.ultimoPasso = t player:autoWalk(melhor) end
            if t - e.inicio > 15000 then e.motivo = 'nao consegui chegar na porta' return 'bloqueada' end
            return 'esperando'
        end
    end
    if e.usou and t - e.usou < 1200 then return 'esperando' end
    if e.tentativas >= 3 then
        e.motivo = 'a porta nao abriu'
        return 'bloqueada'
    end
    e.tentativas = e.tentativas + 1
    e.usou = t
    usarNoChao(nil, pos)
    return 'esperando'
end

local function portaBloqueada(pos, motivo)
    local txt = string.format('porta em %d, %d, %d: %s. Cavebot parado (escolha outra hunt ou abra a porta e ligue de novo).',
        pos.x, pos.y, pos.z, motivo or 'nao abriu')
    aviso(txt)
    status('Parado: ' .. txt)
    CAVE.ligar(false)
end

-- travou andando: tem porta fechada aqui perto? (passagens do mapa do editor)
local function portaPerto(pp)
    local cam = modules.brt_cavebot and modules.brt_cavebot.CAMINHO
    if not cam or not cam.passagemEm then return nil end
    pcall(cam.carregar)
    for dx = -2, 2 do
        for dy = -2, 2 do
            local q = {x = pp.x + dx, y = pp.y + dy, z = pp.z}
            local pas = cam.passagemEm(q)
            if pas and pas.t == 'P' and portaFechada(q) then return q end
        end
    end
    return nil
end

usarNoChao = function(item, pos)
    local tile = g_map.getTile(pos)
    if not tile then return false end
    local coisa = tile:getTopUseThing() or tile:getGround()
    if not coisa then return false end
    if item then g_game.useWith(item, coisa) else g_game.use(coisa) end
    return true
end

-- compra no NPC (potions/runas/municao que ele vende), ate o maximo de cada supply
local npcTrade, dinheiro, goods
local function aoAbrirTrade(itens) npcTrade = itens end
local function aoGoods(money, itens)
    dinheiro = tonumber(money)
    goods = {}
    for _, e in ipairs(itens or {}) do
        local it = e[1]
        if it then goods[it:getId()] = (goods[it:getId()] or 0) + (tonumber(e[2]) or 0) end
    end
end

-- loot que o Assistente pegou (ids) ou que o Autoloot do servidor pegou (nomes): so isso e vendido
local function lootVendavel(id, nome)
    local A = cfg and cfg.alvos
    if not A then return false end
    if A.lootIds and A.lootIds[tostring(id)] then return true end
    if A.lootNomes and nome and A.lootNomes[nome:lower()] then return true end
    return false
end
local function naoVender(id)
    local c = C()
    for _, s in ipairs(c.supplies or {}) do if tonumber(s.id) == id then return true end end
    for x in tostring(c.corda or ''):gmatch('%d+') do if tonumber(x) == id then return true end end
    for x in tostring(c.pa or ''):gmatch('%d+') do if tonumber(x) == id then return true end end
    for x in tostring(c.naoVender or ''):gmatch('%d+') do if tonumber(x) == id then return true end end
    return false
end
function CAVE.temLootParaVender()
    local A = cfg and cfg.alvos
    if not A then return false end
    if A.lootNomes and next(A.lootNomes) then return true end   -- Autoloot: o cliente nao sabe o nome do item, so o NPC
    local qtd = MOTOR.contarItens()
    for id, n in pairs(qtd) do
        if n > 0 and A.lootIds and A.lootIds[tostring(id)] and not naoVender(id) then return true end
    end
    return false
end

-- vende no NPC (hi, trade) o loot que ele compra; nunca equipamento vestido, supplies, corda, pa
local function passoVender(player, a)
    local t = MOTOR.agora()
    estado.inicio = estado.inicio or t
    if t - estado.inicio > 30000 then
        pcall(g_game.closeNpcTrade)
        aviso('nao consegui vender no ' .. tostring(a.valor) .. ' (continua a caca)')
        return proximo()
    end
    if not estado.falou then
        -- chega perto do NPC (conversa ate 3 sqm)
        local npc
        for _, cr in ipairs(g_map.getSpectators(player:getPosition(), false)) do
            if cr:isNpc() and cr:getName():lower() == tostring(a.valor):lower() then npc = cr break end
        end
        if npc and MOTOR.dist(player:getPosition(), npc:getPosition()) > 3 then
            if not player:isWalking() and t - (estado.andou or 0) > 1000 then
                estado.andou = t
                MOTOR.andar(player, npc:getPosition())
            end
            if t - estado.inicio < 12000 then return end
        end
        estado.falou, npcTrade, goods = t, nil, nil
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
    if t - (estado.ultimaVenda or 0) < 600 then return end
    estado.vendido = estado.vendido or {}
    for _, it in ipairs(npcTrade) do
        local item, nome, preco = it[1], it[2], tonumber(it[5]) or 0
        if item and preco > 0 then
            local id = item:getId()
            local tem = (goods and goods[id]) or 0
            if tem > 0 and not estado.vendido[id] and lootVendavel(id, nome) and not naoVender(id) then
                estado.vendido[id] = true
                estado.ultimaVenda = t
                estado.total = (estado.total or 0) + math.min(tem, 100) * preco
                g_game.sellItem(item, math.min(tem, 100), true)
                return
            end
        end
    end
    pcall(g_game.closeNpcTrade)
    g_game.talk('bye')
    if (estado.total or 0) > 0 then status(string.format('Loot vendido (~%d gp)', estado.total)) end
    proximo()
end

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

-- barco: fala hi, o destino e yes; espera chegar no porto. Recusa do NPC (gold, level, PZ) para o cavebot.
local function passoViajar(player, a)
    local pp = player:getPosition()
    local t = MOTOR.agora()
    if not a.kw or not a.dest then aviso('passo de viagem invalido: ' .. tostring(a.valor)) return proximo() end
    if pp.z == a.dest.z and MOTOR.dist(pp, a.dest) <= 8 then
        tentativasViagem = 0
        status('Cheguei de barco em ' .. a.kw)
        return proximo()
    end
    if not estado.falou then
        -- o NPC precisa estar a ate 3 sqm (alcance da conversa); NPC anda, entao chega perto dele
        estado.inicio = estado.inicio or t
        local npc
        if a.npc then
            for _, cr in ipairs(g_map.getSpectators(pp, false)) do
                if cr:isNpc() and cr:getName():lower() == a.npc:lower() and cr:getPosition().z == pp.z then npc = cr break end
            end
        end
        if a.npc and not npc then
            if t - estado.inicio > 6000 then
                aviso(string.format('o NPC %s nao esta aqui (viagem para %s). Cavebot desligado.', a.npc, a.kw))
                CAVE.ligar(false)
            else
                status('Barco: procurando o NPC ' .. a.npc .. '...')
            end
            return
        end
        if npc and MOTOR.dist(pp, npc:getPosition()) > 3 then
            if t - estado.inicio > 12000 then
                aviso(string.format('nao consegui chegar perto do NPC %s. Cavebot desligado.', a.npc))
                CAVE.ligar(false)
                return
            end
            if not player:isWalking() and t - (estado.andou or 0) > 1000 then
                estado.andou = t
                local q = vizinhoLivre(npc:getPosition(), pp)
                if q then player:autoWalk(q) end
            end
            return
        end
        recusaViagem = nil
        estado.falou = t
        status(string.format('Barco: falando com %s (%s, %d gp)', a.npc or 'o NPC', a.kw, a.gp or 0))
        g_game.talk('hi')
        return
    end
    if recusaViagem and recusaViagem.t >= estado.falou then
        aviso(string.format('nao consegui viajar para %s com %s: %s.', a.kw, a.npc or 'o NPC', recusaViagem.motivo))
        recusaViagem, tentativasViagem = nil, 0
        CAVE.ligar(false)
        return
    end
    if not estado.destino then
        if t - estado.falou > 1500 then estado.destino = t g_game.talkChannel(MessageModes.NpcTo, 0, a.kw) end
        return
    end
    if not estado.sim then
        if t - estado.destino > 1500 then estado.sim = t g_game.talkChannel(MessageModes.NpcTo, 0, 'yes') end
        return
    end
    if t - estado.sim > 6000 then
        tentativasViagem = tentativasViagem + 1
        if tentativasViagem >= 2 then
            tentativasViagem = 0
            aviso(string.format('nao consegui viajar para %s com %s (o NPC esta perto? tem %d gp na mochila?).', a.kw, a.npc or 'o NPC', a.gp or 0))
            CAVE.ligar(false)
            return
        end
        estado = {}
    end
end

-- mochila fechada: o cliente nao enxerga os itens (supplies contam 0, corda some). Abre a principal.
local ultimaBag = 0
local function abrirBag(forcar)
    local t = MOTOR.agora()
    if not forcar and t - ultimaBag < 5000 then return end
    if not forcar and next(g_game.getContainers()) ~= nil then return end
    ultimaBag = t
    local player = g_game.getLocalPlayer()
    local bp = player and player:getInventoryItem(InventorySlotBack)
    if bp and bp:isContainer() then
        local aberta = false
        for _, c in pairs(g_game.getContainers()) do
            local ci = c:getContainerItem()
            if ci and ci:getId() == bp:getId() and not c:hasParent() then aberta = true end
        end
        if not aberta then g_game.open(bp) end
    end
end

local function executar(player)
    local a = atual()
    if not a then
        if extras then extras = nil end
        irPara(1)
        return
    end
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
            emRefil = false
            local i = labels[a.valor]
            if i then return irPara(i) end
            return proximo()
        end
        emRefil, motivoRefil = true, tostring(motivo)
        status('Indo ao refil (' .. motivoRefil .. ')')
        return proximo()
    end
    if a.tipo == 'BuySupplies' then return passoComprar(player, a) end
    if a.tipo == 'SellLoot' then return passoVender(player, a) end
    if a.tipo == 'travel' then return passoViajar(player, a) end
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
            if extras then
                for k = 1, 12 do
                    local b = extras[extraIdx + k]
                    if b and b.pos and b.pos.z == pp.z then extraIdx, estado = extraIdx + k, {} return end
                end
            end
            for k = 1, 12 do
                local b = acoes[indice + k]
                if b and b.pos and b.pos.z == pp.z then return irPara(indice + k) end
            end
            if t - estado.perdido > 6000 then
                -- fora da rota: calcula o caminho completo de volta (escadas, cordas, portas...)
                status('Fora da rota: calculando o caminho de volta')
                if not aproximar(waypointGlobal()) then
                    aviso('perdido (andar ' .. pp.z .. '). Cavebot desligado.')
                    CAVE.ligar(false)
                end
            end
        end
        return
    end
    if a.tipo == 'goto' then
        if estado.portaPerto then
            local r = tentarPorta(player, estado.portaPerto)
            if r == 'aberta' then estado.portaPerto, estado.porta, estado.pedidos, estado.ultimoPedido = nil, nil, 0, nil
            elseif r == 'bloqueada' then return portaBloqueada(estado.portaPerto, estado.porta and estado.porta.motivo) end
            return
        end
        -- teleporte no mesmo andar: estava em cima/do lado do destino e "pulou" para longe = passou
        if a.exato and estado.ultimaPp and estado.ultimaPp.z == pp.z and MOTOR.dist(estado.ultimaPp, a.pos) <= 2
            and MOTOR.dist(pp, estado.ultimaPp) >= 8 then
            if not extras then tentativasAprox, pulosSeguidos = 0, 0 end
            return proximo()
        end
        estado.ultimaPp = {x = pp.x, y = pp.y, z = pp.z}
        local chegou = andar(player, a.pos, a.exato and 0 or 1)
        if chegou then
            if not extras then tentativasAprox, pulosSeguidos = 0, 0 end
            return proximo()
        end
        -- 3 pedidos de andar sem sair do lugar: pode ser uma porta fechada no caminho
        if (estado.pedidos or 0) >= 3 and not player:isWalking() then
            local q = portaPerto(pp)
            if q then estado.portaPerto = q return end
        end
        if estado.inicio and t - estado.inicio > 20000 then
            pulosSeguidos = pulosSeguidos + 1
            if extras or pulosSeguidos >= 2 then
                -- travado: recalcula o caminho inteiro ate o proximo waypoint da rota
                status('Travado: recalculando o caminho')
                local alvo = extras and indice or math.min(indice + 1, #acoes)
                if aproximar(alvo) then return end
            end
            status('Nao consegui chegar em ' .. tostring(a.valor) .. ': pulando')
            return proximo()
        end
        return
    end
    if a.tipo == 'OpenDoors' then
        local r = tentarPorta(player, a.pos)
        if r == 'aberta' then estado.porta = nil return proximo() end
        if r == 'bloqueada' then return portaBloqueada(a.pos, estado.porta and estado.porta.motivo) end
        return
    end
    -- use / usewith: chega do lado e usa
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
        local item = ferramenta(a.item)
        if not item then
            if not estado.abriuBag then
                estado.abriuBag = true
                abrirBag(true)
                estado.tentativas = estado.tentativas - 1
                return
            end
            local nomeF = a.item == CORDA_PADRAO and 'corda' or (a.item == PA_PADRAO and 'pa' or ('item ' .. tostring(a.item)))
            if a.item == CORDA_PADRAO or a.item == PA_PADRAO then
                -- sem a ferramenta nao tem como seguir a rota: para em vez de ficar rodando em volta
                aviso('sem ' .. nomeF .. ' na mochila (confira o id na aba Cavebot). Cavebot desligado.')
                return CAVE.ligar(false)
            end
            aviso('sem ' .. nomeF .. ' na mochila.')
            return proximo()
        end
        usarNoChao(item, a.pos)
        if a.item ~= 3180 then return end   -- corda/pa: espera trocar de andar (o passo seguinte trata)
        return proximo()
    end
    usarNoChao(nil, a.pos)   -- escada de mao, bueiro, alavanca
end

local function tick(player, pausado)
    local c = C()
    if not c or not c.ligado or pausado or MOTOR.morto(player) then return end
    if #acoes == 0 then
        if not CAVE.carregar(c.projeto) then
            aviso('escolha um cavebot salvo no editor do mapa.')
            CAVE.ligar(false)
            return
        end
        comecar()
    end
    abrirBag()
    if buscando then
        -- busca que nunca respondeu (editor recarregado etc.): desiste depois de 30 s
        if MOTOR.agora() - buscando > 30000 then
            cancelarAprox()
            aviso('o calculo do caminho ate a rota nao terminou. Cavebot desligado.')
            CAVE.ligar(false)
        end
        return
    end
    if ALVOS.ocupado() then
        -- lutando: nao conta como "travado" (o tempo do passo recomeca depois da luta)
        estado.ultimoPedido, estado.inicio, estado.pedidos = nil, nil, 0
        return
    end
    local a = atual()
    if a then
        local txt = extras and string.format('Indo ate a rota: %d/%d %s', extraIdx, #extras, a.tipo)
            or string.format('%sPasso %d/%d: %s %s', emRefil and ('Refil (' .. motivoRefil .. ') - ') or '', indice, #acoes, a.tipo, a.valor or '')
        if txt ~= ultimoStatus then status(txt) end
    end
    executar(player)
end

---------------------------------------------------------------- estado (para o mapa do editor e o painel)
function CAVE.estado()
    local c = C()
    local a = atual()
    return {ligado = c and c.ligado, projeto = projetoAtual, indice = indice, total = #acoes,
        destino = a and a.pos, acao = a and a.tipo, texto = ultimoStatus, aproximando = extras ~= nil or buscando ~= false}
end

function CAVE.ligado() local c = C() return c and c.ligado end

-- "Refil agora": vai ao NPC do refil ja (sem esperar acabar o supply), compra e volta para a caca
function CAVE.refilAgora()
    local c = C()
    if c and #acoes == 0 and c.projeto and c.projeto ~= '' then CAVE.carregar(c.projeto) end
    if not c or #acoes == 0 then aviso('ligue um cavebot (ou use Cacar) antes do Refil agora.') return false end
    local i = labels.BRT_refil
    if not i then aviso('este cavebot nao tem o label BRT_refil.') return false end
    cancelarAprox()
    irPara(i + 1)
    emRefil, motivoRefil = true, 'pedido seu'
    if not c.ligado then CAVE.ligar(true) irPara(i + 1) emRefil, motivoRefil = true, 'pedido seu' end
    status('Indo ao refil (pedido seu)')
    msg('[Cavebot] Indo ao refil agora.')
    return true
end

function CAVE.ligar(v)
    local c = C()
    if not c then return end
    if v == nil then v = not c.ligado end
    c.ligado = v and true or false
    salvarCfg()
    if c.ligado then
        if CAVE.carregar(c.projeto) then
            comecar()
            status('Ligado: ' .. c.projeto)
            if not ALVOS.ligado() then aviso('os Alvos estao desligados: o cavebot vai andar sem atacar (ligue na aba Alvos).') end
            if #c.supplies == 0 then aviso('nenhum supply configurado: o cavebot nao vai ao refil.') end
        else
            c.ligado = false
            aviso('escolha um cavebot salvo (Riscar cavebot no mapa > Salvar).')
        end
    else
        cancelarAprox()
        status('Desligado')
        local player = g_game.getLocalPlayer()
        if player then pcall(function() player:stopAutoWalk() end) end
    end
    if not c.ligado then emRefil = false end
    if CAVE.aoMudar then CAVE.aoMudar() end
    -- remonta a aba depois (pode ter sido chamado pelo proprio checkbox/combo da aba)
    if painel then addEvent(function() if painel then CAVE.atualizar() end end) end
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
    UIX.texto(l1, 'Cavebot:', nil, 64)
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
    UIX.botao(l1, 'Refil agora', function() CAVE.refilAgora() end)
    local bc = UIX.botao(l1, 'Cacas prontas', function()
        if modules.brt_cavebot and modules.brt_cavebot.janelaHunts then modules.brt_cavebot.janelaHunts() end
    end)
    bc:setColor('#80ff90')
    bc:setTooltip('Hunts do servidor com volta e refil prontos: escolha e clique em Cacar')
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
    local l3 = UIX.linha(s2, 22)
    UIX.texto(l3, 'Id da corda:')
    local ec = UIX.edit(l3, tostring(c.corda or '3003'), 90, function(t) c.corda = t salvarCfg() end)
    ec:setTooltip('Id da corda que voce usa (pode por mais de um, separados por virgula). Padrao: 3003')
    UIX.texto(l3, 'Id da pa:')
    local ep = UIX.edit(l3, tostring(c.pa or '3457'), 90, function(t) c.pa = t salvarCfg() end)
    ep:setTooltip('Id da pa que voce usa (pode por mais de um, separados por virgula). Padrao: 3457')
    UIX.texto(l3, '(mais de um: separe por virgula)', '#8a8a8a')
    local l4 = UIX.linha(s2, 22)
    UIX.check(l4, 'Vender o loot ao sair do templo', c.vender ~= false, function(v) c.vender = v salvarCfg() end, 260)
    UIX.texto(l4, 'Nunca vender (ids):')
    local en = UIX.edit(l4, tostring(c.naoVender or ''), 120, function(t) c.naoVender = t salvarCfg() end)
    en:setTooltip('So e vendido o que veio de loot (pego pelo Assistente ou pelo Autoloot). Supplies, corda e pa nunca.')
    local s3 = UIX.secao(col, 'Como usar', '#ffffff22')
    UIX.texto(s3, 'Mais facil: clique em "Cacas prontas", escolha uma hunt e aperte Cacar (ja vem com caca e refil).\n'
        .. 'Ou risque a sua hunt no mapa, gere os waypoints e o refil, salve, escolha aqui e ligue.\n'
        .. 'Se o personagem estiver longe da rota, o cavebot calcula o caminho ate ela (escadas, cordas, portas).\n'
        .. 'Portas: ele sempre tenta abrir; se o servidor recusar (chave, level, quest, VIP), avisa e para.\n'
        .. 'O cavebot espera os Alvos (ataque e loot) e compra no NPC do refil o que faltar ate o maximo.', '#8a8a8a')
end

function CAVE.criarPainel(cont)
    painel = g_ui.createWidget('BrtPainelBot', cont)
    montar()
    return painel
end

function CAVE.atualizar() montar() end

function CAVE.iniciar()
    disconnect(g_game, {onOpenNpcTrade = aoAbrirTrade, onPlayerGoods = aoGoods, onTextMessage = aoMsgPorta, onTalk = aoFalaPorta})
    if cfg then
        cfg.cave = type(cfg.cave) == 'table' and cfg.cave or CAVE.padrao()
        for k, v in pairs(CAVE.padrao()) do if cfg.cave[k] == nil then cfg.cave[k] = v end end
        cfg.cave.ligado = false   -- nunca liga sozinho ao entrar
    end
    cancelarAprox()
    ultimoStatus, emRefil = 'Desligado', false
    if cfg and cfg.cave then
        if type(cfg.cave.supplies) ~= 'table' then cfg.cave.supplies = {} end
        -- configuracao importada/editada: ids e limites como numero
        for i = #cfg.cave.supplies, 1, -1 do
            local s = cfg.cave.supplies[i]
            if type(s) ~= 'table' or not tonumber(s.id) then table.remove(cfg.cave.supplies, i)
            else s.id = tonumber(s.id) s.min = tonumber(s.min) or 0 s.max = tonumber(s.max) or 0 end
        end
    end
    acoes, labels, indice, estado = {}, {}, 1, {}
    MOTOR.registrar('cave', 40, tick)
    connect(g_game, {onOpenNpcTrade = aoAbrirTrade, onPlayerGoods = aoGoods, onTextMessage = aoMsgPorta, onTalk = aoFalaPorta})
end

function CAVE.parar()
    MOTOR.remover('cave')
    disconnect(g_game, {onOpenNpcTrade = aoAbrirTrade, onPlayerGoods = aoGoods, onTextMessage = aoMsgPorta, onTalk = aoFalaPorta})
    painel, statusLabel = nil, nil
end
