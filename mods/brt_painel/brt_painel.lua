-- BRTibia - janelas de Tasks e Eventos e marcacoes no minimapa.
-- Os dados vem do servidor pelo extended opcode 120 (data/lib/painel_brt.lua no servidor).
-- As duas janelas ficam no painel lateral, como o bot: cada uma tem o seu botao para abrir e fechar.

local OPCODE = 120
local janelaTasks, janelaEventos
local botaoTasks, botaoEventos
local dadosTasks, dadosEventos
local difRelogio = 0          -- relogio do servidor - relogio do cliente (segundos)
local eventoRelogio, eventoMapa, eventoPedido
local ultimoPedido = {}
local respondeu = false
local avisouSemSuporte = false
local opcodeRegistrado = false

---------------------------------------------------------------- utilitarios
local function online() return g_game.isOnline() end

local function enviar(cmd)
    if not online() then return end
    -- evita repetir o mesmo pedido em menos de 1 s (cliques seguidos, varios gatilhos juntos)
    local agora = g_clock.millis()
    if ultimoPedido[cmd] and agora - ultimoPedido[cmd] < 1000 then return end
    ultimoPedido[cmd] = agora
    local pg = g_game.getProtocolGame()
    if not pg then return end
    pcall(function() pg:sendExtendedOpcode(OPCODE, cmd) end)
end

local function agoraServidor() return os.time() + difRelogio end

local function duracao(seg)
    seg = math.max(0, math.floor(seg or 0))
    local d, h, m = math.floor(seg / 86400), math.floor(seg % 86400 / 3600), math.floor(seg % 3600 / 60)
    if d > 0 then return string.format('%dd %dh', d, h) end
    if h > 0 then return string.format('%dh %02dm', h, m) end
    if m > 0 then return string.format('%d min', m) end
    return string.format('%d s', seg % 60)
end

local function titulo(s) return (s:gsub('(%a)([%w]*)', function(a, b) return a:upper() .. b end)) end

local function mensagem(texto)
    if modules.game_textmessage and modules.game_textmessage.displayGameMessage then
        modules.game_textmessage.displayGameMessage(texto)
    end
end

local function confirmar(tituloJanela, texto, fn)
    local caixa
    local function sim() if caixa then caixa:destroy() caixa = nil end fn() end
    local function nao() if caixa then caixa:destroy() caixa = nil end end
    caixa = displayGeneralBox(tituloJanela, texto, {{text = tr('Sim'), callback = sim}, {text = tr('Não'), callback = nao}}, sim, nao)
end

-- centraliza o minimapa numa posicao e marca o sqm (marca temporaria, some ao relogar)
local function mostrarNoMapa(pos, descricao)
    local mm = modules.game_minimap and modules.game_minimap.getMiniMapUi and modules.game_minimap.getMiniMapUi()
    if not mm or not pos or not pos.x or pos.x <= 0 then return end
    pcall(function()
        mm:setCameraPosition({x = pos.x, y = pos.y, z = pos.z})
        if not mm:getFlag(pos) then mm:addFlag({x = pos.x, y = pos.y, z = pos.z}, 9, descricao or '', true) end
    end)
    mensagem(string.format('%s: %d, %d, %d (marcado no minimapa)', descricao or tr('Local'), pos.x, pos.y, pos.z))
end

local function npcPorNome(nome)
    for _, n in ipairs(BRTP_MARCAS.npcs) do
        if n[1] == nome then return {x = n[2], y = n[3], z = n[4]} end
    end
    return nil
end

---------------------------------------------------------------- janelas (montagem)
local function esconderBotoesExtras(janela)
    for _, id in ipairs({'toggleFilterButton', 'contextMenuButton', 'newWindowButton'}) do
        local b = janela:recursiveGetChildById(id)
        if b then b:setVisible(false) end
    end
end

local function criarJanela(id, nomeTitulo, icone, botao)
    local j = g_ui.createWidget('BrtpJanela')
    j:setId(id)
    j:getChildById('miniwindowTitle'):setText(nomeTitulo)
    local ic = j:getChildById('miniwindowIcon')
    ic:setImageSource(icone)
    ic:setImageClip({x = 0, y = 0, width = 20, height = 20})
    esconderBotoesExtras(j)
    j.onOpen = function() botao:setOn(true) end
    j.onClose = function() botao:setOn(false) end
    j:setup()
    return j
