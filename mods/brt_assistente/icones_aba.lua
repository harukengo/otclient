-- BRTibia Assistente - aba Icones: escolhe quais icones (barras CACA e WAR) aparecem na tela,
-- troca a hotkey e o item de cada um. As escolhas ficam salvas por personagem no brt_icones.

ICONES_ABA = {}

local painel, lista, busca, filtro, contagem
local eventoRecriar

local function IC() return modules.brt_icones end

local NOME_BARRA = {caca = 'CACA', war = 'WAR'}

-- recria as barras depois de uma pausa (varias mudancas seguidas = uma recriacao so)
local function recriarDepois()
    if eventoRecriar then removeEvent(eventoRecriar) end
    eventoRecriar = scheduleEvent(function()
        eventoRecriar = nil
        local ic = IC()
        if ic and ic.recriar then pcall(ic.recriar) end
    end, 400)
end

local function mudar(fn)
    local ic = IC()
    if not ic or not ic.prefs then return end
    local p = ic.prefs()
    fn(p)
    ic.salvarPrefs(p)
    recriarDepois()
end

local montarLista

-- hotkey: janela que prende o teclado (como o gerenciador de hotkeys do cliente) ate escolher
local janelaTecla
local function aplicarTecla(ent, nova)
    if nova and nova ~= '' and IC().teclasDasBarras then
        local a, b = IC().teclasDasBarras()
        if nova == a or nova == b or nova == 'Alt+B' or nova == 'Pause' or nova == 'Escape' then
            msg('A tecla ' .. nova .. ' ja e usada pelo cliente/Assistente. Escolha outra.', true)
            return false
        end
    end
    if nova and (nova:match('^F%d+$') or nova:match('^Shift%+F%d+$') or nova:match('^Ctrl%+F%d+$')) then
        msg('Atencao: ' .. nova .. ' tambem e usada nas hotkeys do cliente (F1-F12). As duas vao funcionar juntas.', true)
    end
    mudar(function(p)
        -- a mesma tecla em outro icone: tira de la (uma tecla, um icone)
        if nova ~= '' then
            for _, e in ipairs(IC().listarIcones()) do
                if e.chave ~= ent.chave and e.tecla == nova then
                    p.tecla[e.chave] = ''
                    msg('A tecla ' .. nova .. ' saiu de "' .. (e.def.rotulo or e.def.nome or '?') .. '".')
                end
            end
        end
        p.tecla[ent.chave] = (nova == ent.padraoTecla) and nil or nova
    end)
    addEvent(montarLista)
    return true
end

local function capturarTecla(_, ent)
    if janelaTecla and not janelaTecla:isDestroyed() then janelaTecla:ungrabKeyboard() janelaTecla:destroy() end
    local w = g_ui.createWidget('MainWindow', rootWidget)
    janelaTecla = w
    w:setText('Hotkey do icone')
    w:setSize({width = 400, height = 170})
    w:setPosition({x = math.floor((rootWidget:getWidth() - 400) / 2), y = math.floor((rootWidget:getHeight() - 170) / 2)})
    local col = g_ui.createWidget('Panel', w)
    col:fill('parent')
    local lay = UIVerticalLayout.create(col)
    lay:setSpacing(6)
    col:setLayout(lay)
    UIX.texto(col, (ent.def.nome or '?'):sub(1, 60), '#e8c15a', 370)
    UIX.texto(col, 'Aperte a combinacao (ex.: Ctrl+Shift+1). Esc cancela.', '#c8c8c8')
    local previa = UIX.texto(col, 'Atual: ' .. (ent.tecla ~= '' and ent.tecla or '(sem tecla)'), '#ffffff', 370)
    local escolhida
    local function fechar()
        if w:isDestroyed() then return end
        w:ungrabKeyboard()
        w:destroy()
        janelaTecla = nil
    end
    local lb = UIX.linha(col, 24)
    local salvar = UIX.botao(lb, 'Salvar', function() if escolhida and aplicarTecla(ent, escolhida) then fechar() end end, 90)
    salvar:setEnabled(false)
    UIX.botao(lb, 'Tirar hotkey', function() aplicarTecla(ent, '') fechar() end, 110)
    UIX.botao(lb, 'Cancelar', fechar, 90)
    w.onKeyDown = function(_, keyCode, mods)
        if keyCode == KeyEscape then fechar() return true end
        if keyCode == KeyShift or keyCode == KeyCtrl or keyCode == KeyAlt or keyCode == KeyMeta then return true end
        if keyCode == KeyBackspace or keyCode == KeyDelete then
            escolhida = ''
            previa:setText('Nova: (sem tecla)')
        else
            escolhida = determineKeyComboDesc(keyCode, mods)
            previa:setText('Nova: ' .. escolhida)
        end
        previa:setColor('#70ff98')
        salvar:setEnabled(true)
        return true
    end
    w.onEscape = fechar
    w:raise()
    w:focus()
    w:grabKeyboard()
