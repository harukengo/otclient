-- BRTibia - editor de cavebot com mapa de riscar
-- Janela grande com o mapa completo do servidor: risca a hunt, gera os waypoints, calcula o refil
-- (ida e volta ate o NPC de potions mais perto, passando por escadas, cordas e portas) e grava o
-- script no CaveBot do vBot (pasta /bot/vBot_4.8/cavebot_configs).

-- grava e confere de verdade: writeFileContents devolve false (sem erro) quando nao consegue gravar
local function gravarArquivo(arq, txt)
    local ok, r = pcall(g_resources.writeFileContents, arq, txt)
    return ok and r ~= false
end

local PASTA = '/brt_cavebot'
local BOT_PREFERIDO = 'vBot_4.8'
local LOOT_BOOK = 37053         -- Loot Seller Book (id do cliente; no servidor e 41888)
local CUBE_ITEM = 19369         -- item que o !cube exige na backpack (id do cliente)
local MW_RUNA = 3180            -- magic wall rune (id do cliente)
local CORDA, PA = 3003, 3457
local MAX_MARCAS = 2600
local MAX_PONTOS = 4000

local COR = {
    risco = '#ffd700', wp = '#ff3030', inicio = '#30e030', acao = '#ff40ff', ida = '#ff8c00',
    volta = '#30b0ff', passagem = '#ffffff', npc = '#9cff2e', sobe = '#00e5ff', desce = '#ff7a1a',
    mw = '#9a5cff', problema = '#ff0000',
}
local LEGENDA = {
    {'risco', 'Risco da hunt (antes de gerar os waypoints)'},
    {'wp', 'Waypoint da hunt'},
    {'inicio', 'Inicio da hunt (a volta recomeca aqui)'},
    {'acao', "Ponto com acao ou 'pisa exato' (botao direito)"},
    {'ida', 'Caminho da IDA do refil (calculado ou desenhado)'},
    {'volta', 'Caminho da VOLTA do refil (calculado ou desenhado)'},
    {'passagem', 'Escada / corda / porta no caminho do refil'},
    {'npc', 'Onde compra (NPC do refil)'},
    {'sobe', 'Passagem que SOBE (escada, rampa)'},
    {'desce', 'Passagem que DESCE (escada, buraco)'},
    {'usar', 'Borda branca: usar item (escada de mao, corda...)'},
    {'mw', 'Magic Wall'},
}
local TRECHOS = {'hunt', 'ida', 'volta'}
local NOME_TRECHO = {hunt = 'HUNT', ida = 'IDA', volta = 'VOLTA'}
local MODOS = {'riscar', 'mover', 'apagar', 'proibir'}

local janela, mapa, P
local trecho, modo = 'hunt', 'riscar'
local modoMW, mostrarEscadas, mostrarLegenda = false, true, true
local marcas = {}
local zDesenhado
local riscando, apagando, arrastando
local desfazerPilha = {}
local refazerPilha = {}
local mostrarSpawns = false
local proibindo          -- retangulo sendo desenhado no modo 'proibir'
local eventoAoVivo
local eventoRedesenho, eventoEscadas
local destaque          -- caca pronta mostrada pelo "Ver no mapa" (volta, inicio, NPC do refil e templo)
local botaoVoltarLista
local calculando = false
local botao
-- troca de andar sozinha ao riscar: passou o risco por escada/buraco/corda/teleporte, o mapa
-- vai para o andar (ou lugar) de chegada e o risco continua de la
local autoAndar = true
local chegada            -- ultimo ponto de chegada (nao troca de novo ate o risco se afastar dele)