end

local function conteudo(j) return j and j:getChildById('contentsPanel') end

local function limpar(j)
    local c = conteudo(j)
    if c then c:destroyChildren() end
end

local function texto(pai, t, cor)
    local l = g_ui.createWidget('BrtpTexto', pai)
    l:setText(t)
    if cor then l:setColor(cor) end
    return l
end

local function secao(pai, t)
    local l = g_ui.createWidget('BrtpTitulo', pai)
    l:setText(t)
    return l
end

local function linhaBotoes(pai) return g_ui.createWidget('BrtpLinhaBotoes', pai) end

local function botao(pai, t, fn, dica, largura)
    local b = g_ui.createWidget('BrtpBotao', pai)
    b:setText(t)
    b:setWidth(largura or math.max(40, b:getTextSize().width + 12))
    b.onClick = fn
    if dica then b:setTooltip(dica) end
    return b
end

---------------------------------------------------------------- Tasks
local NOME_TIPO = {caca = 'Caça', coleta = 'Coleta', desafio = 'Desafio'}

local function abrirLoja()
    if not dadosTasks or not dadosTasks.loja then return end
    local menu = g_ui.createWidget('PopupMenu')
    menu:setGameMenu(true)
    for _, it in ipairs(dadosTasks.loja) do
        local n, nome, preco = tonumber(it.n), tostring(it.nome or ''), tonumber(it.preco) or 0
        if n then
            menu:addOption(string.format('%s - %d pts', nome, preco), function()
                confirmar(tr('Loja de Task Points'), string.format('Comprar %s por %d Task Points?', nome, preco),
                    function() enviar('comprar ' .. n) end)
            end)
        end
    end
    menu:display(g_window.getMousePosition())
end

local function abrirTroca()
    if not dadosTasks then return end
    local menu = g_ui.createWidget('PopupMenu')
    menu:setGameMenu(true)
    for _, e in ipairs(dadosTasks.lista or {}) do
        if not e.feito then
            local tipo = tostring(e.tipo)
            menu:addOption(string.format('Trocar %s (%s)', NOME_TIPO[tipo] or tipo, titulo(tostring(e.nome or ''))), function()
                confirmar(tr('Trocar task'), string.format('Trocar a task de %s por outra? Custa %d Task Points (1 troca por dia).',
                    NOME_TIPO[tipo] or tipo, tonumber(dadosTasks.trocaCusto) or 0), function() enviar('trocar ' .. tipo) end)
            end)
        end
    end
    menu:display(g_window.getMousePosition())
end