end

local function linhaIcone(ent)
    local l = UIX.linha(lista, 26)
    UIX.check(l, '', ent.ativo, function(v)
        mudar(function(p) p.off[ent.chave] = (not v) and true or nil end)
        ent.ativo = v
        addEvent(function() if contagem then montarLista() end end)
    end, 18)
    -- imagem do item (ou as letras do icone)
    if ent.item then
        local it = g_ui.createWidget('UIItem', l)
        it:setSize({width = 24, height = 24})
        it:setVirtual(true)
        it:setItemId(ent.item)
        it:setOpacity(ent.ativo and 1 or 0.4)
        UIX.texto(l, '', nil, 10)   -- mesma largura da celula com letras (24 + 6 + 10 = 40)
    else
        local t = UIX.texto(l, (ent.def.texto or '?'):sub(1, 5), ent.ativo and '#8ad0ff' or '#5a6a7a', 40)
        t:setTextAlign(AlignCenter)
    end
    local nome = UIX.texto(l, ent.def.nome or '?', ent.ativo and '#e0e0e0' or '#7a7a7a', 330)
    nome:setClipping(true)   -- nome longo nao invade a coluna ao lado
    nome:setTooltip((ent.def.nome or '') .. (type(ent.def.auto) == 'table' and '\n(liga/desliga: fica verde e age sozinho)' or ''))
    UIX.texto(l, NOME_BARRA[ent.barra] or ent.barra, ent.barra == 'war' and '#ff9f7f' or '#9fe39f', 42)
    local b = UIX.botao(l, ent.tecla ~= '' and ent.tecla or '(sem tecla)', nil, 120)
    b:setColor(ent.tecla ~= '' and '#ffffff' or '#8a8a8a')
    b:setTooltip('Clique e aperte a nova hotkey.\nEsc cancela. Backspace tira a hotkey.' ..
        (ent.padraoTecla ~= '' and ('\nPadrao: ' .. ent.padraoTecla) or ''))
    b.onClick = function() capturarTecla(b, ent) end
    if ent.def.tipo == 'modo' and (ent.def.modo == 'antipush' or ent.def.modo == 'flores') then
        local bc = UIX.botao(l, 'Config', function()
            if IC() and IC().configurarModo then IC().configurarModo(ent.def.modo) end
        end, 60)
        bc:setTooltip('Estilo, quando agir, itens, direcoes, tempo parado e BP')
    end
    if ent.padraoItem then
        UIX.texto(l, 'item:', '#9a9a9a')
        local e = UIX.edit(l, tostring(ent.item or ''), 54, nil)
        e:setTooltip('Id do item (runa, anel, amuleto, potion...). Padrao: ' .. tostring(ent.padraoItem))
        e.onTextChange = function(_, t)
            local n = tonumber(t)
            if not n or n < 100 or n > 65000 then return end
            mudar(function(p) p.item[ent.chave] = (n == ent.padraoItem) and nil or n end)
        end
    end
end

