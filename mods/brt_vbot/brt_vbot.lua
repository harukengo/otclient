-- BRTibia - janela grande para as configuracoes do vBot
-- O painel do bot na lateral e estreito (cerca de 165 px). Esta janela mostra as mesmas abas do bot
-- (Main, Tools, Cave, Target, HP...) em uma area grande, em ate 3 colunas largas. Os controles sao
-- os proprios widgets do vBot (sao movidos para ca enquanto a janela esta aberta e devolvidos ao
-- fechar), entao tudo continua funcionando igual: botoes, Setup, liga/desliga, listas.

local janela, botao
local abaAtual          -- tab do vBot mostrada agora
local movidos = {}      -- {w = widget, origem = conteudo original, indice}
local colunas = {}
local eventoVigia
local fontes = {}     -- widget -> fonte original (a janela usa letra maior)
local FONTE = 'verdana-11px-rounded'

local function aumentarFonte(w)
    local c = w:getClassName()
    if (c == 'UIButton' or c == 'UILabel' or c == 'UICheckBox') and w.getFont then
        local f = w:getFont()
        if f and f ~= FONTE and not fontes[w] then fontes[w] = f w:setFont(FONTE) end
    end
    for _, x in ipairs(w:getChildren()) do aumentarFonte(x) end
end

local function restaurarFontes()
    for w, f in pairs(fontes) do if not w:isDestroyed() then w:setFont(f) end end
    fontes = {}
end

local function bot() return modules.game_bot end

local function abasDoBot()
    local bp = bot()
    local ok, tabs = pcall(function() return bp.contentsPanel.botTabs.tabs end)
    if not ok or type(tabs) ~= 'table' then return {} end
    return tabs
end

local function conteudoDaAba(tab)
    if not tab or tab:isDestroyed() or not tab.tabPanel then return nil end
    return tab.tabPanel:getChildById('content')
end

-- devolve os widgets do vBot para o painel deles (na ordem original)
local function devolver()
    restaurarFontes()
    local porOrigem = {}
    for _, m in ipairs(movidos) do
        if m.w and not m.w:isDestroyed() then
            if m.origem and not m.origem:isDestroyed() then
                porOrigem[m.origem] = porOrigem[m.origem] or {}
                table.insert(porOrigem[m.origem], m)
            else
                -- o bot foi recarregado enquanto a janela estava aberta: o widget e de um script velho
                m.w:destroy()
            end
        end
    end
    for origem, lista in pairs(porOrigem) do
        table.sort(lista, function(a, b) return a.indice < b.indice end)
        for _, m in ipairs(lista) do
            m.w:setParent(origem)
        end
    end
    movidos = {}
end

local function limparColunas()
    for _, c in ipairs(colunas) do
        if c.barra and not c.barra:isDestroyed() then c.barra:destroy() end
        if c.painel and not c.painel:isDestroyed() then c.painel:destroy() end
    end
    colunas = {}
end

local function criarColunas(n, larguraArea)
    limparColunas()
    local area = janela.area
    larguraArea = larguraArea or (area:getWidth() - area:getPaddingLeft() - area:getPaddingRight())
    -- colunas de no maximo 360 px: o vBot foi feito para ~165 px; mais largo que isso os botoes ficam esticados demais
    local w = math.min(360, math.floor((larguraArea - (n - 1) * 14) / n))
    for i = 1, n do
        local p = g_ui.createWidget('VbColuna', area)
        p:addAnchor(AnchorTop, 'parent', AnchorTop)
        p:addAnchor(AnchorBottom, 'parent', AnchorBottom)
        p:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        p:setMarginLeft((i - 1) * (w + 14))
        p:setWidth(w)
        local b = g_ui.createWidget('VerticalScrollBar', area)
        b:addAnchor(AnchorTop, 'parent', AnchorTop)
        b:addAnchor(AnchorBottom, 'parent', AnchorBottom)
        b:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        b:setMarginLeft((i - 1) * (w + 14) + w - 8)
        b:setStep(24)
        b.pixelsScroll = true
        p:setVerticalScrollBar(b)
        colunas[i] = {painel = p, barra = b}
    end
end