local function desenharTasks()
    if not janelaTasks then return end
    limpar(janelaTasks)
    local c = conteudo(janelaTasks)
    local d = dadosTasks
    if not d then
        texto(c, respondeu and tr('Carregando...') or tr('Aguardando o servidor...'))
        return
    end
    if d.erro then
        texto(c, tostring(d.erro), '#ff9a6a')
        return
    end
    local cab = texto(c, string.format('Task Points: %d\nSequência: %d dia(s) - pontos x%s', tonumber(d.pontos) or 0, tonumber(d.seq) or 0,
        tostring(d.mult or 1)), '#e8c15a')
    cab:setTooltip(tr('Task Points: use na loja do Mestre das Tarefas. A sequência de dias completos multiplica os pontos.'))
    for _, e in ipairs(d.lista or {}) do
        local w = g_ui.createWidget('BrtpTarefa', c)
        local total, atual = tonumber(e.total) or 0, tonumber(e.atual) or 0
        local nome = titulo(tostring(e.nome or '?'))
        w:getChildById('titulo'):setText(nome)
        w:getChildById('titulo'):setTooltip(string.format('%s: %s (%d)', NOME_TIPO[e.tipo] or '', nome, total))
        local barra = w:getChildById('barra')
        local pct = total > 0 and math.floor(atual * 100 / total) or 0
        barra:setPercent(e.feito and 100 or pct)
        barra:setText(e.feito and tr('Entregue') or string.format('%d / %d', atual, total))
        if e.feito then
            barra:setBackgroundColor('#4a6fa5')
        elseif atual >= total and total > 0 then
            barra:setBackgroundColor('#c9a227')
        end
        local info
        local tipoTxt = NOME_TIPO[e.tipo] or tostring(e.tipo)
        if e.feito then
            info = 'Entregue'
        elseif atual >= total and total > 0 then
            info = 'PRONTA para entregar!'
            w:getChildById('info'):setColor('#e8c15a')
        elseif e.tipo == 'coleta' then
            info = string.format('Mochila (+%d pts)', tonumber(e.pontos) or 0)
        else
            info = string.format('Faltam %d (+%d pts)', math.max(total - atual, 0), tonumber(e.pontos) or 0)
        end
        w:getChildById('info'):setText(info)
        local cr, it = w:getChildById('criatura'), w:getChildById('item')
        if e.tipo == 'coleta' and tonumber(e.item) and tonumber(e.item) > 0 then
            cr:hide()
            pcall(function() it:setItemId(tonumber(e.item)) end)
        elseif type(e.look) == 'table' and tonumber(e.look.tipo) then
            it:hide()
            pcall(function()
                cr:setOutfit({type = tonumber(e.look.tipo), head = tonumber(e.look.cabeca) or 0, body = tonumber(e.look.corpo) or 0,
                    legs = tonumber(e.look.pernas) or 0, feet = tonumber(e.look.pes) or 0, addons = tonumber(e.look.addons) or 0})
            end)
        else
            cr:hide() it:hide()
        end
    end
    local bau
    if d.bauAberto then
        bau = tr('Baú semanal: já aberto nesta semana')
    else
        bau = string.format('Baú semanal: %d de %d dias completos%s', tonumber(d.semana) or 0, tonumber(d.diasBau) or 5,
            (tonumber(d.semana) or 0) >= (tonumber(d.diasBau) or 5) and ' - LIBERADO!' or '')
    end
    texto(c, bau, '#b8b8b8')
    texto(c, string.format('Novas tasks em %s', duracao((tonumber(d.reset) or 0) - (agoraServidor() - (d.recebido or agoraServidor())))), '#8a8a8a').brtpReset = true

    local l = linhaBotoes(c)
    if d.perto then
        botao(l, tr('Entregar'), function() enviar('entregar') end, tr('Entrega as tasks prontas'), 82)
        local t = botao(l, tr('Trocar'), abrirTroca, string.format('Troca uma task por %d pontos (1 por dia)', tonumber(d.trocaCusto) or 0), 82)
        t:setEnabled(not d.trocou)
        local l2 = linhaBotoes(c)
        botao(l2, tr('Baú semanal'), function() enviar('bau') end, tr('Abre o baú semanal'), 82)
        botao(l2, tr('Loja'), abrirLoja, tr('Loja de Task Points'), 82)
    else
        botao(l, tr('Onde fica o NPC?'), function()
            mostrarNoMapa(npcPorNome(tostring(d.npc or '')), tostring(d.npc or 'NPC'))
        end, tr('Entregar, trocar, baú e loja funcionam perto do Mestre das Tarefas'), 168)
        local l2 = linhaBotoes(c)
        botao(l2, tr('Atualizar'), function() enviar('tasks') end, nil, 168)
    end
end

---------------------------------------------------------------- Eventos
local function posRaid(nome)
    local p = BRTP_MARCAS.raids[nome]
    if p then return {x = p[1], y = p[2], z = p[3]} end
    return nil
end

