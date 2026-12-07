-- BRTibia Assistente - editor de rotas no mapa (gera script para o CaveBot do vBot)
-- grava e confere de verdade: writeFileContents devolve false (sem erro) quando nao consegue gravar
local function gravarArquivo(arq, txt)
    local ok, r = pcall(g_resources.writeFileContents, arq, txt)
    return ok and r ~= false
end

ROTAS = {}

local TRECHOS = {
    {'caca',  'Caca (volta em loop)', '#40e040'},
    {'ida',   'Ida ao refil',         '#f0d040'},
    {'volta', 'Volta para a caca',    '#40a0ff'},
}
local TIPOS = {
    {'Depot', 'depot'}, {'Potions', 'potions'}, {'Banco', 'banco'}, {'So passar', 'ponto'},
}
local COR_LOCAL = {depot = '#ff8040', potions = '#ff40ff', banco = '#ffd700', ponto = '#ffffff'}
local LETRA_LOCAL = {depot = 'D', potions = 'P', banco = 'B', ponto = '+'}
local PASTA = '/brt_rotas'
local MAX_PONTOS = 600

local p              -- painel
local mapa
local rota
local trechoAtual = 'caca'
local modo = 'mover'
local riscando = false
local tracos = {}    -- pilha para desfazer: {trecho, quantidade}
local marcas = {}
local zMarcas
local mostrouUmaVez = false

local function novaRota()
    return {caca = {}, ida = {}, volta = {}, locais = {}, saque = 0, passo = 4}
end

