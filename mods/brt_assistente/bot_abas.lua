-- BRTibia Assistente - abas do bot (vBot) dentro do Assistente
-- O vBot nao tem mais painel lateral: os controles de cada aba dele (Main, Tools, Cave, Target, HP...)
-- sao mostrados aqui, em colunas largas. Sao os proprios widgets do vBot: ficam aqui enquanto a aba
-- esta aberta e voltam para o vBot quando troca de aba ou fecha a janela, entao tudo funciona igual
-- (botoes, Setup, listas, liga/desliga dos macros).

BOT = {}

local movidos = {}      -- {w = widget, origem = painel original, indice}
local colunas = {}
local fontes = {}       -- widget -> fonte original (aqui a letra e maior)
local FONTE = 'verdana-11px-rounded'
local abaAtual          -- tab do vBot mostrada agora

-- nome das abas do vBot em portugues (o resto fica como o vBot chama)
local NOMES = {Main = 'Principal', Tools = 'Ferramentas', Cave = 'Cavebot', Target = 'Alvos', HP = 'Vida/Mana',
    Extras = 'Extras', Info = 'Info'}

local function vbot() return modules.game_bot end

function BOT.nomeAba(tab)
    local t = tab:getText()
    return NOMES[t] or t
end

function BOT.abas()
    local bp = vbot()
    local ok, tabs = pcall(function() return bp.contentsPanel.botTabs.tabs end)
    if not ok or type(tabs) ~= 'table' then return {} end
    local r = {}
    for _, tab in ipairs(tabs) do
        if not tab:isDestroyed() and tab.tabPanel then r[#r + 1] = tab end
    end
    return r
end

local function conteudoDaAba(tab)
    if not tab or tab:isDestroyed() or not tab.tabPanel or tab.tabPanel:isDestroyed() then return nil end
    return tab.tabPanel:getChildById('content')
end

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

local function limparColunas()
    for _, c in ipairs(colunas) do
        if c.barra and not c.barra:isDestroyed() then c.barra:destroy() end
        if c.painel and not c.painel:isDestroyed() then c.painel:destroy() end
    end
    colunas = {}
end

-- devolve os widgets para o vBot (na ordem original)
function BOT.devolver()
    restaurarFontes()
    local porOrigem = {}
    for _, m in ipairs(movidos) do
        if m.w and not m.w:isDestroyed() then
            if m.origem and not m.origem:isDestroyed() then
                porOrigem[m.origem] = porOrigem[m.origem] or {}
                table.insert(porOrigem[m.origem], m)
            else
                -- o bot foi recarregado enquanto a aba estava aberta: widget de um script velho
                m.w:destroy()
            end
        end
    end
    for origem, lista in pairs(porOrigem) do
        table.sort(lista, function(a, b) return a.indice < b.indice end)
        for _, m in ipairs(lista) do m.w:setParent(origem) end
    end
    movidos = {}
    limparColunas()
    abaAtual = nil
end

local function criarColunas(area, n)
    limparColunas()
    local largura = area:getWidth()
    -- colunas de no maximo 380 px: o vBot foi feito para ~165 px; mais largo os botoes esticam demais
    local w = math.min(380, math.floor((largura - (n - 1) * 14) / n))
    for i = 1, n do
        local p = g_ui.createWidget('BrtColunaBot', area)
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

-- mostra uma aba do vBot dentro de "area"
function BOT.mostrar(tab, area, forcarN)
    BOT.devolver()
    local conteudo = conteudoDaAba(tab)
    if not conteudo or not area then return false end
    abaAtual = tab
    local filhos = conteudo:getChildren()
    local total = 0
    -- isExplicitlyVisible: a janela do vBot fica escondida, entao isVisible() seria sempre falso aqui
    for _, f in ipairs(filhos) do if f:isExplicitlyVisible() then total = total + f:getHeight() + 2 end end
    local altura = math.max(100, area:getHeight() - 16)
    local maxCol = math.max(1, math.min(3, math.floor(area:getWidth() / 250)))
    local n = (total <= altura * 0.6) and 1 or ((total <= altura * 1.6) and 2 or 3)
    if #filhos <= 3 then n = 1 end
    n = math.min(forcarN or n, maxCol)
    criarColunas(area, n)
    -- divide na ordem: enche uma coluna ate ~1/n da altura total e passa para a proxima
    local alvo = total / n
    local col, acumulado = 1, 0
    for i, f in ipairs(filhos) do
        movidos[#movidos + 1] = {w = f, origem = conteudo, indice = i}
        local h = f:isExplicitlyVisible() and (f:getHeight() + 2) or 0
        if col < n and acumulado > 0 and acumulado + h / 2 > alvo then col = col + 1 acumulado = 0 end
        f:setParent(colunas[col].painel)
        aumentarFonte(f)
        acumulado = acumulado + h
    end
    -- a altura dos widgets so e certa depois do layout: se alguma coluna ainda precisa rolar e cabe
    -- mais uma coluna, divide de novo
    if n < maxCol then
        scheduleEvent(function()
            if abaAtual ~= tab or #colunas ~= n then return end
            for _, c in ipairs(colunas) do
                if not c.barra:isDestroyed() and c.barra:getMaximum() > 0 then
                    BOT.mostrar(tab, area, n + 1)
                    return
                end
            end
        end, 60)
    end
    return true
end

function BOT.atual() return abaAtual end

-- a aba mostrada ainda e do script atual? (o vBot recria tudo ao trocar config, Editar, Off/On)
function BOT.desatualizado()
    for _, m in ipairs(movidos) do
        if not m.origem or m.origem:isDestroyed() then return true end
    end
    return abaAtual ~= nil and abaAtual:isDestroyed()
end

function BOT.ligado()
    local ok, v = pcall(function() return vbot().contentsPanel.enableButton:isOn() end)
    return ok and v
end

-- texto de status/erro do vBot (aparece quando desligado ou quando o script deu erro)
function BOT.status()
    local ok, txt = pcall(function()
        local s = vbot().contentsPanel.statusLabel
        if s:isOn() then return s:getText() end
        return nil
    end)
    return ok and txt or nil
end

function BOT.alternarLigado()
    pcall(function() vbot().contentsPanel.enableButton:onClick() end)
end

function BOT.editar()
    local bp = vbot()
    if bp and bp.edit then pcall(bp.edit) end
end

-- preenche o combo de configuracoes com as do vBot
function BOT.preencherConfig(combo, aoTrocar)
    local ok = pcall(function()
        local cfg = vbot().contentsPanel.config
        combo.onOptionChange = nil
        combo:clearOptions()
        for _, o in ipairs(cfg.options or {}) do combo:addOption(o.text) end
        local atual = cfg:getCurrentOption()
        if atual then combo:setCurrentOption(atual.text, true) end
        combo.onOptionChange = function(_, texto)
            local c = vbot().contentsPanel.config
            local cur = c:getCurrentOption()
            if not cur or cur.text ~= texto then
                if aoTrocar then aoTrocar() end
                c:setCurrentOption(texto)
            end
        end
    end)
    return ok
end

-- assinatura das opcoes (para so refazer o combo quando mudar)
function BOT.assinaturaConfig()
    local ok, s = pcall(function()
        local cfg = vbot().contentsPanel.config
        local t = {}
        for _, o in ipairs(cfg.options or {}) do t[#t + 1] = o.text end
        local atual = cfg:getCurrentOption()
        return table.concat(t, '|') .. '#' .. (atual and atual.text or '')
    end)
    return ok and s or ''
end
