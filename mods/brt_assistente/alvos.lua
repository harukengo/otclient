-- BRTibia Assistente - Alvos (escolher e atacar monstros) e Loot (abrir corpos e pegar itens)
-- Roda no motor unico. O cavebot espera enquanto ALVOS.ocupado() (tem alvo ou corpo para lootear).

ALVOS = {}

local GOLD = {[3031] = 1, [3035] = 100, [3043] = 10000}   -- gold, platinum e crystal coin (ids do cliente)
local MODOS = {{'Perseguir o alvo', 'perseguir'}, {'Manter distancia', 'distancia'}, {'Ficar parado', 'parado'}}

local alvo                 -- criatura atacada agora
local ultimoAttack = 0
local ultimoPasso = 0
local mortos = {}          -- {nome, pos, t}: monstros atacados que morreram (esperando a msg de loot)
local corpos = {}          -- fila de corpos para abrir {pos, nome, t}
local lootAtual            -- {pos, t, aberto, cont, ultimoMove}
local autoloot = {}        -- {t, nomes}: o que o Autoloot do servidor ja pegou ("AutoLoot Colleted: ...")
local ignorados = {}       -- [id da criatura] = ate quando ignorar (alvo que nao toma dano: preso, atras de algo)
local vigia = {}           -- {id, hp, t}: ultima vez que a vida do alvo mudou
local painel

local function C()
    local c = cfg and cfg.alvos
    if not c then return nil end
    return c
end

function ALVOS.padrao()
    return {ligado = false, todos = true, modo = 'perseguir', distancia = 3, lista = {}, ataques = {},
        loot = {ligado = true, valorMin = 100, gold = true, ids = '', pular = true}}
end

-- areas proibidas do cavebot atual (nao ataca nem vai atras de monstro la dentro)
ALVOS.proibidas = {}
local function proibido(pos)
    for _, a in ipairs(ALVOS.proibidas) do
        if pos.z == a.z and pos.x >= a.x1 and pos.x <= a.x2 and pos.y >= a.y1 and pos.y <= a.y2 then return true end
    end
    return false
end

local function prioridadeDe(c, nome)
    nome = nome:lower()
    for _, e in ipairs(c.lista) do
        if e.nome:lower() == nome then
            if e.prio == 0 then return nil end      -- 0 = ignorar
            return e.prio
        end
    end
    return c.todos and 9 or nil
end