montarLista = function()
    if not lista or lista:isDestroyed() then return end
    lista:destroyChildren()
    local ic = IC()
    if not ic or not ic.listarIcones then
        UIX.texto(lista, 'Modulo de icones (brt_icones) nao encontrado.', '#ff8080')
        return
    end
    local txt = busca and busca:getText():lower() or ''
    local f = filtro and filtro:getCurrentOption() and filtro:getCurrentOption().data or 'todos'
    local n, ativos, total = 0, 0, 0
    for _, ent in ipairs(ic.listarIcones()) do
        total = total + 1
        if ent.ativo then ativos = ativos + 1 end
        local ok = (f == 'todos' or f == ent.barra or (f == 'ligados' and ent.ativo) or (f == 'desligados' and not ent.ativo))
        if ok and txt ~= '' then
            ok = ((ent.def.nome or ''):lower():find(txt, 1, true) or (ent.def.rotulo or ''):lower():find(txt, 1, true)
                or ent.tecla:lower():find(txt, 1, true)) ~= nil
        end
        if ok then n = n + 1 linhaIcone(ent) end
    end
    if n == 0 then UIX.texto(lista, 'Nenhum icone com esse filtro.', '#8a8a8a') end
    if contagem then contagem:setText(string.format('%d de %d icones na tela', ativos, total)) end
end

local function todos(v)
    local ic = IC()
    if not ic then return end
    local txt = busca and busca:getText():lower() or ''
    local f = filtro and filtro:getCurrentOption() and filtro:getCurrentOption().data or 'todos'
    mudar(function(p)
        for _, ent in ipairs(ic.listarIcones()) do
            local ok = (f == 'todos' or f == ent.barra or f == 'ligados' or f == 'desligados')
            if ok and txt ~= '' then ok = (ent.def.nome or ''):lower():find(txt, 1, true) ~= nil end
            if ok then p.off[ent.chave] = (not v) and true or nil end
        end
    end)
    addEvent(montarLista)
end

local function montar()
    if not painel then return end
    painel:destroyChildren()
    local col = UIX.coluna(painel)
    col:fill('parent')
    local ic = IC()

    local s1 = UIX.secao(col, 'Barras na tela')
    local l1 = UIX.linha(s1, 24)
    local tc, tw = '', ''
    if ic and ic.teclasDasBarras then tc, tw = ic.teclasDasBarras() end
    UIX.check(l1, 'Mostrar a barra CACA' .. (tc ~= '' and (' (' .. tc .. ')') or ''), ic and ic.barraVisivel and ic.barraVisivel('caca'),
        function(v) if ic and ic.mostrarBarra then ic.mostrarBarra('caca', v) end end, 230)
    UIX.check(l1, 'Mostrar a barra WAR' .. (tw ~= '' and (' (' .. tw .. ')') or ''), ic and ic.barraVisivel and ic.barraVisivel('war'),
        function(v) if ic and ic.mostrarBarra then ic.mostrarBarra('war', v) end end, 230)
    UIX.texto(l1, 'Barra escondida: as hotkeys continuam valendo.', '#8a8a8a')

    local s2 = UIX.secao(col, 'Icones (desmarcado = some da tela e a hotkey para)')
    local l2 = UIX.linha(s2, 24)
    UIX.texto(l2, 'buscar:')
    busca = UIX.edit(l2, '', 150, function() montarLista() end)
    filtro = UIX.combo(l2, {{'Todos', 'todos'}, {'So barra CACA', 'caca'}, {'So barra WAR', 'war'}, {'So os ligados', 'ligados'},
        {'So os desligados', 'desligados'}}, 'todos', function() montarLista() end, 140)
    UIX.botao(l2, 'Ativar todos', function() todos(true) end)
    UIX.botao(l2, 'Desativar todos', function() todos(false) end)
    UIX.botao(l2, 'Restaurar padrao', function()
        mudar(function(p) p.off, p.tecla, p.item = {}, {}, {} end)
        addEvent(montarLista)
        msg('Icones voltaram ao padrao (config_icones.lua).')
    end)
    lista = UIX.lista(s2, 330)
    contagem = UIX.texto(s2, '', '#c8c8c8')
    montarLista()
end

function ICONES_ABA.criarPainel(cont)
    painel = g_ui.createWidget('BrtPainelBot', cont)
    painel:hide()
    painel.onVisibilityChange = function(w, v) if v then montar() end end
    return painel
end

function ICONES_ABA.atualizar() if painel and painel:isVisible() then montar() end end

function ICONES_ABA.parar()
    if eventoRecriar then removeEvent(eventoRecriar) eventoRecriar = nil end
    if janelaTecla and not janelaTecla:isDestroyed() then janelaTecla:ungrabKeyboard() janelaTecla:destroy() end
    janelaTecla = nil
    painel, lista, busca, filtro, contagem = nil, nil, nil, nil, nil
end