local function desenharEventos()
    if not janelaEventos then return end
    limpar(janelaEventos)
    local c = conteudo(janelaEventos)
    local d = dadosEventos
    if not d then
        texto(c, respondeu and tr('Carregando...') or tr('Aguardando o servidor...'))
        return
    end
    local agora = agoraServidor()

    -- invasao das mumias
    local m = d.mumias or {}
    secao(c, tr('Invasão das Múmias'))
    local lm
    if m.ativo then
        lm = texto(c, string.format('ACONTECENDO AGORA! Restam %d de %d múmias. Termina às %s.', tonumber(m.restam) or 0,
            tonumber(m.total) or 0, tostring(m.fimTxt or '')), '#ff7b5a')
    else
        lm = texto(c, string.format('Próxima: %s (em %s)', tostring(m.inicioTxt or '?'), duracao((tonumber(m.inicio) or 0) - agora)))
        if (tonumber(m.inicio) or 0) > agora then lm.brtpAte = tonumber(m.inicio) end
        lm.brtpPrefixo = string.format('Próxima: %s (em ', tostring(m.inicioTxt or '?'))
    end
    lm:setTooltip(tr('Clique para ver o deserto de Willamette City no mapa'))
    local area = BRTP_MARCAS.mumias
    lm.onClick = function()
        mostrarNoMapa({x = math.floor((area.x1 + area.x2) / 2), y = math.floor((area.y1 + area.y2) / 2), z = area.z}, tr('Invasão das Múmias'))
    end
    texto(c, string.format('Suas Ancient Coins: %d | Pontos no Khamun: %d', tonumber(m.moedas) or 0, tonumber(m.pontos) or 0), '#b8b8b8')
    if m.perto and (tonumber(m.moedas) or 0) > 0 then
        local l = linhaBotoes(c)
        botao(l, tr('Trocar moedas'), function() enviar('moedas') end, nil, 168)
    end

    -- invasoes do dia
    secao(c, tr('Invasões de hoje'))
    local raids = d.raids or {}
    if #raids == 0 then texto(c, tr('A agenda de hoje ainda não foi criada.'), '#8a8a8a') end
    for _, r in ipairs(raids) do
        local estado, cor = '', '#d0d0d0'
        local st = tonumber(r.estado) or 0
        local falta = (tonumber(r.quando) or 0) - agora
        if st == 1 then estado, cor = ' - aconteceu', '#7f7f7f'
        elseif st == 2 then estado, cor = ' - cancelada', '#7f7f7f'
        elseif falta <= 0 then estado, cor = ' - AGORA', '#ff7b5a'
        else estado = ' - em ' .. duracao(falta) end
        local txt = string.format('%s %s%s%s (%s)%s', tostring(r.hora or ''), tostring(r.nome or ''), r.addon and ' [addon]' or '',
            r.vip and ' [VIP]' or '', tostring(r.lugar or ''), estado)
        local l = g_ui.createWidget('BrtpLinha', c)
        l:setText(txt)
        l:setColor(cor)
        if st == 0 and falta > 0 then
            l.brtpAte = tonumber(r.quando)
            l.brtpPrefixo = string.format('%s %s%s%s (%s) - em ', tostring(r.hora or ''), tostring(r.nome or ''), r.addon and ' [addon]' or '',
                r.vip and ' [VIP]' or '', tostring(r.lugar or ''))
        end
        local pos = posRaid(tostring(r.raid or ''))
        if pos then
            l:setTooltip(tr('Clique para ver no mapa'))
            l.onClick = function() mostrarNoMapa(pos, tostring(r.nome or '')) end
        end
    end

    -- bosses
    secao(c, tr('Bosses'))
    local bosses = d.bosses or {}
    if #bosses == 0 then texto(c, tr('Nenhum boss agendado.'), '#8a8a8a') end
    for _, b in ipairs(bosses) do
        local l = g_ui.createWidget('BrtpLinha', c)
        local falta = (tonumber(b.quando) or 0) - agora
        if b.ativo then
            l:setText(string.format('%s - VIVO! (até %s)', tostring(b.nome or ''), tostring(b.data or '')))
            l:setColor('#ff7b5a')
        elseif falta > 0 then
            l:setText(string.format('%s - %s (em %s)', tostring(b.nome or ''), tostring(b.data or ''), duracao(falta)))
            l.brtpAte = tonumber(b.quando)
            l.brtpPrefixo = string.format('%s - %s (em ', tostring(b.nome or ''), tostring(b.data or ''))
        else
            l:setText(string.format('%s - a qualquer momento', tostring(b.nome or '')))
            l:setColor('#e8c15a')
        end
        if tonumber(b.x) and tonumber(b.x) > 0 then
            l:setTooltip(tr('Clique para ver no mapa'))
            l.onClick = function() mostrarNoMapa({x = tonumber(b.x), y = tonumber(b.y), z = tonumber(b.z)}, tostring(b.nome or '')) end
        end
    end

    -- marcacoes do mapa
    secao(c, tr('Marcar no minimapa'))
    local p1 = g_ui.createWidget('Panel', c)
    p1:setHeight(34)
    local cfg = g_settings.getNode('brt_painel') or {}
    local opcoes = {{'templos', tr('Templos')}, {'refil', tr('Refil')}, {'eventos', tr('Eventos')}, {'npcs', tr('NPCs')}}
    for i, o in ipairs(opcoes) do
        local cb = g_ui.createWidget('BrtpCheck', p1)
        cb:setText(o[2])
        cb:addAnchor(AnchorTop, 'parent', AnchorTop)
        cb:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        cb:setMarginTop(i > 2 and 17 or 0)
        cb:setMarginLeft(((i - 1) % 2) * 84)
        if o[1] == 'npcs' then cb:setChecked(cfg.npcs == true) else cb:setChecked(cfg[o[1]] ~= false) end
        cb.onCheckChange = function(_, v)
            local n = g_settings.getNode('brt_painel') or {}
            n[o[1]] = v
            g_settings.setNode('brt_painel', n)
            modules.brt_painel.atualizarMarcas(true)
        end
    end
