-- BRTibia Assistente - pecas de interface usadas pelas abas novas (Alvos, Cavebot, Hunt)
UIX = {}

local FONTE = 'verdana-11px-rounded'

function UIX.coluna(pai)
    local p = g_ui.createWidget('Panel', pai)
    p:setLayout(UIVerticalLayout.create(p))
    p:getLayout():setSpacing(4)
    return p
end

function UIX.linha(pai, altura)
    local p = g_ui.createWidget('Panel', pai)
    p:setHeight(altura or 22)
    local l = UIHorizontalLayout.create(p)
    l:setSpacing(6)
    p:setLayout(l)
    return p
end

-- bloco com moldura e titulo (as linhas vao dentro dele; a altura se ajusta ao conteudo)
function UIX.secao(pai, titulo, cor)
    local card = g_ui.createWidget('Panel', pai)
    card:setBackgroundColor('#0e1830c8')
    card:setBorderWidth(1)
    card:setBorderColor(cor or '#c9a24b55')
    card:setPaddingLeft(8) card:setPaddingRight(8) card:setPaddingTop(5) card:setPaddingBottom(6)
    local l = UIVerticalLayout.create(card)
    l:setSpacing(4)
    l:setFitChildren(true)
    card:setLayout(l)
    if titulo then UIX.titulo(card, titulo) end
    return card
end

function UIX.titulo(pai, txt)
    local l = g_ui.createWidget('BrtTitulo', pai)
    l:setText(txt)
    l:setHeight(16)
    return l
end

function UIX.texto(pai, txt, cor, largura)
    local l = g_ui.createWidget('Label', pai)
    l:setFont(FONTE)
    l:setColor(cor or '#c8c8c8')
    l:setText(txt or '')
    if largura then
        l:setWidth(largura)
        l:setTextAutoResize(false)
    else
        l:setTextAutoResize(true)
    end
    l:setMarginTop(4)
    return l
end

function UIX.check(pai, txt, valor, fn, largura)
    local c = g_ui.createWidget('CheckBox', pai)
    c:setText(txt)
    c:setFont(FONTE)
    c:setWidth(largura or (c:getTextSize().width + 26))
    c:setChecked(valor and true or false)
    c:setMarginTop(3)
    c.onCheckChange = function(_, v) if fn then fn(v) end end
    return c
end

-- opcoes: { {texto, dado}, ... }
function UIX.combo(pai, opcoes, atual, fn, largura)
    local c = g_ui.createWidget('ComboBox', pai)
    c:setWidth(largura or 140)
    for _, o in ipairs(opcoes) do c:addOption(o[1], o[2]) end
    if atual ~= nil then c:setCurrentOptionByData(atual, true) end
    c.onOptionChange = function(_, _, dado) if fn then fn(dado) end end
    return c
end

function UIX.botao(pai, txt, fn, largura)
    local b = g_ui.createWidget('Button', pai)
    b:setText(txt)
    b:setFont(FONTE)
    b:setWidth(largura or (b:getTextSize().width + 18))
    b:setHeight(20)
    b.onClick = function() if fn then fn() end end
    return b
end

function UIX.edit(pai, txt, largura, fn)
    local e = g_ui.createWidget('TextEdit', pai)
    e:setWidth(largura or 60)
    e:setText(txt or '')
    e.onTextChange = function(_, t) if fn then fn(t) end end
    return e
end

-- caixa com rolagem: devolve o painel onde criar as linhas
function UIX.lista(pai, altura)
    local moldura = g_ui.createWidget('Panel', pai)
    moldura:setHeight(altura or 120)
    moldura:setBackgroundColor('#00000055')
    local sp = g_ui.createWidget('ScrollablePanel', moldura)
    sp:fill('parent')
    sp:setMarginRight(14)
    sp:setPaddingLeft(4)
    sp:setPaddingTop(2)
    local l = UIVerticalLayout.create(sp)
    l:setSpacing(2)
    sp:setLayout(l)
    local b = g_ui.createWidget('VerticalScrollBar', moldura)
    b:addAnchor(AnchorTop, 'parent', AnchorTop)
    b:addAnchor(AnchorBottom, 'parent', AnchorBottom)
    b:addAnchor(AnchorRight, 'parent', AnchorRight)
    b:setStep(22)
    b.pixelsScroll = true
    sp:setVerticalScrollBar(b)
    return sp, moldura
end

-- menu rapido: itens = { {texto, fn}, ... }
function UIX.menu(itens)
    local m = g_ui.createWidget('PopupMenu')
    m:setGameMenu(true)
    for _, it in ipairs(itens) do
        if it == '-' then m:addSeparator() else m:addOption(it[1], it[2]) end
    end
    m:display(g_window.getMousePosition())
    return m
end

function UIX.numero(t, padrao, min, max)
    local n = tonumber(t)
    if not n then return padrao end
    if min then n = math.max(min, n) end
    if max then n = math.min(max, n) end
    return math.floor(n)
end