local function mostrarAba(tab)
    devolver()
    abaAtual = tab
    for _, b in ipairs(janela.abas:getChildren()) do b:setOn(b.tab == tab) end
    local conteudo = conteudoDaAba(tab)
    if not conteudo then return end
    local filhos = conteudo:getChildren()
    local total = 0
    for _, f in ipairs(filhos) do if f:isVisible() then total = total + f:getHeight() + 2 end end
    local altura = janela.area:getHeight() - 16
    -- colunas: o necessario para caber sem rolar (ate 3); com conteudo curto, 2 colunas lado a lado leem melhor
    local n = (total <= altura * 0.6) and 1 or ((total <= altura * 1.6) and 2 or 3)
    if #filhos <= 3 then n = 1 end
    -- janela do tamanho certo para as colunas (sem sobra vazia do lado)
    local r = rootWidget:getSize()
    local larg = math.min(r.width - 40, 175 + n * 374)
    if math.abs(janela:getWidth() - larg) > 4 then
        janela:setWidth(math.max(560, larg))
        janela:breakAnchors()
        janela:setPosition({x = math.floor((r.width - janela:getWidth()) / 2), y = janela:getY()})
    end
    -- largura da area depois do ajuste da janela: janela - padding(16) - abas(130) - margem(10) - padding da area(16)
    criarColunas(n, janela:getWidth() - 16 - 130 - 10 - 16)
    -- divide na ordem: enche uma coluna ate ~1/n da altura total e passa para a proxima
    local alvo = total / n
    local col, acumulado = 1, 0
    for i, f in ipairs(filhos) do
        movidos[#movidos + 1] = {w = f, origem = conteudo, indice = i}
        local h = f:isVisible() and (f:getHeight() + 2) or 0
        if col < n and acumulado > 0 and acumulado + h / 2 > alvo then col = col + 1 acumulado = 0 end
        f:setParent(colunas[col].painel)
        aumentarFonte(f)
        acumulado = acumulado + h
    end
end

local function atualizarCabecalho()
    if not janela then return end
    local bp = bot()
    local ok = pcall(function()
        local cfg = bp.contentsPanel.config
        janela.config.onOptionChange = nil
        janela.config:clearOptions()
        for _, o in ipairs(cfg.options or {}) do janela.config:addOption(o.text) end
        local atual = cfg:getCurrentOption()
        if atual then janela.config:setCurrentOption(atual.text, true) end
        janela.config.onOptionChange = function(_, texto)
            fechar()
            bp.contentsPanel.config:setCurrentOption(texto)
            scheduleEvent(abrir, 300)
        end
        local ligado = bp.contentsPanel.enableButton:isOn()
        janela.liga:setText(ligado and tr('Ligado') or tr('Desligado'))
        janela.liga:setColor(ligado and '#3FD23F' or '#FF5555')
        janela.status:setText(ligado and '' or tr('O bot esta desligado: ligue para ver as abas.'))
    end)
    if not ok then janela.status:setText(tr('Bot indisponivel.')) end
end

local function montarAbas()
    devolver()
    limparColunas()
    janela.abas:destroyChildren()
    local primeira
    for _, tab in ipairs(abasDoBot()) do
        if tab:isVisible() ~= false then
            local b = g_ui.createWidget('VbAba', janela.abas)
            b:setText(tab:getText())
            b.tab = tab
            b.onClick = function() mostrarAba(tab) end
            primeira = primeira or tab
        end
    end
    local escolher = abaAtual
    local existe = false
    for _, b in ipairs(janela.abas:getChildren()) do if b.tab == escolher then existe = true end end
    if not existe then escolher = primeira end
    if escolher then mostrarAba(escolher) end
end

-- o bot pode ser recarregado (trocar config, Edit, Off/On): se as abas mudaram, monta de novo
local function vigiar()
    eventoVigia = nil
    if not janela or not janela:isVisible() then return end
    local mudou = false
    for _, m in ipairs(movidos) do
        if not m.origem or m.origem:isDestroyed() then mudou = true break end
    end
    local tabs = abasDoBot()
    if #tabs ~= janela.abas:getChildCount() then mudou = true end
    if mudou then montarAbas() end
    atualizarCabecalho()
    eventoVigia = scheduleEvent(vigiar, 700)
end

function abrir()
    if not g_game.isOnline() then return end
    local bp = bot()
    if not bp or not bp.contentsPanel then return end
    if not janela then
        janela = g_ui.createWidget('VbJanela', rootWidget)
        janela.liga.onClick = function()
            pcall(function() bp.contentsPanel.enableButton:onClick() end)
            scheduleEvent(function() if janela then montarAbas() atualizarCabecalho() end end, 400)
        end
        janela.cavebotMapa.onClick = function()
            if modules.brt_cavebot and modules.brt_cavebot.abrir then fechar() modules.brt_cavebot.abrir() end
        end
        janela.cavebotMapa:setVisible(modules.brt_cavebot ~= nil)
    end
    local r = rootWidget:getSize()
    janela:setSize({width = math.max(760, math.min(1200, r.width - 60)), height = math.max(520, math.min(820, r.height - 60))})
    janela:show()
    janela:raise()
    janela:focus()
    atualizarCabecalho()
    -- espera o layout calcular o tamanho da area antes de dividir em colunas
    scheduleEvent(function() if janela and janela:isVisible() then montarAbas() end end, 50)
    if eventoVigia then removeEvent(eventoVigia) end
    eventoVigia = scheduleEvent(vigiar, 700)
    if botao then botao:setOn(true) end
end

function fechar()
    if eventoVigia then removeEvent(eventoVigia) eventoVigia = nil end
    devolver()
    limparColunas()
    if janela then janela:hide() end
    if botao then botao:setOn(false) end
end

function alternar()
    if janela and janela:isVisible() then fechar() else abrir() end
end

local function destruir()
    fechar()
    if janela then janela:destroy() janela = nil end
    abaAtual = nil
end

-- botao "Ampliar" no cabecalho do painel do bot
local botaoPainel
local function colocarBotaoNoPainel()
    local bp = bot()
    if not bp or not bp.botWindow or (botaoPainel and not botaoPainel:isDestroyed()) then return end
    local ok = pcall(function()
        botaoPainel = g_ui.createWidget('Button', bp.botWindow)
        botaoPainel:setId('brtAmpliar')
        botaoPainel:setText(tr('Ampliar'))
        botaoPainel:setFont('verdana-11px-rounded')
        botaoPainel:setSize({width = 52, height = 14})
        botaoPainel:setTooltip(tr('Abre as configuracoes do vBot numa janela grande (Ctrl+Alt+V)'))
        botaoPainel:addAnchor(AnchorTop, 'parent', AnchorTop)
        botaoPainel:addAnchor(AnchorRight, 'parent', AnchorRight)
        botaoPainel:setMarginTop(2)
        botaoPainel:setMarginRight(48)
        botaoPainel.onClick = alternar
    end)
    if not ok then botaoPainel = nil end
end

function init()
    g_ui.importStyle('brt_vbot')
    connect(g_game, {onGameEnd = destruir, onGameStart = colocarBotaoNoPainel})
    g_keyboard.bindKeyDown('Ctrl+Alt+V', alternar)
    if modules.client_topmenu and modules.client_topmenu.addRightGameToggleButton then
        botao = modules.client_topmenu.addRightGameToggleButton('brtVbotBotao', tr('vBot - janela grande (Ctrl+Alt+V)'),
            '/images/topbuttons/bot', alternar)
    end
    scheduleEvent(colocarBotaoNoPainel, 1000)
end

function terminate()
    g_keyboard.unbindKeyDown('Ctrl+Alt+V', alternar)
    disconnect(g_game, {onGameEnd = destruir, onGameStart = colocarBotaoNoPainel})
    destruir()
    if botaoPainel and not botaoPainel:isDestroyed() then botaoPainel:destroy() end
    botaoPainel = nil
    if botao then botao:destroy() botao = nil end
end

function _teste()
    return {janela = function() return janela end, movidos = function() return #movidos end,
        colunas = function() return #colunas end, mostrar = function(nome)
            for _, b in ipairs(janela.abas:getChildren()) do if b:getText() == nome then mostrarAba(b.tab) end end
        end}
end