end

-- atualiza so os textos de contagem regressiva (sem recriar a janela)
local function tique()
    eventoRelogio = nil
    local agora = agoraServidor()
    if janelaEventos and janelaEventos:isVisible() and dadosEventos then
        local refazer = false
        for _, w in ipairs(conteudo(janelaEventos):getChildren()) do
            if w.brtpAte then
                local falta = w.brtpAte - agora
                if falta <= 0 then w.brtpAte = nil refazer = true break end
                w:setText(w.brtpPrefixo .. duracao(falta) .. ')')
            end
        end
        if refazer then enviar('eventos') end
    end
    eventoRelogio = scheduleEvent(tique, 1000)
end

---------------------------------------------------------------- marcacoes do minimapa
local minhas = {}       -- widgets das marcas que este mod colocou
local andarMarcas
local ICONE = {templo = 5, refil = 11, npc = 6, especial = 2, boss = 12, mumias = 3, raid = 8}
local ESPECIAIS = {['Mestre das Tarefas'] = true, ['Khamun'] = true, ['Chef Pierre'] = true,
    ['Decorador Orlando'] = true, ['Colecionadora Teodora'] = true}

local function minimapa()
    return modules.game_minimap and modules.game_minimap.getMiniMapUi and modules.game_minimap.getMiniMapUi()
end

local function limparMarcas()
    for _, w in ipairs(minhas) do
        if not w:isDestroyed() then w:destroy() end
    end
    minhas = {}
    andarMarcas = nil
end