-- caminho ate o monstro: guardado por 1 s (calcular para cada monstro a cada tique pesava)
local cacheCaminho = {}
local function alcancavel(de, para, id)
    if MOTOR.dist(de, para) <= 1 then return true end
    local t = MOTOR.agora()
    local k = id or (para.x .. ',' .. para.y)
    local c = cacheCaminho[k]
    if c and t - c.t < 1000 and c.x == para.x and c.y == para.y and c.dx == de.x and c.dy == de.y then return c.ok end
    -- 16 = ignora criaturas no caminho, 4 = passa por campos (fogo/veneno/energia de uma box)
    local ok, dirs, res = pcall(g_map.findPath, de, para, 400, 16 + 4)
    local r = ok and (res == 0 or (type(dirs) == 'table' and #dirs > 0)) or false
    cacheCaminho[k] = {ok = r, t = t, x = para.x, y = para.y, dx = de.x, dy = de.y}
    return r
end

local function escolher(player, c)
    local pp = player:getPosition()
    local melhor, mPeso
    for _, cr in ipairs(g_map.getSpectatorsInRange(pp, false, 7, 6)) do
        if cr:isMonster() and not cr:isDead() and cr:getHealthPercent() > 0 and (ignorados[cr:getId()] or 0) < MOTOR.agora() then
            local p = cr:getPosition()
            if p.z == pp.z and not proibido(p) then
                local prio = prioridadeDe(c, cr:getName())
                if prio then
                    local d = MOTOR.dist(pp, p)
                    local peso = prio * 1000 + d * 10 + cr:getHealthPercent() / 20
                    -- distancia (mago/paladino): basta ter linha de visao, mesmo sem caminho ate o monstro
                    local ve = c.modo ~= 'perseguir' and d <= 7 and g_map.isSightClear and g_map.isSightClear(pp, p)
                    if (not mPeso or peso < mPeso) and (alcancavel(pp, p, cr:getId()) or ve) then melhor, mPeso = cr, peso end
                end
            end
        end
    end
    return melhor
end

local function monstrosPerto(pos, raio)
    local n = 0
    for _, cr in ipairs(g_map.getSpectatorsInRange(pos, false, raio, raio)) do
        if cr:isMonster() and not cr:isDead() and cr:getHealthPercent() > 0 and cr:getPosition().z == pos.z then n = n + 1 end
    end
    return n
end

-- magias e runas de ataque configuradas (na ordem da lista)
local function atacarComRegras(player, c)
    if not alvo or player:hasState(PlayerStates.Pz) then return end
    local pp = player:getPosition()
    for _, r in ipairs(c.ataques) do
        if r.ativo ~= false then
            local grupo = r.tipo == 'runa' and 'runa' or 'magia'
            if MOTOR.livre(grupo) then
                local n = monstrosPerto(pp, tonumber(r.raio) or 1)
                local d = MOTOR.dist(pp, alvo:getPosition())
                local ok = n >= (tonumber(r.min) or 1) and d <= (r.tipo == 'runa' and 7 or (tonumber(r.alcance) or 7))
                if ok and r.tipo == 'magia' then
                    local s = Spells and Spells.getSpellByWords and Spells.getSpellByWords(r.w)
                    if s and ((s.mana or 0) > player:getMana() or (s.level or 0) > player:getLevel()) then ok = false end
                end
                if ok and r.tipo == 'runa' and not g_game.findPlayerItem(tonumber(r.id), -1) then ok = false end
                -- so em alguns monstros (vazio = em todos) e so com o alvo ainda com X% de vida ou mais
                if ok and type(r.so) == 'table' and next(r.so) and not r.so[alvo:getName():lower()] then ok = false end
                if ok and (tonumber(r.vidaMin) or 0) > 0 and alvo:getHealthPercent() < tonumber(r.vidaMin) then ok = false end
                -- mana guardada para a cura (perfil da vocacao): so ataca com magia acima de X% de mana
                if ok and r.tipo == 'magia' and (tonumber(r.manaMin) or 0) > 0 and MOTOR.mp(player) < tonumber(r.manaMin) then ok = false end
                if ok and MOTOR.reservar(grupo) then
                    if r.tipo == 'runa' then g_game.useInventoryItemWith(tonumber(r.id), alvo)
                    else g_game.talk(r.w) end
                    return
                end
            end
        end
    end
end

-- manter distancia (paladino/mago): anda para um sqm livre mais longe do alvo
local function manterDistancia(player, c)
    if not alvo or player:isWalking() then return end
    local t = MOTOR.agora()
    if t - ultimoPasso < 600 then return end
    local pp, ap = player:getPosition(), alvo:getPosition()
    local quer = UIX.numero(c.distancia, 3, 1, 6)
    local d = MOTOR.dist(pp, ap)
    if d >= quer and d <= quer + 2 then return end
    local melhor, mNota
    for dx = -2, 2 do
        for dy = -2, 2 do
            local p = {x = pp.x + dx, y = pp.y + dy, z = pp.z}
            local tile = g_map.getTile(p)
            if tile and tile:isWalkable() and not proibido(p) then
                local nd = MOTOR.dist(p, ap)
                local nota = -math.abs(nd - quer) * 10 - MOTOR.dist(p, pp)
                if (not mNota or nota > mNota) and alcancavel(pp, p) then melhor, mNota = p, nota end
            end
        end
    end
    if melhor and (melhor.x ~= pp.x or melhor.y ~= pp.y) then
        ultimoPasso = t
        player:autoWalk(melhor)
    end
end

---------------------------------------------------------------- loot
local function valeAPena(it, c)
    local id = it:getId()
    if GOLD[id] then return c.loot.gold ~= false end
    local extra = ',' .. (c.loot.ids or ''):gsub('%s', '') .. ','
    if extra:find(',' .. id .. ',', 1, true) then return true end
    local preco = BRT_PRECOS and BRT_PRECOS[id]
    return preco ~= nil and preco >= (tonumber(c.loot.valorMin) or 100)
end

-- bag de destino: a ultima aberta (que nao seja o corpo) com espaco
local function destino(corpo)
    local melhor
    for _, cont in pairs(g_game.getContainers()) do
        if cont ~= corpo and cont:getItemsCount() < cont:getCapacity() then
            local ci = cont:getContainerItem()
            local p = ci and ci:getPosition()
            -- container no chao (outro corpo) nao serve
            if not (p and p.x ~= 65535) and (not melhor or cont:getId() > melhor:getId()) then melhor = cont end
        end
    end
    return melhor
end

local function acharCorpoAberto(pos)
    for _, cont in pairs(g_game.getContainers()) do
        local ci = cont:getContainerItem()
        local p = ci and ci:getPosition()
        if p and p.x == pos.x and p.y == pos.y and p.z == pos.z then return cont end
    end
    return nil
end

local function terminarLoot()
    if lootAtual and lootAtual.cont then pcall(g_game.close, lootAtual.cont) end
    lootAtual = nil
end

local function tickLoot(player, c)
    local t = MOTOR.agora()
    if not lootAtual then
        -- corpos velhos ou longe ficam para tras (nao vale andar a tela toda atras de loot)
        local pp0 = player:getPosition()
        while corpos[1] and (t - corpos[1].t > 30000 or not corpos[1].pos or corpos[1].pos.z ~= pp0.z
            or MOTOR.dist(corpos[1].pos, pp0) > 8) do table.remove(corpos, 1) end
        local cp = corpos[1]
        if not cp then return end
        -- espera um instante: a mensagem do Autoloot do servidor pode chegar logo depois da "Loot of"
        if cp.itens and t - cp.t < 500 then return end
        table.remove(corpos, 1)
        if cp.itens and c.loot.pular ~= false and not ALVOS.corpoValeAPena(cp.itens, c, cp.t) then return end
        lootAtual = {pos = cp.pos, t = t, nome = cp.nome}
    end
    local L = lootAtual
    if not L.pos or t - L.t > 7000 then terminarLoot() return end
    local pp = player:getPosition()
    if pp.z ~= L.pos.z then terminarLoot() return end
    if MOTOR.dist(pp, L.pos) > 1 then
        if not player:isWalking() and t - ultimoPasso > 800 then
            ultimoPasso = t
            MOTOR.andar(player, L.pos)
        end
        return
    end
    if not L.cont then
        L.cont = acharCorpoAberto(L.pos)
        if not L.cont and (not L.abriu or t - L.abriu > 1500) then
            local tile = g_map.getTile(L.pos)
            local coisa = tile and tile:getTopUseThing()
            if not coisa or not coisa:isContainer() then terminarLoot() return end
            L.abriu = t
            g_game.open(coisa, nil)
        end
        return
    end
    if L.cont:isClosed() then lootAtual = nil return end
    if t - (L.ultimoMove or 0) < 250 then return end
    for _, it in ipairs(L.cont:getItems()) do
        if valeAPena(it, c) then
            local dest = destino(L.cont)
            if not dest then
                if modules.game_textmessage then modules.game_textmessage.displayFailureMessage('[Assistente] Loot: sem espaco nas bags abertas.') end
                terminarLoot()
                return
            end
            L.ultimoMove = t
            if not GOLD[it:getId()] then ALVOS.anotarLoot(it:getId(), nil) end
            g_game.move(it, dest:getSlotPosition(dest:getItemsCount()), it:getCount())
            return
        end
    end
    terminarLoot()
end

-- nomes dos itens de "Loot of a dragon: 45 gold coins, a dragon ham, 3 dragon scales." (minusculo, singular)
local MOEDAS = {['gold coin'] = true, ['platinum coin'] = true, ['crystal coin'] = true}
local function singular(n)
    local P = BRT_PRECOS_NOME or {}
    if P[n] or MOEDAS[n] then return n end
    local cands = {n:gsub('ies$', 'y'), (n:gsub('es$', '')), (n:gsub('s$', '')), (n:gsub('^pieces of ', 'piece of '))}
    for _, c2 in ipairs(cands) do if type(c2) == 'string' and (P[c2] or MOEDAS[c2]) then return c2 end end
    return n
end
-- o que veio de loot (para o cavebot vender no NPC da cidade so isso, nunca o equipamento do jogador)
local ultimoSalvarLoot = 0
function ALVOS.anotarLoot(id, nome)
    local c = C()
    if not c then return end
    c.lootIds = type(c.lootIds) == 'table' and c.lootIds or {}
    c.lootNomes = type(c.lootNomes) == 'table' and c.lootNomes or {}
    local mudou = false
    if id and not c.lootIds[tostring(id)] then
        local n = 0 for _ in pairs(c.lootIds) do n = n + 1 end
        if n < 400 then c.lootIds[tostring(id)] = true mudou = true end
    end
    if nome and nome ~= '' and not c.lootNomes[nome] then
        local n = 0 for _ in pairs(c.lootNomes) do n = n + 1 end
        if n < 400 then c.lootNomes[nome] = true mudou = true end
    end
    if mudou and MOTOR.agora() - ultimoSalvarLoot > 30000 then
        ultimoSalvarLoot = MOTOR.agora()
        if salvarCfg then salvarCfg() end
    end
end

function ALVOS.itensDoLoot(resto)
    local r = {}
    if type(resto) ~= 'string' then return r end
    resto = resto:gsub('%.%s*$', '')
    for parte in resto:gmatch('[^,]+') do
        local n = parte:lower():gsub('^%s+', ''):gsub('%s+$', '')
        -- "a club", "3 spears", "10x gold coins" (Autoloot), "nothing" / "nothing gold coins"
        n = n:gsub('^an? ', ''):gsub('^%d+x? ', '')
        if n ~= '' and not n:find('^nothing') and #r < 40 then r[#r + 1] = singular(n) end
    end
    return r
end
-- o corpo tem algo que vale abrir? (tira o que o Autoloot do servidor ja pegou perto da hora da morte)
function ALVOS.corpoValeAPena(itens, c, tMorte)
    if (c.loot.ids or ''):find('%d') then return true end    -- lista propria de ids: abre sempre
    local pegos = {}
    for _, a in ipairs(autoloot) do
        if math.abs(a.t - tMorte) < 2500 then for n in pairs(a.nomes) do pegos[n] = true end end
    end
    local minimo = tonumber(c.loot.valorMin) or 100
    for _, n in ipairs(itens) do
        if not pegos[n] then
            if MOEDAS[n] then
                if c.loot.gold ~= false then return true end
            else
                local preco = BRT_PRECOS_NOME and BRT_PRECOS_NOME[n]
                if preco and preco >= minimo then return true end
            end
        end
    end
    return false
end

-- mensagem de loot do servidor: "Loot of a dragon: ..."
-- o servidor manda "Loot of ..." no canal Loot (ou no Server Log): ouve os dois
local aoTexto
local function aoFalarLoot(nome, nivel, modo, texto) if type(texto) == 'string' and texto:find('^Loot of') then aoTexto(modo, texto) end end
aoTexto = function(mode, texto)
    local c = C()
    if not c or not c.ligado or not c.loot.ligado or type(texto) ~= 'string' then return end
    local primeira = texto:match('^[^\n]*')
    local pego = primeira:match('^AutoLoot Coll?ected:%s*(.*)$')
    if pego then
        local nomes = {}
        for _, e in ipairs(ALVOS.itensDoLoot(pego)) do
            nomes[e] = true
            if not MOEDAS[e] then ALVOS.anotarLoot(nil, e) end
        end
        autoloot[#autoloot + 1] = {t = MOTOR.agora(), nomes = nomes}
        if #autoloot > 10 then table.remove(autoloot, 1) end
        return
    end
    local nome, resto = primeira:match('^Loot of an? ([^:]+): (.*)$')
    if not nome then nome, resto = primeira:match('^Loot of ([^:]+): (.*)$') end
    if not nome then return end
    if resto:match('^nothing') then return end
    local t = MOTOR.agora()
    for i = #mortos, 1, -1 do
        local m = mortos[i]
        if t - m.t < 4000 and m.nome:lower() == nome:lower() then
            table.remove(mortos, i)
            if m.pos and #corpos < 8 then corpos[#corpos + 1] = {pos = m.pos, nome = m.nome, t = t, itens = ALVOS.itensDoLoot(resto)} end
            return
        end
    end
end

---------------------------------------------------------------- tique
function ALVOS.ocupado()
    local c = C()
    if not c or not c.ligado then return false end   -- desligado nunca segura o cavebot
    return (alvo ~= nil and not alvo:isDead()) or lootAtual ~= nil or #corpos > 0
end

function ALVOS.alvo() return alvo end

local ultimoTick = 0
local function tick(player, pausado)
    local c = C()
    if not c or not c.ligado or pausado or MOTOR.morto(player) then
        alvo = nil
        if not c or not c.ligado then corpos, lootAtual = {}, nil end
        return
    end
    local agora = MOTOR.agora()
    if agora - ultimoTick < 200 then return end
    ultimoTick = agora
    if agora - (ALVOS.limpezaCache or 0) > 10000 then
        ALVOS.limpezaCache = agora
        cacheCaminho = {}
        for id, ate in pairs(ignorados) do if ate < agora then ignorados[id] = nil end end
    end
    -- o jogador esta atacando um PLAYER (PvP): nao troca o alvo dele por um monstro
    local atacando = g_game.getAttackingCreature()
    if atacando and atacando:isPlayer() then alvo = nil return end
    -- alvo morreu: guarda onde ficou o corpo
    if alvo then
        if alvo:isDead() or alvo:getHealthPercent() <= 0 or alvo:isRemoved() then
            local pos = ALVOS.ultimaPos
            if pos and pos.x ~= 65535 then mortos[#mortos + 1] = {nome = alvo:getName(), pos = pos, t = MOTOR.agora()} end
            if #mortos > 10 then table.remove(mortos, 1) end
            alvo = nil
        end
    end
    local t = MOTOR.agora()
    local novo = escolher(player, c)
    if novo then
        local atual = g_game.getAttackingCreature()
        if (not atual or atual:getId() ~= novo:getId()) and t - ultimoAttack > 500 then
            ultimoAttack = t
            g_game.attack(novo)
        end
        alvo = novo
        -- alvo que nao chega a uma vida mais baixa ha 25 s (preso, atras de algo, imune ou que se cura mais
        -- rapido do que apanha): ignora por 60 s para nao travar o cavebot
        local hp = novo:getHealthPercent()
        if vigia.id ~= novo:getId() or hp < vigia.hp then
            vigia = {id = novo:getId(), hp = hp, t = t}
        elseif t - vigia.t > 25000 then
            ignorados[novo:getId()] = t + 60000
            vigia = {}
            alvo = nil
            pcall(g_game.cancelAttack)
            return
        end
        if lootAtual then lootAtual.t = MOTOR.agora() end   -- lutando: o corpo espera (nao perde o loot)
        local np = novo:getPosition()
        if np then ALVOS.ultimaPos = {x = np.x, y = np.y, z = np.z} end
        local chase = c.modo == 'perseguir' and ChaseOpponent or DontChase
        if g_game.getChaseMode() ~= chase then g_game.setChaseMode(chase) end
        if c.modo == 'distancia' then manterDistancia(player, c) end
        atacarComRegras(player, c)
        return
    end
    alvo = nil
    if c.loot.ligado then tickLoot(player, c) end
end

---------------------------------------------------------------- aba Alvos
local montar

local function linhaMonstro(lista, e)
    local l = UIX.linha(lista, 22)
    UIX.texto(l, e.nome, '#e0e0e0', 200)
    UIX.combo(l, {{'Prioridade 1 (primeiro)', 1}, {'Prioridade 2', 2}, {'Prioridade 3', 3}, {'Prioridade 4', 4},
        {'Prioridade 5 (por ultimo)', 5}, {'Ignorar', 0}}, e.prio, function(v) e.prio = v salvarCfg() end, 170)
    UIX.botao(l, 'x', function()
        for i, x in ipairs(C().lista) do if x == e then table.remove(C().lista, i) break end end
        salvarCfg() montar()
    end, 22)
end

-- "Em": em quais monstros a magia/runa e usada (r.so = {nome em minusculo = nome original}; vazio = todos)
local function nomesEm(r)
    local t = {}
    if type(r.so) == 'table' then for _, v in pairs(r.so) do t[#t + 1] = v end end
    table.sort(t)
    return t
end

local function textoEm(r)
    local t = nomesEm(r)
    if #t == 0 then return 'Em: todos' end
    if #t == 1 then return 'Em: ' .. (#t[1] > 12 and t[1]:sub(1, 11) .. '.' or t[1]) end
    return 'Em: ' .. #t .. ' monstros'
end

local function dicaEm(r)
    local t = nomesEm(r)
    if #t == 0 then return 'Usada em qualquer alvo. Clique para escolher em quais monstros usar.' end
    return 'Usada so em: ' .. table.concat(t, ', ') .. '. Clique para mudar.'
end

local function menuEm(r, botao)
    local nomes, visto = {}, {}
    local function add(n)
        if n and n ~= '' and not visto[n:lower()] then visto[n:lower()] = true nomes[#nomes + 1] = n end
    end
    for _, e in ipairs(C().lista) do if (tonumber(e.prio) or 1) > 0 then add(e.nome) end end
    local player = g_game.getLocalPlayer()
    if player then
        for _, cr in ipairs(g_map.getSpectators(player:getPosition(), false)) do
            if cr:isMonster() then add(cr:getName()) end
        end
    end
    if type(r.so) == 'table' then for _, v in pairs(r.so) do add(v) end end
    table.sort(nomes, function(a, b) return a:lower() < b:lower() end)
    local function atualizar()
        if botao and not botao:isDestroyed() then
            botao:setText(textoEm(r))
            botao:setTooltip(dicaEm(r))
        end
        salvarCfg()
    end
    local itens = {{((type(r.so) ~= 'table' or not next(r.so)) and '[x] ' or '[  ] ') .. 'Todos os monstros', function() r.so = nil atualizar() end}, '-'}
    for _, n in ipairs(nomes) do
        local k = n:lower()
        local marcado = type(r.so) == 'table' and r.so[k] ~= nil
        itens[#itens + 1] = {(marcado and '[x] ' or '[  ] ') .. n, function()
            if type(r.so) ~= 'table' then r.so = {} end
            if r.so[k] then r.so[k] = nil else r.so[k] = n end
            if not next(r.so) then r.so = nil end
            atualizar()
        end}
    end
    if #nomes == 0 then itens[#itens + 1] = {'(adicione monstros na lista acima)', function() end} end
    UIX.menu(itens)
end

local function linhaAtaque(lista, r)
    local l = UIX.linha(lista, 22)
    UIX.check(l, '', r.ativo ~= false, function(v) r.ativo = v salvarCfg() end, 18)
    local nome = r.tipo == 'runa' and ('Runa: ' .. (r.nome or tostring(r.id))) or ('Magia: ' .. (r.nome or r.w) .. ' (' .. tostring(r.w) .. ')')
    local rotulo = UIX.texto(l, nome, r.tipo == 'runa' and '#c8a8ff' or '#ff9f7f', 300)
    rotulo:setTooltip(nome)
    UIX.combo(l, {{'com 1+ monstro', 1}, {'com 2+ monstros', 2}, {'com 3+ monstros', 3}, {'com 4+ monstros', 4}, {'com 5+ monstros', 5}},
        tonumber(r.min) or 1, function(v) r.min = v salvarCfg() end, 125)
    UIX.combo(l, {{'perto (1 sqm)', 1}, {'ate 3 sqm', 3}, {'ate 5 sqm', 5}, {'na tela (7 sqm)', 7}},
        tonumber(r.raio) or 1, function(v) r.raio = v salvarCfg() end, 118)
    local cv = UIX.combo(l, {{'alvo c/ qualquer vida', 0}, {'alvo c/ 30%+ de vida', 30}, {'alvo c/ 50%+ de vida', 50}, {'alvo c/ 80%+ de vida', 80}},
        tonumber(r.vidaMin) or 0, function(v) r.vidaMin = v salvarCfg() end, 140)
    cv:setTooltip('So usa se o alvo ainda tiver essa vida ou mais (nao gasta em monstro quase morto).')
    local bEm
    bEm = UIX.botao(l, textoEm(r), function() menuEm(r, bEm) end, 130)
    bEm:setTooltip(dicaEm(r))
    UIX.botao(l, 'x', function()
        for i, x in ipairs(C().ataques) do if x == r then table.remove(C().ataques, i) break end end
        salvarCfg() montar()
    end, 22)
end

local function menuAtaques()
    local itens = {}
    local magias = {}
    for _, s in pairs((SpellInfo and SpellInfo.Default) or {}) do
        if s.brtCategoria == 'ataque' then magias[#magias + 1] = s end
    end
    table.sort(magias, function(a, b) return (a.level or 0) < (b.level or 0) end)
    for _, s in ipairs(magias) do
        itens[#itens + 1] = {string.format('Magia: %s (%s) lv %d, %d mana', s.name, s.words, s.level or 0, s.mana or 0), function()
            table.insert(C().ataques, {tipo = 'magia', w = s.words, nome = s.name, min = 1, raio = (s.words:find('mas') or s.words == 'exori' or s.words:find('gran$')) and 1 or 7, ativo = true})
            salvarCfg() montar()
        end}
    end
    itens[#itens + 1] = '-'
    local runas = {}
    for id, r in pairs(SpellRunesData or {}) do if r.group == 1 then runas[#runas + 1] = {id = id, nome = r.name} end end
    table.sort(runas, function(a, b) return a.nome < b.nome end)
    for _, r in ipairs(runas) do
        itens[#itens + 1] = {'Runa: ' .. r.nome, function()
            table.insert(C().ataques, {tipo = 'runa', id = r.id, nome = r.nome, min = 1, raio = 7, ativo = true})
            salvarCfg() montar()
        end}
    end
    UIX.menu(itens)
end

montar = function()
    if not painel then return end
    painel:destroyChildren()
    local c = C()
    if not c then return end
    local col = UIX.coluna(painel)
    col:fill('parent')
    local s1 = UIX.secao(col, 'Ataque')
    local l1 = UIX.linha(s1, 24)
    UIX.check(l1, 'Alvos ligado (atacar sozinho)', c.ligado, function(v) c.ligado = v salvarCfg() if ALVOS.aoMudar then ALVOS.aoMudar() end end, 230)
    UIX.combo(l1, MODOS, c.modo, function(v) c.modo = v salvarCfg() end, 150)
    UIX.texto(l1, 'distancia:')
    UIX.edit(l1, tostring(c.distancia or 3), 30, function(t) c.distancia = UIX.numero(t, 3, 1, 6) salvarCfg() end)
    UIX.check(l1, 'Atacar qualquer monstro (alem da lista)', c.todos, function(v) c.todos = v salvarCfg() end, 280)

    local s2 = UIX.secao(col, 'Monstros (prioridade 1 e atacado primeiro; "Ignorar" nunca ataca)')
    local lm = UIX.lista(s2, 104)
    for _, e in ipairs(c.lista) do linhaMonstro(lm, e) end
    if #c.lista == 0 then UIX.texto(lm, c.todos and 'Lista vazia: ataca qualquer monstro.' or 'Lista vazia: adicione monstros abaixo.', '#8a8a8a') end
    local l2 = UIX.linha(s2, 22)
    local nomeEdit = UIX.edit(l2, '', 180)
    UIX.botao(l2, 'Adicionar', function()
        local n = nomeEdit:getText():gsub('^%s+', ''):gsub('%s+$', '')
        if n ~= '' then table.insert(c.lista, {nome = n, prio = 1}) salvarCfg() montar() end
    end)
    UIX.botao(l2, 'Adicionar os monstros da tela', function()
        local player = g_game.getLocalPlayer()
        if not player then return end
        local tem = {}
        for _, e in ipairs(c.lista) do tem[e.nome:lower()] = true end
        for _, cr in ipairs(g_map.getSpectators(player:getPosition(), false)) do
            if cr:isMonster() and not tem[cr:getName():lower()] then
                tem[cr:getName():lower()] = true
                table.insert(c.lista, {nome = cr:getName(), prio = 1})
            end
        end
        salvarCfg() montar()
    end)

    local s3 = UIX.secao(col, 'Magias e runas no alvo (do servidor, na ordem da lista)')
    local la = UIX.lista(s3, 96)
    for _, r in ipairs(c.ataques) do linhaAtaque(la, r) end
    if #c.ataques == 0 then UIX.texto(la, 'Nenhuma: so ataque corpo a corpo/distancia normal.', '#8a8a8a') end
    local l3 = UIX.linha(s3, 22)
    UIX.botao(l3, '+ Adicionar magia ou runa', menuAtaques)

    local s4 = UIX.secao(col, 'Loot')
    local l4 = UIX.linha(s4, 24)
    UIX.check(l4, 'Abrir os corpos e pegar o loot', c.loot.ligado, function(v) c.loot.ligado = v salvarCfg() end, 230)
    UIX.check(l4, 'Gold', c.loot.gold ~= false, function(v) c.loot.gold = v salvarCfg() end, 60)
    UIX.texto(l4, 'itens que o NPC paga a partir de:')
    UIX.edit(l4, tostring(c.loot.valorMin or 100), 60, function(t) c.loot.valorMin = UIX.numero(t, 100, 0) salvarCfg() end)
    UIX.texto(l4, 'gp')
    local l5 = UIX.linha(s4, 22)
    UIX.texto(l5, 'Pegar sempre (ids, separados por virgula):')
    UIX.edit(l5, c.loot.ids or '', 300, function(t) c.loot.ids = t salvarCfg() end)
    local l6 = UIX.linha(s4, 22)
    UIX.check(l6, 'Pular corpo sem item que valha (le o "Loot of" e o que o Autoloot ja pegou)', c.loot.pular ~= false, function(v) c.loot.pular = v salvarCfg() end, 440)
    UIX.texto(s4, 'O loot vai para a ultima bag aberta que tiver espaco. Os precos sao os que os NPCs do servidor pagam.', '#8a8a8a')
end

function ALVOS.criarPainel(cont)
    painel = g_ui.createWidget('BrtPainelBot', cont)
    montar()
    return painel
end

function ALVOS.atualizar() montar() end

function ALVOS.iniciar()
    disconnect(g_game, {onTalk = aoFalarLoot})
    disconnect(g_game, {onTextMessage = aoTexto})
    if cfg then
        cfg.alvos = type(cfg.alvos) == 'table' and cfg.alvos or ALVOS.padrao()
        local p = ALVOS.padrao()
        for k, v in pairs(p) do if cfg.alvos[k] == nil then cfg.alvos[k] = v end end
        if type(cfg.alvos.loot) ~= 'table' then cfg.alvos.loot = p.loot end
    end
    alvo, corpos, mortos, lootAtual, ignorados, vigia, autoloot = nil, {}, {}, nil, {}, {}, {}
    MOTOR.registrar('alvos', 30, tick)
    connect(g_game, {onTalk = aoFalarLoot})
    connect(g_game, {onTextMessage = aoTexto})
end

function ALVOS.parar()
    MOTOR.remover('alvos')
    disconnect(g_game, {onTalk = aoFalarLoot})
    disconnect(g_game, {onTextMessage = aoTexto})
    alvo, corpos, mortos, lootAtual, autoloot = nil, {}, {}, nil, {}
    painel = nil
end

function ALVOS.alternar()
    local c = C()
    if not c then return end
    c.ligado = not c.ligado
    salvarCfg()
    montar()
    if ALVOS.aoMudar then ALVOS.aoMudar() end
end

function ALVOS.ligado() local c = C() return c and c.ligado end