local function distancia(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end
local function copiaPos(pos) return {x = pos.x, y = pos.y, z = pos.z} end
local function ehEscada(pos)
    local c = g_map.getMinimapColor(pos)
    return c >= 210 and c <= 213
end

---------------------------------------------------------------- desenho
local function limparMarcas()
    for _, w in ipairs(marcas) do if not w:isDestroyed() then w:destroy() end end
    marcas = {}
end

local function marca(pos, cor, tam, texto, dicaTexto)
    local w = g_ui.createWidget('UIWidget')
    w:setSize({width = tam, height = tam})
    w:setBackgroundColor(cor)
    w:setPhantom(texto == nil)
    if texto then
        w:setText(texto)
        w:setFont('verdana-9px-bold')
        w:setColor('#000000')
        w:setTextAlign(AlignCenter)
        w:setBorderWidth(1)
        w:setBorderColor('#000000')
        if dicaTexto then w:setTooltip(dicaTexto) end
    end
    mapa:insertChild(1, w)
    mapa:centerInPosition(w, pos)
    marcas[#marcas + 1] = w
end

local function atualizarResumo()
    if not p then return end
    local fora = 0
    for _, t in ipairs(TRECHOS) do
        for _, pt in ipairs(rota[t[1]]) do if g_map.getMinimapColor(pt) == 0 then fora = fora + 1 end end
    end
    local txt = string.format('Caca: %d pts  |  Ida: %d  |  Volta: %d  |  Refil: %d locais',
        #rota.caca, #rota.ida, #rota.volta, #rota.locais)
    if fora > 0 then txt = txt .. string.format('\nAtencao: %d ponto(s) em area nao explorada do mapa', fora) end
    p.resumo:setText(txt)
    p.exportar:setEnabled(#rota.caca >= 2)
end

local function redesenhar()
    if not mapa then return end
    limparMarcas()
    local z = mapa:getCameraPosition().z
    zMarcas = z
    local intermediarios = 0
    for _, t in ipairs(TRECHOS) do
        local pts, cor = rota[t[1]], t[3]
        local destaque = (t[1] == trechoAtual)
        for i, pt in ipairs(pts) do
            if pt.z == z then
                -- linha: um pontinho por sqm entre este ponto e o proximo
                local nx = pts[i + 1]
                if nx and nx.z == z and intermediarios < 2500 then
                    local d = distancia(pt, nx)
                    for k = 1, d - 1 do
                        local ip = {x = math.floor(pt.x + (nx.x - pt.x) * k / d + 0.5), y = math.floor(pt.y + (nx.y - pt.y) * k / d + 0.5), z = z}
                        marca(ip, cor .. (destaque and 'cc' or '66'), 2)
                        intermediarios = intermediarios + 1
                    end
                end
                marca(pt, cor .. (destaque and 'ff' or '99'), (i == 1) and 8 or (destaque and 5 or 4))
            end
        end
    end
    for i, l in ipairs(rota.locais) do
        if l.pos.z == z then
            marca(l.pos, COR_LOCAL[l.tipo] or '#ffffff', 13, LETRA_LOCAL[l.tipo] or '?',
                i .. '. ' .. l.tipo .. ((l.npc and l.npc ~= '') and (' - ' .. l.npc) or ''))
        end
    end
    atualizarResumo()
end

local function listarLocais()
    if not p then return end
    p.locais:destroyChildren()
    for i, l in ipairs(rota.locais) do
        local w = g_ui.createWidget('BrtLocalLinha', p.locais)
        local nomeTipo = l.tipo
        for _, t in ipairs(TIPOS) do if t[2] == l.tipo then nomeTipo = t[1] end end
        w:setText(string.format('%d. %s%s  (%d,%d,%d)', i, nomeTipo, (l.npc ~= '' and (' - ' .. l.npc) or ''), l.pos.x, l.pos.y, l.pos.z))
        w:setColor(COR_LOCAL[l.tipo] or '#ffffff')
        w.indice = i
        w.onDoubleClick = function() mapa:setCameraPosition(l.pos) redesenhar() end
    end
end

---------------------------------------------------------------- edicao
local function adicionarPonto(pos, forcar)
    if not pos then return end
    local pts = rota[trechoAtual]
    if #pts >= MAX_PONTOS then dica('Limite de ' .. MAX_PONTOS .. ' pontos neste trecho.') return end
    local ult = pts[#pts]
    local ok = forcar or not ult or ult.z ~= pos.z or distancia(ult, pos) >= rota.passo
        or (ehEscada(pos) and distancia(ult, pos) >= 1)
    if ult and ult.x == pos.x and ult.y == pos.y and ult.z == pos.z then ok = false end
    if ok then
        pts[#pts + 1] = copiaPos(pos)
        local topo = tracos[#tracos]
        if topo and topo.aberto then topo.qtd = topo.qtd + 1 end
        redesenhar()
    end
end

local function adicionarLocal(pos)
    local tipo = p.tipoLocal:getCurrentOption().data
    local npc = (p.npcLocal:getText() or ''):gsub('[^%w %\'%-]', ''):sub(1, 30)
    if (tipo == 'potions' or tipo == 'banco') and npc == '' then
        dica('Digite o nome do NPC ao lado do tipo antes de clicar no mapa.')
        msg('Digite o nome do NPC (ex.: Xodet) antes de marcar.', true)
        return
    end
    if #rota.locais >= 12 then dica('Maximo de 12 locais.') return end
    table.insert(rota.locais, {tipo = tipo, npc = npc, pos = copiaPos(pos)})
    listarLocais() redesenhar()
end

local function desfazer()
    local t = table.remove(tracos)
    if t and t.qtd > 0 then
        local pts = rota[t.trecho]
        for _ = 1, t.qtd do table.remove(pts) end
    else
        table.remove(rota[trechoAtual])
    end
    redesenhar()
end

local function definirModo(m)
    modo = m
    p.modoMover:setChecked(m == 'mover')
    p.modoRiscar:setChecked(m == 'riscar')
    p.modoLocal:setChecked(m == 'local')
    local d = {
        mover = 'Arraste o mapa. Roda do mouse = zoom. Ctrl+roda ou setas do mapa = andar de cima/baixo.',
        riscar = 'Segure o botao ESQUERDO e risque o caminho. Escadas e buracos sob o risco entram sozinhos.',
        ['local'] = 'Escolha o tipo, digite o NPC (se precisar) e clique no lugar exato no mapa.',
    }
    dica(d[m])
end

---------------------------------------------------------------- salvar / carregar
local function nomeLimpo(t) return (t or ''):gsub('[^%w_%-]', ''):sub(1, 30) end

local function listarSalvas()
    p.salvas:clearOptions()
    p.salvas:addOption('(scripts salvos)', '')
    if g_resources.directoryExists(PASTA) then
        local arqs = g_resources.listDirectoryFiles(PASTA, false, false)
        table.sort(arqs)
        for _, a in ipairs(arqs) do
            local n = a:match('^(.+)%.json$')
            if n then p.salvas:addOption(n, n) end
        end
    end
end

local function validarRota(t)
    if type(t) ~= 'table' then return nil end
    local r = novaRota()
    local function pos(v)
        if type(v) ~= 'table' then return nil end
        local x, y, z = tonumber(v.x), tonumber(v.y), tonumber(v.z)
        if not x or not y or not z or z < 0 or z > 15 then return nil end
        return {x = math.floor(x), y = math.floor(y), z = math.floor(z)}
    end
    for _, tr in ipairs(TRECHOS) do
        for _, v in ipairs(type(t[tr[1]]) == 'table' and t[tr[1]] or {}) do
            local q = pos(v)
            if q and #r[tr[1]] < MAX_PONTOS then table.insert(r[tr[1]], q) end
        end
    end
    for _, l in ipairs(type(t.locais) == 'table' and t.locais or {}) do
        local q = pos(l.pos)
        if q and COR_LOCAL[l.tipo] and #r.locais < 12 then
            table.insert(r.locais, {tipo = l.tipo, npc = tostring(l.npc or ''):gsub('[^%w %\'%-]', ''):sub(1, 30), pos = q})
        end
    end
    r.saque = math.max(0, math.floor(tonumber(t.saque) or 0))
    r.passo = math.max(2, math.min(10, math.floor(tonumber(t.passo) or 4)))
    return r
end

local function salvar()
    local nome = nomeLimpo(p.nomeRota:getText())
    if nome == '' then msg('Digite um nome para o script (letras, numeros, _ ou -).', true) return end
    pcall(g_resources.makeDir, PASTA) -- sempre cria: a pasta pode "existir" so na leitura (mods/ fica na raiz)
    rota.saque = math.max(0, math.floor(tonumber(p.saque:getText()) or 0))
    local ok = gravarArquivo(PASTA .. '/' .. nome .. '.json', json.encode(rota))
    if ok then msg('Script salvo: ' .. nome) listarSalvas() p.salvas:setCurrentOptionByData(nome, true)
    else msg('Nao consegui salvar o arquivo.', true) end
end

local function carregar(nome)
    if not nome or nome == '' then return end
    local arq = PASTA .. '/' .. nomeLimpo(nome) .. '.json'
    if not g_resources.fileExists(arq) then return end
    local ok, t = pcall(function() return json.decode(g_resources.readFileContents(arq)) end)
    local r = ok and validarRota(t)
    if not r then msg('Arquivo de rota invalido: ' .. nome, true) return end
    rota = r
    tracos = {}
    p.nomeRota:setText(nome)
    p.saque:setText(tostring(rota.saque))
    p.passo:setValue(rota.passo)
    listarLocais()
    local primeiro = rota.caca[1] or rota.ida[1] or (rota.locais[1] and rota.locais[1].pos)
    if primeiro then mapa:setCameraPosition(primeiro) end
    redesenhar()
    msg('Script carregado: ' .. nome)
end

local function apagar()
    local op = p.salvas:getCurrentOption()
    if not op or op.data == '' then return end
    g_resources.deleteFile(PASTA .. '/' .. nomeLimpo(op.data) .. '.json')
    msg('Script apagado: ' .. op.data)
    listarSalvas()
end

---------------------------------------------------------------- exportar para o vBot
local function pastaBot()
    local atual
    pcall(function() atual = modules.game_bot.contentsPanel.config:getCurrentOption().text end)
    if atual and atual ~= '' and g_resources.directoryExists('/bot/' .. atual) then return atual end
    if g_resources.directoryExists('/bot') then
        for _, d in ipairs(g_resources.listDirectoryFiles('/bot', false, false)) do
            if g_resources.directoryExists('/bot/' .. d .. '/cavebot') then return d end
        end
    end
    return nil
end

function ROTAS.gerarScript(r)
    local L = {}
    local function add(a, v) L[#L + 1] = a .. ':' .. v end
    local function gotos(pts) for _, q in ipairs(pts) do add('goto', q.x .. ',' .. q.y .. ',' .. q.z) end end
    add('label', 'BRT_caca')
    gotos(r.caca)
    add('supplycheck', 'BRT_caca')
    add('label', 'BRT_refil')
    gotos(r.ida)
    for _, l in ipairs(r.locais) do
        add('goto', l.pos.x .. ',' .. l.pos.y .. ',' .. l.pos.z)
        if l.tipo == 'depot' then
            add('depositor', 'no')
        elseif l.tipo == 'potions' then
            add('buysupplies', l.npc)
        elseif l.tipo == 'banco' then
            add('bank', 'deposit, ' .. l.npc)
            if (r.saque or 0) > 0 then add('bank', 'withdraw, ' .. l.npc .. ', ' .. r.saque) end
        end
    end
    gotos(r.volta)
    add('gotolabel', 'BRT_caca')
    return table.concat(L, '\n') .. '\n'
end

local function exportar()
    local nome = nomeLimpo(p.nomeRota:getText())
    if nome == '' then nome = 'rota' end
    if #rota.caca < 2 then msg('Risque pelo menos a rota de caca.', true) return end
    rota.saque = math.max(0, math.floor(tonumber(p.saque:getText()) or 0))
    local bot = pastaBot()
    if not bot then msg('Nao achei a pasta do bot. Abra o bot uma vez e tente de novo.', true) return end
    local dir = '/bot/' .. bot .. '/cavebot_configs'
    pcall(g_resources.makeDir, dir) -- sempre cria: a pasta pode "existir" so na leitura (mods/ fica na raiz)
    local arq = dir .. '/BRT_' .. nome .. '.cfg'
    local ok = gravarArquivo(arq, ROTAS.gerarScript(rota))
    if ok then
        msg('Enviado para o CaveBot: BRT_' .. nome .. ' (config ' .. bot .. ').')
        dica('No bot: aba Cave > escolha "BRT_' .. nome .. '". Se nao aparecer, desligue e ligue o bot (Off/On).')
    else
        msg('Nao consegui gravar o script do CaveBot.', true)
    end
end

---------------------------------------------------------------- painel
function ROTAS.criar(cont)
    rota = novaRota()
    p = g_ui.createWidget('BrtPainelRotas', cont)
    mapa = p.moldura.mapa
    mapa.autowalk = false

    for _, t in ipairs(TRECHOS) do p.trecho:addOption(t[2], t[1]) end
    p.trecho.onOptionChange = function(_, _, data) trechoAtual = data redesenhar() end
    for _, t in ipairs(TIPOS) do p.tipoLocal:addOption(t[1], t[2]) end
    p.passo:setValue(rota.passo)
    p.valorPasso:setText(rota.passo .. ' sqm')
    p.passo.onValueChange = function(_, v) rota.passo = v p.valorPasso:setText(v .. ' sqm') end
    p.saque:setText('0')

    p.modoMover.onClick = function() definirModo('mover') end
    p.modoRiscar.onClick = function() definirModo('riscar') end
    p.modoLocal.onClick = function() definirModo('local') end
    p.desfazer.onClick = desfazer
    p.limpar.onClick = function()
        rota[trechoAtual] = {}
        tracos = {}
        redesenhar()
    end
    p.centralizar.onClick = function()
        local pl = g_game.getLocalPlayer()
        if pl then mapa:setCameraPosition(pl:getPosition()) redesenhar() end
    end
    p.removerLocal.onClick = function()
        local f = p.locais:getFocusedChild()
        local i = f and f.indice or #rota.locais
        if rota.locais[i] then table.remove(rota.locais, i) listarLocais() redesenhar() end
    end
    p.salvar.onClick = salvar
    p.apagar.onClick = apagar
    p.salvas.onOptionChange = function(_, _, data) carregar(data) end
    p.exportar.onClick = exportar

    -- mouse no mapa: depende do modo
    mapa.onMousePress = function(self, pos, button)
        if button == MouseLeftButton and modo == 'riscar' then
            riscando = true
            tracos[#tracos + 1] = {trecho = trechoAtual, qtd = 0, aberto = true}
            adicionarPonto(self:getTilePosition(pos), false)
            return true
        elseif button == MouseLeftButton and modo == 'local' then
            local tp = self:getTilePosition(pos)
            if tp then adicionarLocal(tp) end
            return true
        end
        return UIMinimap.onMousePress(self, pos, button)
    end
    mapa.onMouseMove = function(self, pos)
        if riscando then adicionarPonto(self:getTilePosition(pos), false) end
        return riscando
    end
    mapa.onMouseRelease = function(self, pos, button)
        if riscando then
            riscando = false
            local tp = self:getTilePosition(pos)
            local pts = rota[trechoAtual]
            if tp and pts[#pts] and distancia(pts[#pts], tp) >= 1 then adicionarPonto(tp, true) end
            local topo = tracos[#tracos]
            if topo then topo.aberto = false end
            return true
        end
        return true -- nunca anda com o personagem ao clicar neste mapa
    end
    mapa.onDragEnter = function(self, pos)
        if modo ~= 'mover' then return false end
        return UIMinimap.onDragEnter(self, pos)
    end
    mapa.onCameraPositionChange = function(self, pos)
        if pos.z ~= zMarcas then redesenhar() end
    end

    listarSalvas()
    definirModo('mover')
    atualizarResumo()
    return p
end

function ROTAS.aoMostrar()
    if not mapa then return end
    if not mostrouUmaVez then
        mostrouUmaVez = true
        local pl = g_game.getLocalPlayer()
        if pl then mapa:setCameraPosition(pl:getPosition()) end
    end
    redesenhar()
end

function ROTAS.destruir()
    limparMarcas()
    p, mapa, riscando, tracos, zMarcas, mostrouUmaVez = nil, nil, false, {}, nil, false
    trechoAtual, modo = 'caca', 'mover'
end

-- usado pelo teste automatico
function ROTAS._teste()
    return {rota = function() return rota end, add = adicionarPonto, addLocal = adicionarLocal,
        modo = definirModo, trecho = function(t) trechoAtual = t end, mapa = function() return mapa end,
        exportar = exportar, salvar = salvar, carregar = carregar, painel = function() return p end, desfazer = desfazer,
        tracos = tracos}
end