local function marcar(mm, x, y, z, icone, descricao)
    local pos = {x = x, y = y, z = z}
    if mm:getFlag(pos) then return end -- ja tem marca (do jogador ou outra): nao mexe
    mm:addFlag(pos, icone, descricao, true)
    local w = mm:getFlag(pos)
    if w then minhas[#minhas + 1] = w end
end

function atualizarMarcas(forcar)
    local mm = minimapa()
    if not mm or not online() then return end
    local z = mm:getCameraPosition().z
    if not forcar and z == andarMarcas then return end
    limparMarcas()
    andarMarcas = z
    local cfg = g_settings.getNode('brt_painel') or {}
    local ok, err = pcall(function()
        if cfg.templos ~= false then
            for _, t in ipairs(BRTP_MARCAS.templos) do
                if t[4] == z then marcar(mm, t[2], t[3], t[4], ICONE.templo, 'Templo de ' .. t[1]) end
            end
        end
        if cfg.refil ~= false then
            for _, r in ipairs(BRTP_MARCAS.refil) do
                if r[4] == z then marcar(mm, r[2], r[3], r[4], ICONE.refil, 'Refil: ' .. r[1] .. (r[5] ~= '' and (' (' .. r[5] .. ')') or '')) end
            end
        end
        if cfg.eventos ~= false then
            for _, n in ipairs(BRTP_MARCAS.npcs) do
                if n[4] == z and ESPECIAIS[n[1]] then marcar(mm, n[2], n[3], n[4], ICONE.especial, n[1] .. (n[5] ~= '' and (' - ' .. n[5]) or '')) end
            end
            for _, b in ipairs(BRTP_MARCAS.bosses) do
                if b[5] == z then marcar(mm, b[3], b[4], b[5], ICONE.boss, 'Boss: ' .. b[2]) end
            end
            local a = BRTP_MARCAS.mumias
            if a.z == z then
                marcar(mm, math.floor((a.x1 + a.x2) / 2), math.floor((a.y1 + a.y2) / 2), a.z, ICONE.mumias, 'Invasão das Múmias (sexta 20:30)')
            end
            for _, r in ipairs((dadosEventos and dadosEventos.raids) or {}) do
                local p = posRaid(tostring(r.raid or ''))
                if p and p.z == z and (tonumber(r.estado) or 0) == 0 then
                    marcar(mm, p.x, p.y, p.z, ICONE.raid, string.format('Invasão %s: %s', tostring(r.hora or ''), tostring(r.nome or '')))
                end
            end
        end
        if cfg.npcs == true then
            for _, n in ipairs(BRTP_MARCAS.npcs) do
                if n[4] == z and not ESPECIAIS[n[1]] then marcar(mm, n[2], n[3], n[4], ICONE.npc, n[1] .. (n[5] ~= '' and (' - ' .. n[5]) or '')) end
            end
        end
    end)
    if not ok then g_logger.warning('[brt_painel] marcas: ' .. tostring(err)) end
end

local function vigiarMapa()
    eventoMapa = nil
    atualizarMarcas(false)
    eventoMapa = scheduleEvent(vigiarMapa, 400)
end

---------------------------------------------------------------- servidor -> cliente
-- o JSON chega em UTF-8 e as fontes do cliente sao Latin-1: converte os acentos (sem isso
-- "Voc\u00ea" aparecia com dois simbolos estranhos no lugar do acento)
local function paraLatin1(v, nivel)
    if type(v) == 'string' then
        return (v:gsub('([\194\195])([\128-\191])', function(a, b) return string.char((a:byte() - 194) * 64 + b:byte()) end))
    elseif type(v) == 'table' and (nivel or 0) < 8 then
        for k, x in pairs(v) do v[k] = paraLatin1(x, (nivel or 0) + 1) end
    end
    return v
end

local function aoReceber(protocol, opcode, buffer)
    local ok, d = pcall(json.decode, buffer)
    if not ok or type(d) ~= 'table' then return end
    paraLatin1(d)
    respondeu = true
    if d.t == 'tasks' then
        d.recebido = agoraServidor()
        dadosTasks = d
        desenharTasks()
    elseif d.t == 'eventos' then
        if tonumber(d.agora) then difRelogio = tonumber(d.agora) - os.time() end
        local raidsAntes = dadosEventos and #(dadosEventos.raids or {}) or -1
        dadosEventos = d
        desenharEventos()
        if #(d.raids or {}) ~= raidsAntes then atualizarMarcas(true) end
    elseif d.t == 'msg' and type(d.texto) == 'string' then
        mensagem(d.texto)
    end
end

---------------------------------------------------------------- pedidos periodicos
local function pedir()
    eventoPedido = nil
    if not online() then return end
    if janelaTasks and janelaTasks:isVisible() and not janelaTasks:isOn() then enviar('tasks') end
    if janelaEventos and janelaEventos:isVisible() and not janelaEventos:isOn() then enviar('eventos') end
    eventoPedido = scheduleEvent(pedir, 30000)
end

local function semSuporte()
    if respondeu or avisouSemSuporte or not online() then return end
    avisouSemSuporte = true
    for _, j in ipairs({janelaTasks, janelaEventos}) do
        if j then limpar(j) texto(conteudo(j), tr('O servidor nao respondeu. Esta janela precisa do script do painel no servidor.'), '#ff9a6a') end
    end
end

-- mensagem "[Task] ..." do servidor: atualiza a janela de tasks
local function aoMensagem(mode, txt)
    if type(txt) == 'string' and txt:find('[Task]', 1, true) and janelaTasks and janelaTasks:isVisible() then
        scheduleEvent(function() enviar('tasks') end, 300)
    end
end

---------------------------------------------------------------- abrir e fechar
local function abrirJanela(j, b, cmd)
    if not j:getParent() then
        local painel = modules.game_interface.findContentPanelAvailable(j, j:getMinimumHeight())
        if not painel then return end
        painel:addChild(j)
    end
    j:open()
    b:setOn(true)
    enviar(cmd)
    scheduleEvent(semSuporte, 8000)
end

function alternarTasks()
    if not janelaTasks then return end
    if botaoTasks:isOn() then janelaTasks:close() botaoTasks:setOn(false)
    else abrirJanela(janelaTasks, botaoTasks, 'tasks') desenharTasks() end
end

function alternarEventos()
    if not janelaEventos then return end
    if botaoEventos:isOn() then janelaEventos:close() botaoEventos:setOn(false)
    else abrirJanela(janelaEventos, botaoEventos, 'eventos') desenharEventos() end
end

local function aoEntrar()
    respondeu, avisouSemSuporte = false, false
    dadosTasks, dadosEventos = nil, nil
    ultimoPedido = {}
    -- posicao e aberto/fechado salvos por personagem; na primeira vez as janelas comecam fechadas
    local salvas = (g_settings.getNode('CharMiniWindows') or {})[g_game.getCharacterName()] or {}
    for _, par in ipairs({{janelaTasks, botaoTasks}, {janelaEventos, botaoEventos}}) do
        local j, b = par[1], par[2]
        if j then
            local tinha = salvas[j:getId()] ~= nil
            j:setupOnStart()
            if not tinha then j:close(true) end
            b:setOn(j:isVisible())
        end
    end
    desenharTasks()
    desenharEventos()
    -- dados para as marcas de invasao e para as janelas que ja abrem visiveis
    scheduleEvent(function()
        if not online() then return end
        enviar('eventos')
        if janelaTasks and janelaTasks:isVisible() then enviar('tasks') end
        scheduleEvent(semSuporte, 8000)
    end, 1500)
    if eventoMapa then removeEvent(eventoMapa) end
    eventoMapa = scheduleEvent(vigiarMapa, 2000)
    if eventoPedido then removeEvent(eventoPedido) end
    eventoPedido = scheduleEvent(pedir, 30000)
    if eventoRelogio then removeEvent(eventoRelogio) end
    eventoRelogio = scheduleEvent(tique, 1000)
end

local function aoSair()
    for _, ev in ipairs({eventoMapa, eventoPedido, eventoRelogio}) do if ev then removeEvent(ev) end end
    eventoMapa, eventoPedido, eventoRelogio = nil, nil, nil
    limparMarcas()
    for _, j in ipairs({janelaTasks, janelaEventos}) do if j and not j:isDestroyed() then j:setParent(nil, true) end end
    dadosTasks, dadosEventos = nil, nil
end

function init()
    g_ui.importStyle('brt_painel')
    botaoTasks = modules.game_mainpanel.addToggleButton('brtTasksBotao', tr('Tasks diárias (Ctrl+Alt+T)'),
        '/images/options/button_taskboard', alternarTasks, false, 99998)
    botaoEventos = modules.game_mainpanel.addToggleButton('brtEventosBotao', tr('Eventos e invasões (Ctrl+Alt+E)'),
        '/images/options/ButtonBosstiary', alternarEventos, false, 99997)
    botaoTasks:setOn(false)
    botaoEventos:setOn(false)
    janelaTasks = criarJanela('brtTasksJanela', tr('Tasks diárias'), '/images/options/button_taskboard', botaoTasks)
    janelaEventos = criarJanela('brtEventosJanela', tr('Eventos'), '/images/options/ButtonBosstiary', botaoEventos)
    janelaEventos:setHeight(340)
    ProtocolGame.registerExtendedOpcode(OPCODE, aoReceber)
    opcodeRegistrado = true
    connect(g_game, {onGameStart = aoEntrar, onGameEnd = aoSair, onTextMessage = aoMensagem})
    g_keyboard.bindKeyDown('Ctrl+Alt+T', alternarTasks)
    g_keyboard.bindKeyDown('Ctrl+Alt+E', alternarEventos)
    if online() then aoEntrar() end
end

function terminate()
    aoSair()
    disconnect(g_game, {onGameStart = aoEntrar, onGameEnd = aoSair, onTextMessage = aoMensagem})
    g_keyboard.unbindKeyDown('Ctrl+Alt+T', alternarTasks)
    g_keyboard.unbindKeyDown('Ctrl+Alt+E', alternarEventos)
    if opcodeRegistrado then pcall(ProtocolGame.unregisterExtendedOpcode, OPCODE) opcodeRegistrado = false end
    for _, j in ipairs({janelaTasks, janelaEventos}) do if j and not j:isDestroyed() then j:destroy() end end
    janelaTasks, janelaEventos = nil, nil
    if botaoTasks then botaoTasks:destroy() botaoTasks = nil end
    if botaoEventos then botaoEventos:destroy() botaoEventos = nil end
end

function _teste()
    return {tasks = function() return dadosTasks end, eventos = function() return dadosEventos end,
        marcas = function() return #minhas end, janelas = function() return janelaTasks, janelaEventos end,
        receber = aoReceber, enviar = enviar}
end