---------------------------------------------------------------- utilidades
local function copia(p) return {x = p.x, y = p.y, z = p.z} end
local dist = function(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end
local function msg(t) if janela then janela.rodape:setText(t) end end

local function novoProjeto()
    return {
        nome = '', espaco = 5,
        tracos = {hunt = {}, ida = {}, volta = {}},  -- cada traco = lista de posicoes
        wps = {}, inicio = 1,
        mw = {}, proibidas = {}, municao = false,
        refil = 'auto', vender = 'book', cube = false,
        calc = nil,  -- refil calculado
    }
end

local function guardarDesfazer()
    local copiaP = {}
    for k, v in pairs(P) do if k ~= 'calc' then copiaP[k] = v end end
    local ok, texto = pcall(json.encode, copiaP)
    if not ok then return end
    desfazerPilha[#desfazerPilha + 1] = texto
    if #desfazerPilha > 40 then table.remove(desfazerPilha, 1) end
    refazerPilha = {}
end

local function estadoAtual()
    local copiaP = {}
    for k, v in pairs(P) do if k ~= 'calc' then copiaP[k] = v end end
    local ok, texto = pcall(json.encode, copiaP)
    return ok and texto or nil
end

local function nomeLimpo(t) return (t or ''):gsub('[^%w_%-]', ''):sub(1, 30) end

local function pastaBot()
    -- o script usa acoes do vBot 4.8 (supplyCheck, BuySupplies, OpenDoors): grava sempre nele quando existir
    if g_resources.directoryExists('/bot/' .. BOT_PREFERIDO) then
        if not g_resources.directoryExists('/bot/' .. BOT_PREFERIDO .. '/cavebot_configs') then
            pcall(g_resources.makeDir, '/bot/' .. BOT_PREFERIDO .. '/cavebot_configs')
        end
        return BOT_PREFERIDO
    end
    local atual
    pcall(function() atual = modules.game_bot.contentsPanel.config:getCurrentOption().text end)
    if atual and g_resources.directoryExists('/bot/' .. atual .. '/cavebot_configs') then return atual end
    return nil
end

---------------------------------------------------------------- desenho
-- as marcas sao reaproveitadas entre um desenho e outro (criar e destruir ~2600 widgets a cada
-- movimento do mouse travava o cliente); "usadas" diz quantas estao em uso no desenho atual
local usadas = 0
local rotulos, usadosRot = {}, 0   -- numeros dos waypoints (pool proprio)

local function limparMarcas()
    if mapa and not mapa:isDestroyed() and mapa:getLayout() then mapa:getLayout():disableUpdates() end
    for _, w in ipairs(marcas) do if not w:isDestroyed() then w:destroy() end end
    for _, w in ipairs(rotulos) do if not w:isDestroyed() then w:destroy() end end
    if mapa and not mapa:isDestroyed() and mapa:getLayout() then mapa:getLayout():enableUpdates() end
    marcas, rotulos = {}, {}
    usadas, usadosRot = 0, 0
end

local function marca(pos, cor, tam, borda, texto, dica)
    if usadas >= MAX_MARCAS then return nil end
    usadas = usadas + 1
    local w = marcas[usadas]
    if not w or w:isDestroyed() then
        w = g_ui.createWidget('CbMarca', mapa)
        marcas[usadas] = w
    end
    w:setSize({width = tam, height = tam})
    w:setBackgroundColor(cor)
    w:setBorderWidth(borda and 1 or 0)
    if borda then w:setBorderColor(borda) end
    if dica then w:setTooltip(dica) w:setPhantom(false) else w:removeTooltip() w:setPhantom(true) end
    mapa:centerInPosition(w, pos)
    if not w:isVisible() then w:show() end
    return w
end

-- numeros dos waypoints (pool proprio, como as marcas)
local function rotulo(pos, texto, cor)
    usadosRot = usadosRot + 1
    local w = rotulos[usadosRot]
    if not w or w:isDestroyed() then
        w = g_ui.createWidget('CbNumero', mapa)
        rotulos[usadosRot] = w
    end
    w:setText(texto)
    if #texto > 3 then w:resizeToText() end   -- CACA, REFIL, TEMPLO
    w:setColor(cor or '#ffffff')
    mapa:centerInPosition(w, pos)
    if not w:isVisible() then w:show() end
end

---------------------------------------------------------------- spawns do servidor
local spawnsPorBloco      -- [z][bx..','..by] = lista de {x, y, z, r, mons = {{nome, qtd}}}
local BLOCO = 64
local function dadosSpawns()
    if spawnsPorBloco then return true end
    if not BRT_SPAWNS and not _G.BRT_SPAWNS then pcall(dofile, 'dados_spawns') end
    local txt = BRT_SPAWNS or _G.BRT_SPAWNS
    if not txt then return false end
    spawnsPorBloco = {}
    for linha in txt:gmatch('[^\n]+') do
        local x, y, z, r, resto = linha:match('^(%d+) (%d+) (%d+) (%d+) (.+)$')
        if x then
            x, y, z, r = tonumber(x), tonumber(y), tonumber(z), tonumber(r)
            local mons = {}
            for nome, q in resto:gmatch('([^|]+)%*(%d+)') do mons[#mons + 1] = {nome, tonumber(q)} end
            local k = math.floor(x / BLOCO) .. ',' .. math.floor(y / BLOCO)
            spawnsPorBloco[z] = spawnsPorBloco[z] or {}
            spawnsPorBloco[z][k] = spawnsPorBloco[z][k] or {}
            table.insert(spawnsPorBloco[z][k], {x = x, y = y, z = z, r = r, mons = mons})
        end
    end
    return true
end
local function infoMonstro(nome)
    local t = BRT_MONSTROS or _G.BRT_MONSTROS
    return t and t[nome]
end

-- pontinhos entre dois pontos do mesmo andar
local function linha(a, b, cor, passo)
    local d = dist(a, b)
    if d <= 1 then return end
    passo = passo or 2
    for k = passo, d - 1, passo do
        marca({x = math.floor(a.x + (b.x - a.x) * k / d + 0.5), y = math.floor(a.y + (b.y - a.y) * k / d + 0.5), z = a.z}, cor, 2)
    end
end

local function passoPeloZoom()
    local z = mapa:getZoom()
    if z >= 2 then return 1 elseif z >= 0 then return 2 elseif z >= -1 then return 3 end
    return 5
end

local function desenharCaminho(lista, cor, z, passo)
    local ant
    for i, p in ipairs(lista) do
        if p.z == z then
            if ant and ant.z == z and dist(ant, p) <= 20 then linha(ant, p, cor .. "cc", passo) end
            marca(p, cor, 4)
        end
        ant = p
    end
end

local function desenharSpawns(z)
    if not mostrarSpawns or not dadosSpawns() then return end
    local w, h = mapa:getWidth(), mapa:getHeight()
    local a = mapa:getTilePosition({x = mapa:getX() + 2, y = mapa:getY() + 2})
    local b = mapa:getTilePosition({x = mapa:getX() + w - 2, y = mapa:getY() + h - 2})
    if not a or not b or not spawnsPorBloco[z] then return end
    local n = 0
    for bx = math.floor(a.x / BLOCO), math.floor(b.x / BLOCO) do
        for by = math.floor(a.y / BLOCO), math.floor(b.y / BLOCO) do
            for _, sp in ipairs(spawnsPorBloco[z][bx .. ',' .. by] or {}) do
                if sp.x >= a.x and sp.x <= b.x and sp.y >= a.y and sp.y <= b.y and n < 600 then
                    n = n + 1
                    local exp, partes = 0, {}
                    for _, m in ipairs(sp.mons) do
                        local inf = infoMonstro(m[1])
                        exp = math.max(exp, inf and inf[1] or 0)
                        partes[#partes + 1] = string.format('%s x%d%s', m[1], m[2], inf and string.format(' (%d xp, %d hp)', inf[1], inf[2]) or '')
                    end
                    local cor = exp >= 2000 and '#ff3030' or exp >= 700 and '#ff9a30' or exp >= 150 and '#ffe030' or '#9aff9a'
                    marca(sp, cor, 5, '#000000', nil, table.concat(partes, '\n'))
                end
            end
        end
    end
end

local function desenharProibidas(z)
    for _, ar in ipairs(P.proibidas or {}) do
        if ar.z == z then
            local passo = math.max(1, passoPeloZoom())
            local tam = 3 + math.max(0, mapa:getZoom()) * 2
            for x = ar.x1, ar.x2, passo do
                marca({x = x, y = ar.y1, z = z}, '#ff2020c0', tam)
                marca({x = x, y = ar.y2, z = z}, '#ff2020c0', tam)
            end
            for y = ar.y1, ar.y2, passo do
                marca({x = ar.x1, y = y, z = z}, '#ff2020c0', tam)
                marca({x = ar.x2, y = y, z = z}, '#ff2020c0', tam)
            end
            marca({x = math.floor((ar.x1 + ar.x2) / 2), y = math.floor((ar.y1 + ar.y2) / 2), z = z}, '#ff202080', 9, '#ff0000', nil,
                'Area proibida: o cavebot nao passa e os Alvos nao atacam aqui dentro (apague no modo apagar)')
        end
    end
    if proibindo and proibindo.z == z then
        local x1, x2 = math.min(proibindo.x1, proibindo.x2), math.max(proibindo.x1, proibindo.x2)
        local y1, y2 = math.min(proibindo.y1, proibindo.y2), math.max(proibindo.y1, proibindo.y2)
        for x = x1, x2 do marca({x = x, y = y1, z = z}, '#ff8080', 2) marca({x = x, y = y2, z = z}, '#ff8080', 2) end
        for y = y1, y2 do marca({x = x1, y = y, z = z}, '#ff8080', 2) marca({x = x2, y = y, z = z}, '#ff8080', 2) end
    end
end

-- cavebot do Assistente rodando: onde o personagem esta e para onde vai
local function desenharAoVivo(z)
    local cave = modules.brt_assistente and modules.brt_assistente.CAVE
    local e = cave and cave.estado and cave.estado()
    if not e or not e.ligado then return end
    local player = g_game.getLocalPlayer()
    if player then
        local pp = player:getPosition()
        if pp.z == z then marca(pp, '#00ffff', 11, '#000000', nil, 'Voce (cavebot rodando)') end
    end
    if e.destino and e.destino.z == z then
        marca(e.destino, '#ff00ff', 9, '#ffffff', nil, string.format('Indo para o passo %d/%d (%s)', e.indice or 0, e.total or 0, e.acao or ''))
    end
end

local function desenharEscadas(z)
    if not mostrarEscadas then return end
    local w, h = mapa:getWidth(), mapa:getHeight()
    local a = mapa:getTilePosition({x = mapa:getX() + 2, y = mapa:getY() + 2})
    local b = mapa:getTilePosition({x = mapa:getX() + w - 2, y = mapa:getY() + h - 2})
    if not a or not b then return end
    local lista = CAMINHO.passagensNaArea(z, a.x, a.y, b.x, b.y, 500)
    for _, p in ipairs(lista) do
        local cor
        if p.t == 'P' then cor = '#c08040'
        elseif p.t == 'T' then cor = COR.passagem
        elseif CAMINHO.SOBE[p.t] then cor = COR.sobe
        else cor = COR.desce end
        local tipo = ({D = 'desce', N = 'sobe', S = 'sobe', E = 'sobe', W = 'sobe', L = 'escada de mao (use)',
            R = 'buraco de corda', G = 'bueiro (use)', T = 'teleporte', P = 'porta'})[p.t]
        marca(p, cor, 6, CAMINHO.USAR[p.t] and '#ffffff' or '#000000', nil,
            string.format('%s (%d, %d, %d)', tipo or p.t, p.x, p.y, p.z))
    end
end

local desenharTudo

-- "Ver no mapa": volta da caca em destaque, inicio, onde compra e o templo de onde sai
function desenharDestaque(z)
    local h = destaque
    if not h then return end
    local wps = {}
    for _, w in ipairs(h.wps or {}) do wps[#wps + 1] = {x = w[1], y = w[2], z = w[3]} end
    if #wps > 1 then wps[#wps + 1] = wps[1] end
    desenharCaminho(wps, '#ff40ff', z, passoPeloZoom())
    local ini = wps[1] or {x = h.x, y = h.y, z = h.z}
    if ini.z == z then
        marca(ini, '#ff40ff', 14, '#ffffff', nil, 'Inicio da caca: ' .. (h.mons or ''))
        rotulo({x = ini.x, y = ini.y - 2, z = ini.z}, 'CACA', '#ff80ff')
    end
    if h.nz == z and h.nx then
        marca({x = h.nx, y = h.ny, z = h.nz}, COR.npc, 12, '#000000', nil, 'Refil: ' .. (h.npc or ''))
        rotulo({x = h.nx, y = h.ny - 2, z = h.nz}, 'REFIL', '#c8ff80')
    end
    local tp = h.templo and temploPos(h.templo)
    if tp and tp.z == z then
        marca(tp, '#ffffff', 12, '#2050ff', nil, 'Templo de ' .. h.templo .. ' (o Cacar sai daqui)')
        rotulo({x = tp.x, y = tp.y - 2, z = tp.z}, 'TEMPLO', '#ffffff')
    end
end

local function redesenhar()
    if not mapa then return end
    eventoRedesenho = nil
    -- cada marca nova recalcularia o layout inteiro do mapa (custo quadratico): pausa e
    -- recalcula uma vez so no fim
    local layout = mapa:getLayout()
    if layout then layout:disableUpdates() end
    usadas, usadosRot = 0, 0
    local ok, err = pcall(desenharTudo)
    for i = usadas + 1, #marcas do
        local w = marcas[i]
        if not w:isDestroyed() and w:isVisible() then w:hide() end
    end
    for i = usadosRot + 1, #rotulos do
        local w = rotulos[i]
        if not w:isDestroyed() and w:isVisible() then w:hide() end
    end
    if layout then layout:enableUpdates() layout:update() end
    if not ok then g_logger.warning('[brt_cavebot] desenho: ' .. tostring(err)) end
end

desenharTudo = function()
    local z = mapa:getCameraPosition().z
    zDesenhado = z
    local passo = passoPeloZoom()
    janela.ferramentas.andar:setText(tr('andar') .. ' ' .. z)

    -- refil calculado/desenhado
    if P.calc then
        desenharCaminho(P.calc.volta or {}, COR.volta, z, passo)
        desenharCaminho(P.calc.ida or {}, COR.ida, z, passo)
        for _, q in ipairs(P.calc.passagens or {}) do
            if q.z == z then marca(q, COR.passagem, 7, '#000000', nil, q.dica) end
        end
        if P.calc.npc and P.calc.npc.z == z then
            marca(P.calc.npc, COR.npc, 11, '#000000', nil, P.calc.npc.nome)
        end
    end
    for _, t in ipairs({'ida', 'volta'}) do
        for _, tr_ in ipairs(P.tracos[t]) do desenharCaminho(tr_, COR[t], z, passo) end
    end

    -- hunt
    if #P.wps == 0 then
        for _, tr_ in ipairs(P.tracos.hunt) do
            local ant
            for _, p in ipairs(tr_) do
                if p.z == z and (not ant or dist(ant, p) >= passo or ant.z ~= z) then marca(p, COR.risco, 3) ant = p end
            end
        end
    else
        local n = #P.wps
        for i, w in ipairs(P.wps) do
            local prox = P.wps[i % n + 1]
            if w.z == z and prox and prox.z == z and (i < n or n > 2) then
                linha(w, prox, (w.problema and COR.problema or COR.wp) .. '99', passo + 1)
            end
        end
        for i, w in ipairs(P.wps) do
            if w.z == z then
                local dica = string.format('Waypoint %d (%d, %d, %d)%s%s', i, w.x, w.y, w.z,
                    w.exato and ' - pisa exato' or '', w.acao and (' - ' .. w.acao) or '')
                if i == P.inicio then
                    marca(w, COR.inicio, 9, '#000000', nil, 'Inicio da hunt - ' .. dica)
                elseif w.exato or w.acao then
                    marca(w, COR.acao, 7, '#000000', nil, dica)
                else
                    marca(w, w.problema and COR.problema or COR.wp, 6, w.problema and '#ffffff' or nil, nil, dica)
                end
                if mapa:getZoom() >= 2 and n <= 400 then rotulo({x = w.x, y = w.y - 1, z = w.z}, tostring(i)) end
            end
        end
    end
    for _, m in ipairs(P.mw) do
        if m.z == z then marca(m, COR.mw, 8, '#ffffff', nil, string.format('Magic Wall (%d, %d, %d)', m.x, m.y, m.z)) end
    end
    desenharEscadas(z)
    desenharProibidas(z)
    desenharSpawns(z)
    desenharDestaque(z)
    desenharAoVivo(z)
end

local function pedirRedesenho()
    if eventoRedesenho then return end
    eventoRedesenho = scheduleEvent(redesenhar, 30)
end

---------------------------------------------------------------- conferencia
local function atualizarConferencia()
    if not janela then return end
    local L = {}
    local function add(cor, t) L[#L + 1] = '{' .. t .. ', ' .. cor .. '}\n' end
    local ok = true
    if #P.wps == 0 then
        if #P.tracos.hunt > 0 then add('#ffb000', '! gere os waypoints da hunt') else add('#ff6060', '! risque a hunt no mapa') end
        ok = false
    else
        local prob = 0
        for _, w in ipairs(P.wps) do if w.problema then prob = prob + 1 end end
        add('#80ff80', '+ ' .. #P.wps .. ' waypoints na hunt')
        if prob > 0 then add('#ff6060', '! ' .. prob .. ' waypoint(s) sem caminho (em vermelho)') ok = false end
    end
    if calculando then
        add('#ffd060', '... calculando o refil')
        ok = false
    elseif P.calc and P.calc.ida and #P.calc.ida > 0 then
        add('#80ff80', '+ refil: ' .. (P.calc.npc and P.calc.npc.nome or '?'))
        if P.calc.aviso then add('#ffb000', '! ' .. P.calc.aviso) end
    else
        add('#ff6060', '! refil sem caminho (veja o cartao Refil)')
        ok = false
    end
    if P.vender == 'book' then add('#c8c8ff', '+ loot seller book no fim da volta e antes de comprar') end
    if #P.mw > 0 then add('#c8a0ff', '+ ' .. #P.mw .. ' magic wall(s)') end
    if P.cube then
        if P.calc and P.calc.cidade and P.calc.cidade ~= '' then
            add('#c8c8ff', '+ emergencia: !cube ' .. P.calc.cidade)
        else
            add('#ffb000', '! !cube: o NPC do refil nao fica numa cidade do cube')
        end
    end
    local nome = nomeLimpo(janela.nome:getText())
    if nome == '' then
        add('#ff6060', '! digite o nome do cavebot')
        ok = false
    elseif g_resources.fileExists(PASTA .. '/' .. nome .. '.acoes.json') then
        add('#ffd060', '  vai substituir o cavebot ' .. nome)
    end
    if #(P.proibidas or {}) > 0 then add('#ff9090', '+ ' .. #P.proibidas .. ' area(s) proibida(s)') end
    if P.municao then
        if P.calc and P.calc.npc2 then add('#c8c8ff', '+ municao: ' .. P.calc.npc2.nome)
        else add('#ffb000', '! municao: sem caminho ate um NPC de municao') end
    end
    janela.cartaoConferencia.conferencia:setColoredText(table.concat(L))
    janela.cartaoConferencia.salvar:setEnabled(#P.wps >= 2 and not calculando and nome ~= '')
    return ok
end

---------------------------------------------------------------- hunt: risco e waypoints
-- passagem neste sqm que muda de andar (ou teleporta) e para onde leva
local function trocaEm(p)
    local pas = CAMINHO.passagemEm(p)
    if not pas or not pas.chega or pas.t == 'P' then return nil end
    if pas.chega.z == p.z and pas.t ~= 'T' then return nil end
    return pas
end

local function irPara(chega, pas)
    local cam = mapa:getCameraPosition()
    if pas.t == 'T' then
        mapa:setCameraPosition({x = chega.x, y = chega.y, z = chega.z})
    else
        -- so troca o andar (o mapa fica no mesmo lugar, o mouse continua em cima da chegada)
        mapa:setCameraPosition({x = cam.x, y = cam.y, z = chega.z})
    end
    local nome = ({D = 'desceu a escada', G = 'desceu pelo bueiro', L = 'subiu a escada de mao', R = 'subiu pela corda',
        T = 'passou pelo teleporte'})[pas.t] or (chega.z < pas.z and 'subiu a escada' or 'desceu')
    msg(string.format('Risco %s: andar %d. Continue riscando.', nome, chega.z))
end

local function adicionarPonto(pos)
    if not pos then return end
    local lista = P.tracos[trecho]
    local tr_ = lista[#lista]
    if not tr_ then return end
    local ult = tr_[#tr_]
    if ult and ult.x == pos.x and ult.y == pos.y and ult.z == pos.z then return end
    local total = 0
    for _, t in ipairs(lista) do total = total + #t end
    if total >= MAX_PONTOS then msg(tr('Limite de pontos atingido neste trecho.')) return end
    -- mouse rapido: completa os sqm entre o ultimo ponto e o atual
    local novos = {}
    if ult and ult.z == pos.z then
        local d = dist(ult, pos)
        for k = 1, d - 1 do
            novos[#novos + 1] = {x = math.floor(ult.x + (pos.x - ult.x) * k / d + 0.5), y = math.floor(ult.y + (pos.y - ult.y) * k / d + 0.5), z = pos.z}
        end
    end
    novos[#novos + 1] = copia(pos)
    for _, p in ipairs(novos) do
        tr_[#tr_ + 1] = p
        if chegada and (chegada.z ~= p.z or dist(chegada, p) >= 2) then chegada = nil end
        if autoAndar and riscando and not chegada then
            local pas = trocaEm(p)
            if pas then
                local c = copia(pas.chega)
                tr_[#tr_ + 1] = c
                chegada = c
                irPara(c, pas)
                return -- o resto dos pontos era do andar antigo
            end
        end
    end
end

local function dentroProibida(p)
    for _, ar in ipairs(P.proibidas or {}) do
        if p.z == ar.z and p.x >= ar.x1 and p.x <= ar.x2 and p.y >= ar.y1 and p.y <= ar.y2 then return true end
    end
    return false
end

local function validarWaypoints()
    for _, w in ipairs(P.wps) do w.problema = dentroProibida(w) or nil end
    local n = #P.wps
    for i = 1, n do
        local a, b = P.wps[i], P.wps[i % n + 1]
        if a.z == b.z and not a.acao and not a.teleporte and (i < n or n > 2) then
            if dist(a, b) > 35 or not CAMINHO.caminhar(a, b) then a.problema = true end
        end
    end
end

local calcularRefil

local function gerarWaypoints()
    local pts = {}
    for _, t in ipairs(P.tracos.hunt) do for _, p in ipairs(t) do pts[#pts + 1] = p end end
    if #pts < 2 then msg(tr('Risque a hunt no mapa primeiro (botao esquerdo, com "Riscando: HUNT").')) return end
    CAMINHO.carregar()
    guardarDesfazer()
    local esp = math.max(2, math.min(15, tonumber(janela.cartaoHunt:recursiveGetChildById('espacamento'):getText()) or 5))
    P.espaco = esp
    local wps = {}
    local avisos = 0
    local function add(p, extra)
        local w = copia(p)
        if extra then for k, v in pairs(extra) do w[k] = v end end
        wps[#wps + 1] = w
        return w
    end
    add(pts[1])
    for i = 2, #pts do
        local p, ant = pts[i], pts[i - 1]
        local ult = wps[#wps]
        local pasAnt = CAMINHO.passagemEm(ant)
        if pasAnt and pasAnt.t == 'T' and pasAnt.chega and pasAnt.chega.x == p.x and pasAnt.chega.y == p.y and pasAnt.chega.z == p.z then
            -- risco passou pelo teleporte: pisa nele e continua do outro lado
            if ult.x ~= ant.x or ult.y ~= ant.y or ult.z ~= ant.z then add(ant, {exato = true, teleporte = true})
            else ult.exato, ult.teleporte = true, true end
            add(p)
        elseif p.z ~= ant.z then
            -- o risco trocou de andar: waypoint em cima da escada/buraco mais perto
            local pas = CAMINHO.passagemParaAndar(ant, p.z, 6, p)
            if pas then
                local acao = ({L = 'escada', R = 'corda', G = 'bueiro'})[pas.t]
                add(pas, {acao = acao})
                if pas.chega then add(pas.chega) end
            else
                avisos = avisos + 1
                add(ant)
                add(p)
            end
        else
            local pas = CAMINHO.passagemEm(p)
            if pas and pas.t == 'P' then
                add(p, {acao = 'porta'})
            elseif dist(ult, p) >= esp or ult.z ~= p.z then
                add(p)
            end
        end
    end
    local ultimo = pts[#pts]
    if dist(wps[#wps], ultimo) >= 2 or wps[#wps].z ~= ultimo.z then add(ultimo) end
    P.wps = wps
    P.inicio = 1
    validarWaypoints()
    redesenhar()
    msg(string.format(('%d waypoints gerados.'), #wps) .. (avisos > 0 and (' ' .. avisos .. ' troca(s) de andar sem escada perto do risco.') or ''))
    calcularRefil()
end

local function waypointPerto(pos)
    local melhor, md
    for i, w in ipairs(P.wps) do
        if w.z == pos.z then
            local d = dist(w, pos)
            if d <= 1 and (not md or d < md) then melhor, md = i, d end
        end
    end
    return melhor
end

local function apagarEm(pos)
    local mudou = false
    for _, t in ipairs(TRECHOS) do
        for _, tr_ in ipairs(P.tracos[t]) do
            for i = #tr_, 1, -1 do
                if tr_[i].z == pos.z and dist(tr_[i], pos) <= 1 then table.remove(tr_, i) mudou = true end
            end
        end
    end
    for i = #P.wps, 1, -1 do
        local w = P.wps[i]
        if w.z == pos.z and dist(w, pos) <= 1 then
            table.remove(P.wps, i)
            if P.inicio > #P.wps then P.inicio = 1 end
            mudou = true
        end
    end
    for i = #P.mw, 1, -1 do
        if P.mw[i].z == pos.z and dist(P.mw[i], pos) <= 0 then table.remove(P.mw, i) mudou = true end
    end
    for i = #(P.proibidas or {}), 1, -1 do
        local ar = P.proibidas[i]
        if pos.z == ar.z and pos.x >= ar.x1 and pos.x <= ar.x2 and pos.y >= ar.y1 and pos.y <= ar.y2 then
            table.remove(P.proibidas, i) mudou = true
        end
    end
    if mudou then pedirRedesenho() end
    return mudou
end

local function alternarMW(pos)
    guardarDesfazer()
    for i, m in ipairs(P.mw) do
        if m.x == pos.x and m.y == pos.y and m.z == pos.z then table.remove(P.mw, i) redesenhar() atualizarConferencia() return end
    end
    P.mw[#P.mw + 1] = copia(pos)
    redesenhar()
    atualizarConferencia()
end

local function menuWaypoint(i, mousePos)
    local w = P.wps[i]
    if not w then return end
    local menu = g_ui.createWidget('PopupMenu')
    menu:setGameMenu(true)
    local function mudar(f) return function() guardarDesfazer() f() validarWaypoints() redesenhar() atualizarConferencia() end end
    menu:addOption(w.exato and tr('Nao pisar exato') or tr('Pisar exato neste sqm'), mudar(function() w.exato = not w.exato end))
    menu:addOption(tr('Comecar a hunt aqui'), mudar(function() P.inicio = i end))
    menu:addSeparator()
    menu:addOption(tr('Usar corda aqui'), mudar(function() w.acao = 'corda' end))
    menu:addOption(tr('Usar pa aqui'), mudar(function() w.acao = 'pa' end))
    menu:addOption(tr('Usar escada de mao / alavanca aqui'), mudar(function() w.acao = 'escada' end))
    menu:addOption(tr('Abrir porta aqui'), mudar(function() w.acao = 'porta' end))
    menu:addOption(tr('Falar algo aqui...'), function()
        local caixa
        caixa = displayGeneralBox(tr('Falar'), tr('O que o personagem fala ao chegar neste waypoint?'), {
            {text = tr('Ok'), callback = function()
                local t = caixa.edit and caixa.edit:getText() or ''
                caixa:destroy()
                t = t:gsub('[\r\n:]', ' '):sub(1, 60)
                if t ~= '' then guardarDesfazer() w.acao = 'falar:' .. t redesenhar() end
            end},
            {text = tr('Cancelar'), callback = function() caixa:destroy() end},
        })
        caixa.edit = g_ui.createWidget('TextEdit', caixa)
        caixa.edit:setWidth(220)
        caixa.edit:focus()
    end)
    menu:addSeparator()
    for _, sgs in ipairs({10, 20, 30, 60}) do
        menu:addOption(string.format('Esperar respawn aqui (%d s)', sgs), mudar(function() w.acao = 'esperar:' .. sgs end))
    end
    for _, n in ipairs({2, 3, 4, 5}) do
        menu:addOption(string.format('Puxar: so seguir com %d monstros juntos', n), mudar(function() w.acao = 'lure:' .. n end))
    end
    menu:addOption(tr('Usar uma magia aqui...'), function()
        local itens = {}
        for _, sp in pairs((SpellInfo and SpellInfo.Default) or {}) do
            if sp.brtCategoria == 'suporte' or sp.brtCategoria == 'ataque' then itens[#itens + 1] = sp end
        end
        table.sort(itens, function(a, b) return a.name < b.name end)
        local m2 = g_ui.createWidget('PopupMenu')
        m2:setGameMenu(true)
        for _, sp in ipairs(itens) do
            m2:addOption(sp.name .. ' (' .. sp.words .. ')', function() guardarDesfazer() w.acao = 'magia:' .. sp.words redesenhar() end)
        end
        m2:display(g_window.getMousePosition())
    end)
    if w.acao then menu:addOption(tr('Tirar a acao'), mudar(function() w.acao = nil end)) end
    menu:addSeparator()
    if i > 1 then menu:addOption(tr('Mover para antes (ordem)'), mudar(function() P.wps[i], P.wps[i - 1] = P.wps[i - 1], P.wps[i] end)) end
    if i < #P.wps then menu:addOption(tr('Mover para depois (ordem)'), mudar(function() P.wps[i], P.wps[i + 1] = P.wps[i + 1], P.wps[i] end)) end
    menu:addSeparator()
    menu:addOption(tr('Apagar este waypoint'), mudar(function()
        table.remove(P.wps, i)
        if P.inicio > #P.wps then P.inicio = 1 end
    end))
    menu:display(mousePos)
end

---------------------------------------------------------------- refil
local function pontosDoCaminho(res, esp)
    -- converte o caminho calculado em waypoints (a cada "esp" sqm e em cada passagem)
    local wps, pass = {}, {}
    local function add(p, extra)
        local w = copia(p)
        if extra then for k, v in pairs(extra) do w[k] = v end end
        wps[#wps + 1] = w
    end
    for _, t in ipairs(res.trechos) do
        if t.tipo == 'andar' then
            local n = #t.sqm
            for i, q in ipairs(t.sqm) do
                if i % esp == 0 or i == n then add(q) end
            end
        else
            local p = t.p
            local acao = ({L = 'escada', R = 'corda', G = 'bueiro', P = 'porta'})[p.t]
            if acao then
                add(t.de)  -- fica do lado
                add(p, {acao = acao, chega = t.chega})
                if p.t == 'P' then add(t.chega) end
            else
                add(p, {exato = true})
            end
            local tipo = ({D = 'desce', N = 'sobe', S = 'sobe', E = 'sobe', W = 'sobe', L = 'escada de mao', R = 'corda',
                G = 'bueiro', T = 'teleporte', P = 'porta'})[p.t] or p.t
            pass[#pass + 1] = {x = p.x, y = p.y, z = p.z, dica = string.format('%s (%d, %d, %d)', tipo, p.x, p.y, p.z)}
        end
    end
    return wps, pass
end

local function textoRefil(t, cor)
    if janela then janela.cartaoRefil.textoRefil:setColoredText('{' .. t .. ', ' .. (cor or '#c8c8c8') .. '}') end
end

local function opcoesRefil()
    local c = janela.cartaoRefil.refil
    c:clearOptions()
    c:addOption(tr('Mais perto (automatico)'), 'auto')
    for i, r in ipairs(BRTCB_DADOS.refil) do
        c:addOption(string.format('%s - %s (%d,%d,%d)', r.npc, (r.cidade ~= '' and r.cidade or '?'), r.x, r.y, r.z), i)
    end
    c:addOption(tr('Desenhar IDA e VOLTA (manual)'), 'manual')
end

local idCalculo = 0
calcularRefil = function()
    if not janela then return end
    P.calc = nil
    idCalculo = idCalculo + 1
    local meu = idCalculo
    CAMINHO.cancelar()
    if #P.wps == 0 then
        calculando = false
        textoRefil(tr('Gere os waypoints da hunt para calcular o refil.'))
        atualizarConferencia()
        redesenhar()
        return
    end
    local origem = P.wps[P.inicio] or P.wps[1]

    if P.refil == 'manual' then
        calculando = false
        local ida, volta = {}, {}
        for _, t in ipairs(P.tracos.ida) do for _, p in ipairs(t) do ida[#ida + 1] = p end end
        for _, t in ipairs(P.tracos.volta) do for _, p in ipairs(t) do volta[#volta + 1] = p end end
        if #ida < 2 or #volta < 2 then
            textoRefil(tr('Risque a IDA e a VOLTA (troque "Riscando" para IDA e depois VOLTA).'), '#ffb000')
        else
            local fim, npc, md = ida[#ida], nil, nil
            for _, r in ipairs(BRTCB_DADOS.refil) do
                if r.z == fim.z then
                    local d = dist(r, fim)
                    if not md or d < md then npc, md = r, d end
                end
            end
            local function amostra(l)
                local r = {}
                for i, p in ipairs(l) do if i == 1 or i == #l or i % 8 == 0 or p.z ~= l[i - 1].z then r[#r + 1] = copia(p) end end
                return r
            end
            P.calc = {ida = amostra(ida), volta = amostra(volta), passagens = {}, manual = true}
            if npc and md <= 8 then
                P.calc.npc = {x = npc.x, y = npc.y, z = npc.z, nome = npc.npc}
                P.calc.cidade = npc.cidade
                textoRefil(string.format(('Desenhado: compra com %s.'), npc.npc), '#80ff80')
            else
                P.calc.aviso = 'o fim da IDA nao esta perto de um NPC de potions'
                textoRefil(tr('Termine a IDA ao lado do NPC de potions (Dark Rodo ou Ntx Frontline).'), '#ffb000')
            end
        end
        redesenhar()
        atualizarConferencia()
        return
    end

    local candidatos = {}
    if P.refil == 'auto' then
        for _, r in ipairs(BRTCB_DADOS.refil) do candidatos[#candidatos + 1] = r end
        table.sort(candidatos, function(a, b)
            return dist(a, origem) + math.abs(a.z - origem.z) * 40 < dist(b, origem) + math.abs(b.z - origem.z) * 40
        end)
        while #candidatos > 4 do table.remove(candidatos) end
    else
        candidatos = {BRTCB_DADOS.refil[P.refil]}
    end
    calculando = true
    atualizarConferencia()
    local melhor
    local i = 0
    local function proximo()
        if meu ~= idCalculo or not janela then return end
        i = i + 1
        local r = candidatos[i]
        if not r then
            if not melhor then
                calculando = false
                textoRefil(tr('Nao achei caminho ate um NPC de refil. Escolha outro NPC ou desenhe a IDA e a VOLTA (manual).'), '#ff6060')
                atualizarConferencia()
                redesenhar()
                return
            end
            -- volta: do NPC ate o inicio da hunt (pode ser outro caminho: buraco nao se sobe)
            local function fazerVolta(inicioVolta, leg2, loja2)
                textoRefil(string.format(('Calculando a volta de %s...'), melhor.r.npc), '#ffd060')
                CAMINHO.buscar(inicioVolta, {origem}, function(volta)
                    if meu ~= idCalculo or not janela then return end
                    calculando = false
                    local esp = 10
                    local ida, pIda = pontosDoCaminho(melhor.res, esp)
                    P.calc = {ida = ida, passagens = pIda, npc = {x = melhor.r.x, y = melhor.r.y, z = melhor.r.z, nome = melhor.r.npc},
                        cidade = melhor.r.cidade, custo = melhor.res.custo, fim = melhor.res.fim}
                    if leg2 and loja2 then
                        P.calc.ate2 = pontosDoCaminho(leg2, 10)
                        P.calc.npc2 = {x = loja2.x, y = loja2.y, z = loja2.z, nome = loja2.npc}
                    end
                    if volta then
                        local v, pV = pontosDoCaminho(volta, esp)
                        P.calc.volta = v
                        for _, q in ipairs(pV) do P.calc.passagens[#P.calc.passagens + 1] = q end
                    else
                        P.calc.aviso = 'sem caminho de volta: risque a VOLTA'
                    end
                    local npas = #P.calc.passagens
                    textoRefil(string.format(('%s (%s): ida %d sqm%s.'), melhor.r.npc,
                        (melhor.r.cidade ~= '' and melhor.r.cidade or 'fora de cidade'), melhor.res.custo,
                        npas > 0 and (', ' .. npas .. ' passagem(ns)') or ''), '#80ff80')
                    -- !cube: caminho do templo da cidade ate o NPC
                    local cid
                    for _, c in ipairs(BRTCB_DADOS.cidades) do if c.nome == melhor.r.cidade then cid = c end end
                    if P.cube and cid then
                        CAMINHO.buscar({x = cid.x, y = cid.y, z = cid.z}, CAMINHO.pertoDe(melhor.r), function(rc)
                            if meu ~= idCalculo or not P.calc then return end
                            if rc then P.calc.doTemplo = pontosDoCaminho(rc, 10) end
                            atualizarConferencia()
                        end)
                    end
                    redesenhar()
                    atualizarConferencia()
                end)
            end
            -- municao: passa no NPC de municao mais perto do NPC de potions antes de voltar
            local lojas = modules.brt_assistente and modules.brt_assistente.BRT_LOJAS
            if P.municao and lojas then
                local loja2, md
                for _, l in ipairs(lojas) do
                    if l.tipo:find('muni') then
                        local d = dist(l, melhor.r) + math.abs(l.z - melhor.r.z) * 40
                        if not md or d < md then loja2, md = l, d end
                    end
                end
                if loja2 then
                    textoRefil(string.format('Calculando o caminho ate %s (municao)...', loja2.npc), '#ffd060')
                    CAMINHO.buscar(melhor.res.fim, CAMINHO.pertoDe(loja2), function(leg2)
                        if meu ~= idCalculo or not janela then return end
                        if leg2 then fazerVolta(leg2.fim, leg2, loja2) else fazerVolta(melhor.res.fim) end
                    end)
                    return
                end
            end
            fazerVolta(melhor.res.fim)
            return
        end
        textoRefil(string.format(('Calculando caminho ate %s (%d de %d)...'), r.npc, i, #candidatos), '#ffd060')
        CAMINHO.buscar(origem, CAMINHO.pertoDe(r), function(res)
            if meu ~= idCalculo then return end
            if res and (not melhor or res.custo < melhor.res.custo) then melhor = {res = res, r = r} end
            proximo()
        end)
    end
    proximo()
end

---------------------------------------------------------------- vBot
local function linhasWaypoint(L, w, mws, nativo)
    local function add(a, v) L[#L + 1] = a .. ':' .. v end
    local pos = w.x .. ',' .. w.y .. ',' .. w.z
    local acao = w.acao
    local esp, valor = (acao or ''):match('^(%a+):(.+)$')
    if esp == 'esperar' or esp == 'lure' or esp == 'magia' then
        add('goto', pos .. (w.exato and ',0' or ''))
        if nativo then add(esp, valor)
        elseif esp == 'esperar' then add('delay', tostring((tonumber(valor) or 20) * 1000))
        elseif esp == 'magia' then add('say', valor) end
        for _, m in ipairs(mws or {}) do add('usewith', MW_RUNA .. ',' .. m.x .. ',' .. m.y .. ',' .. m.z) end
        return
    end
    if acao == 'escada' or acao == 'bueiro' then
        add('use', pos)
    elseif acao == 'corda' then
        add('usewith', CORDA .. ',' .. pos)
    elseif acao == 'pa' then
        add('usewith', PA .. ',' .. pos)
    elseif acao == 'porta' then
        add('OpenDoors', pos)
        add('goto', pos .. ',0')
    elseif acao and acao:sub(1, 6) == 'falar:' then
        add('goto', pos .. (w.exato and ',0' or ''))
        add('say', acao:sub(7))
    else
        add('goto', pos .. (w.exato and ',0' or ''))
    end
    for _, m in ipairs(mws or {}) do add('usewith', MW_RUNA .. ',' .. m.x .. ',' .. m.y .. ',' .. m.z) end
end

function gerarScript(proj, nativo)
    proj = proj or P
    local L = {}
    local function add(a, v) L[#L + 1] = a .. ':' .. v end
    -- magic walls: entram depois do waypoint mais perto (mesmo andar, ate 7 sqm)
    local mwPorWp = {}
    for _, m in ipairs(proj.mw) do
        local melhor, md
        for i, w in ipairs(proj.wps) do
            if w.z == m.z then
                local d = dist(w, m)
                if d <= 7 and (not md or d < md) then melhor, md = i, d end
            end
        end
        if melhor then mwPorWp[melhor] = mwPorWp[melhor] or {} table.insert(mwPorWp[melhor], m) end
    end
    add('label', 'BRT_hunt')
    local n = #proj.wps
    for k = 0, n - 1 do
        local i = (proj.inicio - 1 + k) % n + 1
        linhasWaypoint(L, proj.wps[i], mwPorWp[i], nativo)
    end
    local c = proj.calc
    if c and c.ida and #c.ida > 0 then
        add('supplyCheck', 'BRT_hunt')
        add('label', 'BRT_refil')
        local cid
        for _, x in ipairs(BRTCB_DADOS.cidades) do if x.nome == c.cidade then cid = x end end
        if proj.cube and cid and c.doTemplo then
            add('say', '!cube ' .. cid.nome)
            add('delay', '4000')
            for _, w in ipairs(c.doTemplo) do linhasWaypoint(L, w, nil, nativo) end
        else
            for _, w in ipairs(c.ida) do linhasWaypoint(L, w, nil, nativo) end
        end
        if proj.vender == 'book' then add('use', LOOT_BOOK) add('delay', '1500') end
        if c.npc then add('BuySupplies', c.npc.nome) end
        -- segundo NPC (municao)
        if c.ate2 and c.npc2 then
            for _, w in ipairs(c.ate2) do linhasWaypoint(L, w, nil, nativo) end
            add('BuySupplies', c.npc2.nome)
        end
        for _, w in ipairs(c.volta or {}) do linhasWaypoint(L, w, nil, nativo) end
        if proj.vender == 'book' then add('use', LOOT_BOOK) add('delay', '1000') end
        add('gotolabel', 'BRT_hunt')
    else
        add('gotolabel', 'BRT_hunt')
    end
    return L
end

local function salvarProjeto(nome)
    pcall(g_resources.makeDir, PASTA) -- sempre cria: a pasta pode "existir" so na leitura (mods/ fica na raiz)
    P.nome = nome
    -- o refil calculado nao vai para o arquivo (e calculado de novo ao abrir)
    local copiaP = {}
    for k, v in pairs(P) do if k ~= 'calc' then copiaP[k] = v end end
    local okJ, texto = pcall(json.encode, copiaP)
    local ok = okJ and gravarArquivo(PASTA .. '/' .. nome .. '.json', texto)
    if not ok then g_logger.warning('[brt_cavebot] nao consegui salvar o projeto ' .. nome .. ': ' .. tostring(texto)) end
    return ok
end

local function usarVbot() return g_settings.getBoolean('brtUsarVbot', false) end

local function salvarECarregar()
    local nome = nomeLimpo(janela.nome:getText())
    if nome == '' then msg(tr('Digite o nome do cavebot.')) return end
    if #P.wps < 2 then msg(tr('Gere os waypoints da hunt primeiro.')) return end
    if not salvarProjeto(nome) then msg(tr('Nao consegui salvar o projeto.')) return end
    -- acoes para o cavebot do Assistente
    local L = gerarScript(P, true)
    local okJ, texto = pcall(json.encode, {acoes = L, proibidas = P.proibidas or {}, versao = 1})
    if not okJ or not gravarArquivo(PASTA .. '/' .. nome .. '.acoes.json', texto) then
        msg(tr('Nao consegui gravar o cavebot.')) return
    end
    -- vBot (so se ele estiver em uso no Assistente)
    local extra = ''
    local bot = usarVbot() and pastaBot()
    if bot then
        local dir = '/bot/' .. bot .. '/cavebot_configs'
        local arq = dir .. '/' .. nome .. '.cfg'
        local LV = gerarScript(P, false)
        if g_resources.fileExists(arq) then
            local antigo = g_resources.readFileContents(arq) or ''
            gravarArquivo(dir .. '/' .. nome .. '_backup.cfg', antigo)
            for linhaAnt in antigo:gmatch('[^\r\n]+') do
                if linhaAnt:sub(1, 7) == 'config:' or linhaAnt:sub(1, 11) == 'extensions:' then LV[#LV + 1] = linhaAnt end
            end
        end
        if gravarArquivo(arq, table.concat(LV, '\n') .. '\n') then extra = ' Tambem gravado no ' .. bot .. '.' end
    end
    -- ja deixa escolhido na aba Cavebot do Assistente
    local A = modules.brt_assistente
    pcall(function()
        if A and A.cfg and A.cfg.cave then
            A.cfg.cave.projeto = nome
            A.salvarCfg()
            if A.CAVE and A.CAVE.atualizar then A.CAVE.atualizar() end
        end
    end)
    msg(string.format('Salvo: %s (%d passos). No Assistente (Alt+B), aba Cavebot: confira os supplies e ligue.%s', nome, #L, extra))
    atualizarConferencia()
end

local function carregarProjeto(nome, arqCompleto)
    local arq = arqCompleto or (PASTA .. '/' .. nome .. '.json')
    if not g_resources.fileExists(arq) then return false end
    local ok, dados = pcall(function() return json.decode(g_resources.readFileContents(arq)) end)
    if not ok or type(dados) ~= 'table' or type(dados.tracos) ~= 'table' or type(dados.wps) ~= 'table' then
        msg(tr('Arquivo do cavebot invalido.'))
        return false
    end
    local np = novoProjeto()
    for k, v in pairs(dados) do np[k] = v end
    -- confere os tipos para um arquivo editado a mao nao quebrar o editor
    local function pos(p) return type(p) == 'table' and tonumber(p.x) and tonumber(p.y) and tonumber(p.z) end
    for _, t in ipairs(TRECHOS) do
        local limpos = {}
        for _, tr_ in ipairs(type(np.tracos[t]) == 'table' and np.tracos[t] or {}) do
            local l = {}
            for _, p in ipairs(type(tr_) == 'table' and tr_ or {}) do if pos(p) then l[#l + 1] = {x = p.x, y = p.y, z = p.z} end end
            if #l > 0 then limpos[#limpos + 1] = l end
        end
        np.tracos[t] = limpos
    end
    local wps = {}
    for _, w in ipairs(np.wps) do
        if pos(w) then wps[#wps + 1] = {x = w.x, y = w.y, z = w.z, exato = w.exato == true, teleporte = w.teleporte == true or nil,
            -- uma quebra de linha aqui viraria outra linha (outra acao) no arquivo do vBot
            acao = (type(w.acao) == 'string') and w.acao:gsub('[%c]', ' '):sub(1, 70) or nil} end
    end
    np.wps = wps
    local mw = {}
    for _, m in ipairs(type(np.mw) == 'table' and np.mw or {}) do if pos(m) then mw[#mw + 1] = {x = m.x, y = m.y, z = m.z} end end
    np.mw = mw
    local prb = {}
    for _, a in ipairs(type(np.proibidas) == 'table' and np.proibidas or {}) do
        if tonumber(a.x1) and tonumber(a.x2) and tonumber(a.y1) and tonumber(a.y2) and tonumber(a.z) then
            prb[#prb + 1] = {x1 = math.min(a.x1, a.x2), x2 = math.max(a.x1, a.x2), y1 = math.min(a.y1, a.y2), y2 = math.max(a.y1, a.y2), z = a.z}
        end
    end
    np.proibidas = prb
    np.municao = np.municao == true
    np.inicio = math.max(1, math.min(#wps, tonumber(np.inicio) or 1))
    np.calc = nil
    P = np
    desfazerPilha = {}
    janela.nome:setText(nome)
    janela.cartaoHunt:recursiveGetChildById('espacamento'):setText(tostring(P.espaco or 5))
    janela.cartaoOpcoes:recursiveGetChildById('cube'):setChecked(P.cube == true)
    janela.cartaoOpcoes:recursiveGetChildById('municao'):setChecked(P.municao == true)
    janela.cartaoOpcoes:recursiveGetChildById('vender'):setCurrentOptionByData(P.vender == 'nao' and 'nao' or 'book')
    local sel = P.refil
    janela.cartaoRefil.refil:setCurrentOptionByData(sel)
    validarWaypoints()
    local alvo = P.wps[P.inicio] or (P.tracos.hunt[1] and P.tracos.hunt[1][1])
    if alvo then mapa:setCameraPosition(alvo) end
    redesenhar()
    calcularRefil()
    msg(string.format(('Aberto: %s.'), nome))
    return true
end

local function listarSalvos()
    local r = {}
    if g_resources.directoryExists(PASTA) then
        for _, f in ipairs(g_resources.listDirectoryFiles(PASTA, false, false)) do
            local n = f:match('^(.+)%.json$')
            if n and not n:match('%.acoes$') then r[#r + 1] = n end
        end
    end
    table.sort(r)
    return r
end

-- rotas prontas: as que vem com o cliente (mods/brt_cavebot/prontas) e as salvas como pronta
local function listarProntas()
    local r = {}
    for _, dir in ipairs({'/mods/brt_cavebot/prontas', PASTA .. '/prontas'}) do
        if g_resources.directoryExists(dir) then
            for _, f in ipairs(g_resources.listDirectoryFiles(dir, false, false)) do
                local n = f:match('^(.+)%.json$')
                if n then r[#r + 1] = {nome = n, arq = dir .. '/' .. f} end
            end
        end
    end
    table.sort(r, function(a, b) return a.nome < b.nome end)
    return r
end

local function janelaAbrir()
    local w = g_ui.createWidget('CbAbrirJanela', rootWidget)
    for _, n in ipairs(listarSalvos()) do
        local it = g_ui.createWidget('CbAbrirItem', w.lista)
        it:setText(n)
        it.nome = n
        it.onDoubleClick = function() carregarProjeto(n) w:destroy() end
    end
    for _, pr in ipairs(listarProntas()) do
        local it = g_ui.createWidget('CbAbrirItem', w.lista)
        it:setText('[rota pronta] ' .. pr.nome)
        it.nome = pr.nome
        it.arq = pr.arq
        it:setColor('#9fd0ff')
        it.onDoubleClick = function() carregarProjeto(pr.nome, pr.arq) w:destroy() end
    end
    if w.lista:getChildCount() == 0 then
        local it = g_ui.createWidget('CbAbrirItem', w.lista)
        it:setText(tr('(nenhum cavebot salvo aqui ainda)'))
        it:setFocusable(false)
    end
    w.abrirBtn.onClick = function()
        local f = w.lista:getFocusedChild()
        if f and f.nome then carregarProjeto(f.nome, f.arq) end
        w:destroy()
    end
    w:raise()
    w:focus()
end

---------------------------------------------------------------- interface
local function atualizarBotoes()
    if not janela then return end
    local f = janela.ferramentas
    f.riscando:setText(tr('Riscando') .. ': ' .. NOME_TRECHO[trecho])
    f.riscando:setColor(COR[trecho == 'hunt' and 'risco' or trecho])
    f.modo:setText(tr('Modo') .. ': ' .. modo)
    f.escadas:setOn(mostrarEscadas)
    f.escadas:setColor(mostrarEscadas and '#ffffff' or '#888888')
    f.legenda:setColor(mostrarLegenda and '#ffffff' or '#888888')
    f.spawns:setColor(mostrarSpawns and '#ffd060' or '#888888')
    f.refazer:setEnabled(#refazerPilha > 0)
    f.autoAndar:setText(autoAndar and tr('Andar auto: ligado') or tr('Andar auto: desligado'))
    f.autoAndar:setColor(autoAndar and '#7dff8a' or '#888888')
    janela.moldura.legendaPainel:setVisible(mostrarLegenda)
    local mwb = janela.cartaoHunt:recursiveGetChildById('magicWall')
    mwb:setColor(modoMW and COR.mw or '#ffffff')
    mwb:setText(modoMW and tr('Magic Wall: ligado') or tr('Magic Wall (clique)'))
    local ajuda
    if modoMW then
        ajuda = tr('Clique no mapa para marcar/desmarcar Magic Wall | clique de novo no botao para sair')
    elseif modo == 'riscar' then
        ajuda = autoAndar and tr('Esquerdo = riscar (a escada troca o andar) | direito no ponto = menu | roda = zoom')
            or tr('Esquerdo = riscar | direito no ponto = menu/arrastar | roda = zoom, Ctrl+roda = andar')
    elseif modo == 'apagar' then
        ajuda = tr('Esquerdo = apagar onde passar (tambem areas proibidas) | roda = zoom, Ctrl+roda = andar')
    elseif modo == 'proibir' then
        ajuda = tr('Arraste um retangulo = area proibida (o cavebot nao entra, os Alvos nao atacam la)')
    else
        ajuda = tr('Arraste o mapa | direito no ponto = menu | roda = zoom, Ctrl+roda = andar')
    end
    janela.ajuda:setText(ajuda)
    janela.ajuda:setTooltip(ajuda)
end

local function montarLegenda()
    local lp = janela.moldura.legendaPainel
    lp:destroyChildren()
    for _, l in ipairs(LEGENDA) do
        local w = g_ui.createWidget('CbLegendaLinha', lp)
        w:setText(l[2])
        if l[1] == 'usar' then
            w.cor:setBackgroundColor('#00e5ff')
            w.cor:setBorderWidth(1)
            w.cor:setBorderColor('#ffffff')
        else
            w.cor:setBackgroundColor(COR[l[1]])
        end
    end
end

local function configurarMapa()
    mapa.autowalk = false
    mapa:setZoom(1)
    mapa.onMousePress = function(self, pos, button)
        local tp = self:getTilePosition(pos)
        if button == MouseLeftButton then
            if not tp then return true end
            if modoMW then alternarMW(tp) return true end
            if modo == 'riscar' then
                guardarDesfazer()
                riscando = true
                table.insert(P.tracos[trecho], {})
                if trecho == 'hunt' and #P.wps > 0 then P.wps = {} P.calc = nil end
                adicionarPonto(tp)
                pedirRedesenho()
                return true
            elseif modo == 'apagar' then
                guardarDesfazer()
                apagando = true
                apagarEm(tp)
                return true
            elseif modo == 'proibir' then
                proibindo = {x1 = tp.x, y1 = tp.y, x2 = tp.x, y2 = tp.y, z = tp.z}
                pedirRedesenho()
                return true
            end
            return UIMinimap.onMousePress(self, pos, button)
        elseif button == MouseRightButton then
            local i = tp and waypointPerto(tp)
            if i then
                arrastando = {i = i, moveu = false, inicio = pos}
            end
            return true
        end
        return true
    end
    mapa.onMouseMove = function(self, pos, offset)
        local tp = self:getTilePosition(pos)
        if tp then janela.moldura.coordenada:setText(string.format('%d, %d, %d', tp.x, tp.y, tp.z)) end
        if riscando and tp then adicionarPonto(tp) pedirRedesenho() return true end
        if proibindo and tp and tp.z == proibindo.z then proibindo.x2, proibindo.y2 = tp.x, tp.y pedirRedesenho() return true end
        if apagando and tp then apagarEm(tp) return true end
        if arrastando and tp then
            local w = P.wps[arrastando.i]
            if w and (w.x ~= tp.x or w.y ~= tp.y) then
                if not arrastando.moveu then guardarDesfazer() end
                arrastando.moveu = true
                w.x, w.y = tp.x, tp.y
                pedirRedesenho()
            end
            return true
        end
        return false
    end
    mapa.onMouseRelease = function(self, pos, button)
        if proibindo then
            local a = proibindo
            proibindo = nil
            guardarDesfazer()
            P.proibidas = P.proibidas or {}
            table.insert(P.proibidas, {x1 = math.min(a.x1, a.x2), x2 = math.max(a.x1, a.x2), y1 = math.min(a.y1, a.y2), y2 = math.max(a.y1, a.y2), z = a.z})
            validarWaypoints()
            redesenhar()
            atualizarConferencia()
            msg('Area proibida marcada (o cavebot nao entra e os Alvos nao atacam la). Apague no modo apagar.')
            return true
        end
        if riscando then
            riscando = false
            chegada = nil
            local lista = P.tracos[trecho]
            if lista[#lista] and #lista[#lista] == 0 then table.remove(lista) end
            if trecho ~= 'hunt' and P.refil == 'manual' then calcularRefil() end
            pedirRedesenho()
            atualizarConferencia()
            return true
        end
        if apagando then
            apagando = false
            validarWaypoints()
            atualizarConferencia()
            return true
        end
        if arrastando then
            local a = arrastando
            arrastando = nil
            if a.moveu then
                validarWaypoints()
                redesenhar()
                if a.i == P.inicio then calcularRefil() end
                atualizarConferencia()
            else
                menuWaypoint(a.i, pos)
            end
            return true
        end
        return true -- nunca anda com o personagem ao clicar neste mapa
    end
    mapa.onDragEnter = function(self, pos)
        if modo ~= 'mover' or modoMW then return false end
        return UIMinimap.onDragEnter(self, pos)
    end
    mapa.onCameraPositionChange = function(self, novo, antigo)
        if not zDesenhado or novo.z ~= zDesenhado then
            redesenhar()
        elseif mostrarEscadas then
            if eventoEscadas then removeEvent(eventoEscadas) end
            eventoEscadas = scheduleEvent(function() eventoEscadas = nil redesenhar() end, 250)
        end
    end
    mapa.onZoomChange = function(self, zoom)
        UIMinimap.onZoomChange(self, zoom)
        pedirRedesenho()
    end
end

local function criarJanela()
    janela = g_ui.createWidget('CbJanela', rootWidget)
    janela:hide()
    -- atalhos para os widgets que ficam dentro do painel rolavel
    for _, id in ipairs({'cartaoHunt', 'cartaoRefil', 'cartaoOpcoes', 'cartaoConferencia', 'rodape'}) do
        janela[id] = janela:recursiveGetChildById(id)
    end
    janela.cartaoRefil.refil = janela.cartaoRefil:getChildById('refil')
    janela.cartaoRefil.textoRefil = janela.cartaoRefil:getChildById('textoRefil')
    janela.cartaoConferencia.conferencia = janela.cartaoConferencia:getChildById('conferencia')
    janela.cartaoConferencia.salvar = janela.cartaoConferencia:getChildById('salvar')
    mapa = janela.moldura.mapa
    P = P or novoProjeto()
    P.proibidas = P.proibidas or {}
    local f = janela.ferramentas
    -- botoes da segunda linha da barra ficam acessiveis pelo mesmo nome
    for _, id in ipairs({'escadas', 'legenda', 'subir', 'andar', 'descer', 'spawns', 'hunts'}) do f[id] = janela:recursiveGetChildById(id) end
    f.riscando.onClick = function()
        for i, t in ipairs(TRECHOS) do if t == trecho then trecho = TRECHOS[i % #TRECHOS + 1] break end end
        if trecho ~= 'hunt' and P.refil ~= 'manual' then
            msg(tr('Para usar a IDA/VOLTA desenhada, escolha "Desenhar IDA e VOLTA (manual)" no cartao Refil.'))
        end
        atualizarBotoes()
    end
    f.modo.onClick = function()
        for i, m in ipairs(MODOS) do if m == modo then modo = MODOS[i % #MODOS + 1] break end end
        modoMW = false
        atualizarBotoes()
    end
    f.refazer.onClick = function()
        if riscando or apagando or arrastando then return end
        local prox = table.remove(refazerPilha)
        if not prox then msg(tr('Nada para refazer.')) return end
        local atual = estadoAtual()
        if atual then desfazerPilha[#desfazerPilha + 1] = atual end
        local ok, d = pcall(json.decode, prox)
        if ok and type(d) == 'table' then
            P = d
            P.calc = nil
            P.proibidas = P.proibidas or {}
            validarWaypoints()
            redesenhar()
            calcularRefil()
        end
        atualizarBotoes()
    end
    f.spawns.onClick = function()
        mostrarSpawns = not mostrarSpawns
        if mostrarSpawns and not dadosSpawns() then mostrarSpawns = false msg('Sem dados de spawns (dados_spawns.lua).') end
        atualizarBotoes() redesenhar()
    end
    f.hunts.onClick = function() janelaHunts() end
    f.desfazer.onClick = function()
        if riscando or apagando or arrastando then return end
        local ult = table.remove(desfazerPilha)
        if not ult then msg(tr('Nada para desfazer.')) return end
        local atual = estadoAtual()
        if atual then refazerPilha[#refazerPilha + 1] = atual end
        local ok, d = pcall(json.decode, ult)
        if ok and type(d) == 'table' then
            P = d
            P.calc = nil
            P.proibidas = P.proibidas or {}
            validarWaypoints()
            redesenhar()
            calcularRefil()
        end
        atualizarBotoes()
    end
    f.emMim.onClick = function()
        local pl = g_game.getLocalPlayer()
        if pl then mapa:setCameraPosition(pl:getPosition()) redesenhar() end
    end
    f.escadas.onClick = function() mostrarEscadas = not mostrarEscadas atualizarBotoes() redesenhar() end
    f.legenda.onClick = function() mostrarLegenda = not mostrarLegenda atualizarBotoes() end
    f.autoAndar.onClick = function()
        autoAndar = not autoAndar
        g_settings.set('brtCavebotAutoAndar', autoAndar)
        atualizarBotoes()
    end
    f.subir.onClick = function() mapa:floorUp(1) end
    f.descer.onClick = function() mapa:floorDown(1) end
    janela.abrir.onClick = janelaAbrir
    janela.novo.onClick = function()
        guardarDesfazer()
        local esp = P.espaco
        P = novoProjeto()
        P.espaco = esp
        janela.nome:setText('')
        calcularRefil()
        redesenhar()
        atualizarConferencia()
    end
    janela.fechar.onClick = fechar
    -- Ctrl+Z desfaz (so com a janela do editor em foco)
    g_keyboard.bindKeyDown('Ctrl+Z', function() if janela and janela:isVisible() then f.desfazer.onClick() end end, janela)
    g_keyboard.bindKeyDown('Ctrl+Y', function() if janela and janela:isVisible() then f.refazer.onClick() end end, janela)
    g_keyboard.bindKeyDown('Escape', function() if janela and janela:isVisible() then fechar() end end, janela)
    janela.nome.onTextChange = function() atualizarConferencia() end

    local ch = janela.cartaoHunt
    ch:recursiveGetChildById('espacamento'):setText(tostring(P.espaco))
    ch:recursiveGetChildById('gerar').onClick = gerarWaypoints
    ch:recursiveGetChildById('testar').onClick = function() testarRota() end
    ch:recursiveGetChildById('pronta').onClick = function()
        local nome = nomeLimpo(janela.nome:getText())
        if nome == '' or #P.wps < 2 then msg('Digite o nome e gere os waypoints antes.') return end
        pcall(g_resources.makeDir, PASTA .. '/prontas') -- sempre cria: a pasta pode "existir" so na leitura (mods/ fica na raiz)
        local copiaP = {}
        for k, v in pairs(P) do if k ~= 'calc' then copiaP[k] = v end end
        local ok, texto = pcall(json.encode, copiaP)
        if ok and gravarArquivo(PASTA .. '/prontas/' .. nome .. '.json', texto) then
            msg('Rota pronta salva: ' .. g_resources.getWriteDir() .. 'brt_cavebot/prontas/' .. nome .. '.json (copie para mods/brt_cavebot/prontas no cliente para todos terem).')
        end
    end
    ch:recursiveGetChildById('magicWall').onClick = function() modoMW = not modoMW atualizarBotoes() end
    ch:recursiveGetChildById('limpar').onClick = function()
        guardarDesfazer()
        P.tracos = {hunt = {}, ida = {}, volta = {}}
        P.wps, P.mw, P.inicio = {}, {}, 1
        calcularRefil()
        redesenhar()
        atualizarConferencia()
    end

    opcoesRefil()
    janela.cartaoRefil.refil.onOptionChange = function(_, _, data)
        P.refil = data
        calcularRefil()
    end
    local vender = janela.cartaoOpcoes:recursiveGetChildById('vender')
    vender:addOption(tr('Loot seller book'), 'book')
    vender:addOption(tr('Nao vender'), 'nao')
    vender.onOptionChange = function(_, _, data) P.vender = data atualizarConferencia() end
    local mun = janela.cartaoOpcoes:recursiveGetChildById('municao')
    mun.onCheckChange = function(_, v)
        if P.municao == v then return end
        P.municao = v
        calcularRefil()
    end
    local cube = janela.cartaoOpcoes:recursiveGetChildById('cube')
    cube.onCheckChange = function(_, v)
        P.cube = v
        if v and P.calc and P.calc.npc and not P.calc.doTemplo then calcularRefil() end
        atualizarConferencia()
    end
    janela.cartaoConferencia.salvar.onClick = salvarECarregar
    janela.rodape:setText(tr('Risque a hunt no mapa (botao esquerdo) e clique em Gerar waypoints, ou digite o nome de um cavebot e clique em Abrir.'))
    montarLegenda()
    configurarMapa()
    atualizarBotoes()
    textoRefil(tr('Gere os waypoints da hunt para calcular o refil.'))
    atualizarConferencia()
end

local function tamanhoJanela()
    local r = rootWidget:getSize()
    janela:setSize({width = math.max(900, math.min(1500, r.width - 40)), height = math.max(600, math.min(1000, r.height - 40))})
end

local voltarAoBot = false

-- origem = 'bot' quando aberto pelo Assistente: ao fechar, volta para a aba Cavebot dele
function abrir(origem, projeto)
    if not g_game.isOnline() then return end
    voltarAoBot = (origem == 'bot')
    if not janela then criarJanela() end
    CAMINHO.carregar()
    tamanhoJanela()
    janela:show()
    janela:raise()
    janela:focus()
    if not zDesenhado then
        local pl = g_game.getLocalPlayer()
        if pl then mapa:setCameraPosition(pl:getPosition()) end
    end
    redesenhar()
    if botao then botao:setOn(true) end
    if projeto and projeto ~= '' and (not P or P.nome ~= projeto) then carregarProjeto(projeto) end
    -- cavebot do Assistente rodando: redesenha 1x por segundo para mostrar onde o personagem esta
    if eventoAoVivo then removeEvent(eventoAoVivo) end
    eventoAoVivo = cycleEvent(function()
        if not janela or not janela:isVisible() then return end
        local cave = modules.brt_assistente and modules.brt_assistente.CAVE
        if cave and cave.ligado and cave.ligado() and not riscando and not apagando and not proibindo then redesenhar() end
    end, 1000)
end

function fechar()
    if eventoAoVivo then removeEvent(eventoAoVivo) eventoAoVivo = nil end
    local estavaAberta = janela and janela:isVisible()
    if janela then janela:hide() end
    CAMINHO.cancelar()
    riscando, apagando, arrastando = nil, nil, nil
    if botao then botao:setOn(false) end
    if estavaAberta and voltarAoBot and modules.brt_assistente and modules.brt_assistente.abrirAba then
        voltarAoBot = false
        modules.brt_assistente.abrirAba('Cavebot')
    end
end

function alternar()
    if janela and janela:isVisible() then fechar() else abrir() end
end

local function destruirJanela()
    if eventoAoVivo then removeEvent(eventoAoVivo) eventoAoVivo = nil end
    proibindo = nil
    CAMINHO.cancelar()
    if eventoRedesenho then removeEvent(eventoRedesenho) eventoRedesenho = nil end
    if eventoEscadas then removeEvent(eventoEscadas) eventoEscadas = nil end
    limparMarcas()
    destaque = nil
    if botaoVoltarLista and not botaoVoltarLista:isDestroyed() then botaoVoltarLista:destroy() end
    botaoVoltarLista = nil
    if janela then janela:destroy() end
    janela, mapa, zDesenhado = nil, nil, nil
    riscando, apagando, arrastando, calculando = nil, nil, nil, false
end

local fecharHunts
local function aoSair()
    destruirJanela()
    if fecharHunts then fecharHunts() end
end

---------------------------------------------------------------- testar rota
function testarRota()
    if #P.wps < 2 then msg('Gere os waypoints primeiro.') return end
    CAMINHO.carregar()
    validarWaypoints()
    local total, semCaminho = 0, 0
    local n = #P.wps
    for i = 1, n do
        local a, b = P.wps[i], P.wps[i % n + 1]
        if a.z == b.z then
            local dirs = (not a.teleporte) and CAMINHO.caminhar(a, b)
            if dirs then total = total + #dirs
            elseif not a.teleporte and not a.acao then semCaminho = semCaminho + 1 total = total + dist(a, b) end
        else
            total = total + 1
        end
    end
    local refil = 0
    for _, l in ipairs({(P.calc and P.calc.ida) or {}, (P.calc and P.calc.volta) or {}, (P.calc and P.calc.ate2) or {}}) do
        for i = 2, #l do refil = refil + dist(l[i - 1], l[i]) end
    end
    local player = g_game.getLocalPlayer()
    local vel = player and player:getSpeed() or 220
    -- tempo aproximado por sqm no 8.60 (chao comum) e uma folga de 60% para lutar/lootear
    local msPorSqm = math.max(120, 1000 * 150 / math.max(vel, 50))
    local minutos = total * msPorSqm / 60000
    local txt = string.format('Volta da hunt: ~%d sqm, ~%.1f min andando (~%.1f min com as lutas). Refil (ida+volta): ~%d sqm, ~%.1f min.',
        total, minutos, minutos * 1.6, refil, refil * msPorSqm / 60000)
    if semCaminho > 0 then txt = txt .. string.format(' ATENCAO: %d trecho(s) sem caminho (em vermelho no mapa).', semCaminho) end
    redesenhar()
    atualizarConferencia()
    msg(txt)
end

---------------------------------------------------------------- sugerir hunts (spawns do servidor com rota real ate o refil)
-- dados_hunts.lua e gerado do automap + passagens: so entram areas com caminho de verdade (andando,
-- escadas, buracos, cordas, portas e teleportes) ate um NPC de refil e de volta.
local hunts
local function dadosHunts()
    if hunts then return hunts end
    -- cacas prontas (com a volta de caca e o refil ja gerados): preferidas
    if not BRT_CACAS and not _G.BRT_CACAS then pcall(dofile, 'dados_cacas') end
    local cc = BRT_CACAS or _G.BRT_CACAS
    if cc then
        hunts = {}
        for _, h in ipairs(cc) do hunts[#hunts + 1] = h end
        return hunts
    end
    if not BRT_HUNTS and not _G.BRT_HUNTS then pcall(dofile, 'dados_hunts') end
    local t = BRT_HUNTS or _G.BRT_HUNTS
    if not t then return nil end
    hunts = {}
    for _, h in ipairs(t) do
        hunts[#hunts + 1] = {x = h[1], y = h[2], z = h[3], exp = h[4], lvl = h[5], npc = h[6], cidade = h[7],
            ida = h[8], volta = h[9], mons = h[10], nx = h[11], ny = h[12], nz = h[13]}
    end
    return hunts
end

-- viagens prontas entre templos (a pe e de barco) e posicoes dos templos (dados_viagens.lua)
function viagens()
    if not BRT_VIAGENS and not _G.BRT_VIAGENS then pcall(dofile, 'dados_viagens') end
    return BRT_VIAGENS or _G.BRT_VIAGENS, BRT_TEMPLOS or _G.BRT_TEMPLOS
end

-- rota templo -> NPC que compra loot -> templo (dados_viagens.lua)
function vendas()
    viagens()
    return BRT_VENDA or _G.BRT_VENDA
end

function temploPos(nome)
    local _, t = viagens()
    for _, x in ipairs(t or {}) do if x[1] == nome then return {x = x[2], y = x[3], z = x[4]} end end
    return nil
end

local ORDENS = {{'Mais XP por volta', 'xp'}, {'Mais perto do refil', 'perto'}, {'Level mais baixo', 'lvl'}}
local janelaH
fecharHunts = function()
    if janelaH and not janelaH:isDestroyed() then janelaH:destroy() end
    janelaH = nil
    if botaoVoltarLista and not botaoVoltarLista:isDestroyed() then botaoVoltarLista:destroy() end
    botaoVoltarLista = nil
end
function janelaHunts()
    if janelaH and not janelaH:isDestroyed() then janelaH:destroy() janelaH = nil return end
    local hs = dadosHunts()
    if not hs then msg('Sem os dados de hunts (dados_hunts.lua).') return end
    janelaH = g_ui.createWidget('CbHuntsJanela', rootWidget)
    local pl = g_game.getLocalPlayer()
    janelaH.nivel:setText(tostring(pl and pl:getLevel() or 8))
    for _, o in ipairs(ORDENS) do janelaH.ordem:addOption(o[1], o[2]) end
    local lista = janelaH.lista
    -- grava a caca pronta como um cavebot normal (aparece em Abrir e na aba Cavebot; da para editar)
    local function gravarCaca(h)
        local nome = nomeLimpo('caca_' .. ((h.nomes or h.mons or ''):match('^[^|,]+') or 'hunt'):lower():gsub('%d+x ', ''):gsub(' ', '') .. '_' .. (h.id or ''))
        pcall(g_resources.makeDir, PASTA) -- sempre cria: a pasta pode "existir" so na leitura (mods/ fica na raiz)
        local wps = {}
        for _, w in ipairs(h.wps or {}) do wps[#wps + 1] = {x = w[1], y = w[2], z = w[3]} end
        local refil = 'auto'
        for i, r in ipairs(BRTCB_DADOS.refil or {}) do if r.x == h.nx and r.y == h.ny and r.z == h.nz then refil = i break end end
        local proj = {nome = nome, espaco = 6, tracos = {hunt = {}, ida = {}, volta = {}}, wps = wps, inicio = 1, mw = {},
            proibidas = {}, refil = refil, vender = 'book', cube = false, municao = false}
        local ok1 = gravarArquivo(PASTA .. '/' .. nome .. '.json', json.encode(proj))
        local ok2 = gravarArquivo(PASTA .. '/' .. nome .. '.acoes.json', json.encode({acoes = h.acoes, proibidas = {}, versao = 1, templo = h.templo}))
        if not ok1 or not ok2 then msg('Nao consegui gravar a caca.') return nil end
        return nome
    end
    local function irPara(h, comecar)
        if not janela or not janela:isVisible() then abrir() end
        mapa:setCameraPosition({x = h.x, y = h.y, z = h.z})
        mostrarSpawns = true
        if not comecar then
            -- mostra a caca de perto, com a volta, o NPC e o templo marcados; esconde a lista para ver o mapa
            destaque = h
            if mapa:getZoom() < 3 then pcall(function() mapa:setZoom(3) end) end
            local wp = h.wps and h.wps[1]
            if wp then mapa:setCameraPosition({x = wp[1], y = wp[2], z = wp[3]}) end
            local mm = modules.game_minimap and modules.game_minimap.getMiniMapUi and modules.game_minimap.getMiniMapUi()
            if mm then
                pcall(function()
                    local p = wp and {x = wp[1], y = wp[2], z = wp[3]} or {x = h.x, y = h.y, z = h.z}
                    if not mm:getFlag(p) then mm:addFlag(p, 9, 'Caca: ' .. (h.mons or ''), true) end
                    local tp = h.templo and temploPos(h.templo)
                    if tp and not mm:getFlag(tp) then mm:addFlag(tp, 9, 'Templo de ' .. h.templo .. ' (o Cacar sai daqui)', true) end
                end)
            end
            msg(string.format('Caca em %d, %d, %d (andar %d)%s. Marcada aqui e no minimapa do jogo.', wp and wp[1] or h.x, wp and wp[2] or h.y,
                wp and wp[3] or h.z, wp and wp[3] or h.z, h.templo and (' - o Cacar sai do templo de ' .. h.templo) or ''))
            if janelaH and not janelaH:isDestroyed() then
                janelaH:hide()
                if botaoVoltarLista and not botaoVoltarLista:isDestroyed() then botaoVoltarLista:destroy() end
                botaoVoltarLista = g_ui.createWidget('Button', janela)
                botaoVoltarLista:setText('<< Voltar para a lista de cacas')
                botaoVoltarLista:setWidth(230)
                botaoVoltarLista:setColor('#ffd060')
                botaoVoltarLista:addAnchor(AnchorTop, 'parent', AnchorTop)
                botaoVoltarLista:addAnchor(AnchorHorizontalCenter, 'parent', AnchorHorizontalCenter)
                botaoVoltarLista:setMarginTop(108)
                botaoVoltarLista.onClick = function(b)
                    if janelaH and not janelaH:isDestroyed() then janelaH:show() janelaH:raise() janelaH:focus() end
                    b:destroy()
                    botaoVoltarLista = nil
                end
            end
        else
            destaque = nil
        end
        if comecar then
            guardarDesfazer()
            local esp = P.espaco
            P = novoProjeto()
            P.espaco = esp
            janela.nome:setText('')
            -- ja escolhe o NPC de refil da rota calculada
            for i, r in ipairs(BRTCB_DADOS.refil or {}) do
                if r.x == h.nx and r.y == h.ny and r.z == h.nz then P.refil = i janela.cartaoRefil.refil:setCurrentOptionByData(i) break end
            end
            calcularRefil()
            msg(string.format('Hunt nova em %s: risque a volta passando pelos spawns (pontos coloridos) e clique em Gerar waypoints. Refil: %s.',
                h.mons, h.npc))
            janelaH:destroy() janelaH = nil
        end
        atualizarBotoes()
        redesenhar()
        janela:raise()
        if janelaH then janelaH:raise() end
    end
    local function preencher()
        lista:destroyChildren()
        local filtro = janelaH.busca:getText():lower()
        local lv = tonumber(janelaH.nivel:getText()) or 999
        local soMeu = janelaH.soMeu:isChecked()
        local souVip = janelaH.souVip:isChecked()
        local sel, escondidasVip = {}, 0
        for _, h in ipairs(hs) do
            local ok = true
            if soMeu then ok = h.lvl <= lv + 15 and h.lvl >= lv * 0.35 end
            if ok and h.vip and not souVip then ok = false escondidasVip = escondidasVip + 1 end
            if ok and filtro ~= '' then ok = h.mons:lower():find(filtro, 1, true) ~= nil end
            if ok then sel[#sel + 1] = h end
        end
        local ordem = janelaH.ordem:getCurrentOption() and janelaH.ordem:getCurrentOption().data or 'xp'
        table.sort(sel, function(a, b)
            if ordem == 'perto' then return a.ida + a.volta < b.ida + b.volta end
            if ordem == 'lvl' then if a.lvl ~= b.lvl then return a.lvl < b.lvl end return a.exp > b.exp end
            return a.exp > b.exp
        end)
        for i = 1, math.min(60, #sel) do
            local h = sel[i]
            local c = g_ui.createWidget('CbHuntCartao', lista)
            local dif = h.lvl - lv
            local cor = dif <= -30 and '#4caf50' or dif <= 0 and '#8bc34a' or dif <= 10 and '#e0b030' or '#e05040'
            c.nivel:setText(tostring(h.lvl))
            c.nivel:setBackgroundColor(cor)
            c.nivel:setTooltip('Level sugerido (monstro mais forte da caca e do caminho ate o NPC e o templo)')
            c.monstros:setText(h.mons)
            local function mil(n) return tostring(n):reverse():gsub('(%d%d%d)', '%1.'):reverse():gsub('^%.', '') end
            c.info:setText(string.format('%s%s  |  %s  |  ~%s xp/volta%s', h.vip and '[VIP] ' or '',
                h.templo and ('sai do templo de ' .. h.templo) or 'sem saida do templo (ilha)',
                'refil ' .. h.npc .. ' a ' .. h.ida .. ' sqm', mil(h.exp), h.porta and '  |  porta' or ''))
            if h.vip then c.info:setColor('#ffd060') end
            c:setTooltip(string.format('Area em %d, %d, %d (andar %d)\n%s\nRefil no NPC %s%s\nRota real: %d sqm da hunt ate o NPC e %d sqm de volta\n~%s xp por volta\nMonstros: %s%s',
                h.x, h.y, h.z, h.z,
                h.templo and string.format('O Cacar sai do templo de %s (%d sqm ate o NPC, compra e vai para a caca). De outro templo ele viaja ate la (a pe ou de barco).', h.templo, h.tpassos or 0)
                    or 'Sem saida andando do templo (ilha sem barco ate la): leve o personagem para perto da caca.',
                h.npc, h.cidade ~= '' and (' (' .. h.cidade .. ')') or '', h.ida, h.volta, mil(h.exp), h.mons,
                (h.porta and '\nTem porta no caminho: o cavebot tenta abrir; se nao abrir para voce, ele avisa e para.' or '')
                .. (h.vip and '\nPorta so para VIP no caminho.' or '')
                .. ((h.loot and h.loot ~= '') and ('\nLoot que vale: ' .. h.loot) or '')
                .. ((h.caminho and h.caminho ~= '') and ('\nNo caminho tambem nascem: ' .. h.caminho) or '')))
            c.ver.onClick = function() irPara(h, false) end
            if h.acoes then
                c.cacar:setVisible(true)
                c.cacar.onClick = function()
                    local nome = gravarCaca(h)
                    local A = modules.brt_assistente
                    if nome and A and A.cacar then
                        janelaH:destroy() janelaH = nil
                        if janela and janela:isVisible() then fechar() end
                        A.cacar(h, nome)
                    end
                end
                c.comecar:setText('Editar')
                c.comecar:setTooltip('Abre esta caca pronta no editor para ajustar (waypoints, refil, areas proibidas)')
                c.comecar.onClick = function()
                    local nome = gravarCaca(h)
                    if not nome then return end
                    if not janela or not janela:isVisible() then abrir() end
                    carregarProjeto(nome)
                    janelaH:destroy() janelaH = nil
                end
            else
                c.cacar:setVisible(false)
                c.comecar.onClick = function() irPara(h, true) end
            end
            c.onDoubleClick = function() irPara(h, false) end
        end
        janelaH.contagem:setText(string.format('%d caca(s) prontas com rota real ate o refil  (de %d)%s%s', #sel, #hs,
            #sel > 60 and ' - mostrando as 60 primeiras' or '',
            escondidasVip > 0 and string.format(' - %d so para VIP escondidas', escondidasVip) or ''))
        if #sel == 0 then
            local l = g_ui.createWidget('CbHuntVazio', lista)
            l:setText('Nenhuma area com esse filtro. Desmarque "So do meu level" ou mude o nome do monstro.')
        end
    end
    janelaH.busca.onTextChange = preencher
    janelaH.nivel.onTextChange = preencher
    janelaH.ordem.onOptionChange = preencher
    janelaH.soMeu.onCheckChange = preencher
    janelaH.souVip:setChecked(g_settings.getBoolean('brtSouVip', false))
    janelaH.souVip.onCheckChange = function(_, v) g_settings.set('brtSouVip', v) preencher() end
    janelaH.fechar.onClick = function() janelaH:destroy() janelaH = nil end
    preencher()
    janelaH:raise()
    janelaH:focus()
end

function init()
    g_ui.importStyle('brt_cavebot')
    autoAndar = g_settings.getBoolean('brtCavebotAutoAndar', true)
    connect(g_game, {onGameEnd = aoSair})
    g_keyboard.bindKeyDown('Ctrl+Alt+C', alternar)
    if modules.client_topmenu and modules.client_topmenu.addRightGameToggleButton then
        botao = modules.client_topmenu.addRightGameToggleButton('brtCavebotBotao', tr('Cavebot no mapa (Ctrl+Alt+C)'),
            '/images/topbuttons/minimap', alternar)
    end
end

function terminate()
    g_keyboard.unbindKeyDown('Ctrl+Alt+C', alternar)
    disconnect(g_game, {onGameEnd = aoSair})
    destruirJanela()
    if fecharHunts then fecharHunts() end
    CAMINHO.cancelarTudo()
    if botao then botao:destroy() botao = nil end
    P = nil
end

-- usado pelos testes automaticos
function _teste()
    return {P = function() return P end, setP = function(x) P = x end, janela = function() return janela end,
        gerar = gerarWaypoints, refil = calcularRefil, salvar = salvarECarregar, carregar = carregarProjeto,
        script = gerarScript, marcas = function() return usadas end, trecho = function(t) trecho = t end,
        modo = function(m) modo = m end, add = adicionarPonto, redesenhar = redesenhar, conferir = atualizarConferencia,
        calculando = function() return calculando end, mw = alternarMW, apagar = apagarEm}
end
