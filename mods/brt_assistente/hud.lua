-- BRTibia Assistente - painel de status na tela (arrastavel)
-- Mostra cura, alvos e cavebot (clique liga/desliga), supplies e lucro/hora; botao de pausa geral.

HUD = {}

local janela, linhas = nil, {}
local evento

local function salvarPos()
    if not janela then return end
    local p = janela:getPosition()
    g_settings.set('brtHudX', p.x)
    g_settings.set('brtHudY', p.y)
end

local function linha(id, texto, fn)
    local l = g_ui.createWidget('Label', janela)
    l:setId(id)
    l:setFont('verdana-11px-rounded')
    l:setText(texto)
    l:setHeight(15)
    l:setPhantom(fn == nil)
    l:addAnchor(AnchorLeft, 'parent', AnchorLeft)
    l:addAnchor(AnchorRight, 'parent', AnchorRight)
    if #linhas == 0 then l:addAnchor(AnchorTop, 'parent', AnchorTop) l:setMarginTop(18)
    else l:addAnchor(AnchorTop, linhas[#linhas]:getId(), AnchorBottom) end
    l:setMarginLeft(fn and 20 or 8)
    if fn then
        -- quadradinho de estado (verde = ligado)
        local q = g_ui.createWidget('UIWidget', janela)
        q:setSize({width = 9, height = 9})
        q:setPhantom(true)
        q:setBorderWidth(1)
        q:setBorderColor('#00000088')
        q:addAnchor(AnchorVerticalCenter, l:getId(), AnchorVerticalCenter)
        q:addAnchor(AnchorLeft, 'parent', AnchorLeft)
        q:setMarginLeft(7)
        l.indicador = q
        l.onClick = fn
        l:setTooltip('Clique para ligar/desligar')
    end
    linhas[#linhas + 1] = l
    return l
end

local function cor(l, ligado, txt)
    l:setText(txt)
    l:setColor(ligado and '#d8ffd8' or '#9a9a9a')
    if l.indicador then l.indicador:setBackgroundColor(ligado and '#38d048' or (MOTOR.pausado and '#d04040' or '#505860')) end
end

function HUD.atualizar()
    if not janela or not cfg then return end
    local pausado = MOTOR.pausado
    janela.pausa:setText(pausado and 'CONTINUAR' or 'PAUSAR')
    janela.pausa:setColor(pausado and '#ff7070' or '#ffffff')
    cor(janela.cura, cfg.ligado and not pausado, 'Cura: ' .. (cfg.ligado and 'ligada' or 'desligada'))
    local alvo = ALVOS.alvo and ALVOS.alvo()
    cor(janela.alvos, ALVOS.ligado() and not pausado, 'Alvos: ' .. (ALVOS.ligado() and (alvo and alvo:getName() or 'ligado') or 'desligado'))
    local e = CAVE.estado()
    local txtCave = 'desligado'
    if e.ligado then
        txtCave = e.aproximando and 'indo ate a rota' or string.format('%s (%d/%d)', e.projeto or '', e.indice or 0, e.total or 0)
    end
    cor(janela.cave, e.ligado and not pausado, 'Cavebot: ' .. txtCave)
    janela.cave:setTooltip((e.texto ~= '' and e.texto or 'Cavebot') .. '\nClique para ligar/desligar')
    -- supplies do cavebot (os 3 primeiros)
    local qtd = MOTOR.contarItens()
    local t = {}
    for i, s in ipairs((cfg.cave and cfg.cave.supplies) or {}) do
        if i > 3 then break end
        local n = qtd[s.id] or 0
        t[#t + 1] = string.format('%d', n)
    end
    janela.supplies:setText('Supplies: ' .. (#t > 0 and table.concat(t, ' / ') or '-'))
    local r = HUNT.resumo and HUNT.resumo()
    if r then janela.hunt:setText(string.format('XP/h %dk  Lucro/h %dk', r.expH / 1000, r.lucroH / 1000)) end
    janela:setBackgroundColor(pausado and '#401010dd' or '#0b1426dd')
end

function HUD.criar()
    HUD.destruir()
    if g_settings.getBoolean('brtHudOculto', false) then return end
    local root = modules.game_interface.getRootPanel()
    if not root then return end
    janela = g_ui.createWidget('UIWidget', root)
    janela:setId('brtHud')
    janela:setSize({width = 200, height = 114})
    janela:setBackgroundColor('#0b1426e6')
    janela:setBorderWidth(1)
    janela:setBorderColor('#c9a24b')
    janela:setPhantom(false)
    janela:setDraggable(true)
    local tit = g_ui.createWidget('Label', janela)
    tit:setText('Assistente')
    tit:setFont('verdana-11px-rounded')
    tit:setColor('#e8c15a')
    tit:setPhantom(true)
    tit:addAnchor(AnchorTop, 'parent', AnchorTop)
    tit:addAnchor(AnchorLeft, 'parent', AnchorLeft)
    tit:setMarginTop(2)
    tit:setMarginLeft(6)
    local b = g_ui.createWidget('Button', janela)
    b:setId('pausa')
    b:setFont('verdana-11px-rounded')
    b:setSize({width = 78, height = 16})
    b:addAnchor(AnchorTop, 'parent', AnchorTop)
    b:addAnchor(AnchorRight, 'parent', AnchorRight)
    b:setMarginTop(1)
    b:setMarginRight(2)
    b:setTooltip('Pausa geral: cura, alvos e cavebot (tecla Pause)')
    b.onClick = function() MOTOR.pausar() HUD.atualizar() end
    linhas = {}
    janela.cura = linha('hcura', 'Cura', function() cfg.ligado = not cfg.ligado salvarCfg() HUD.atualizar() if HUD.aoMudar then HUD.aoMudar() end end)
    janela.alvos = linha('halvos', 'Alvos', function() ALVOS.alternar() HUD.atualizar() end)
    janela.cave = linha('hcave', 'Cavebot', function() CAVE.ligar() HUD.atualizar() end)
    janela.supplies = linha('hsup', 'Supplies')
    janela.hunt = linha('hhunt', '')
    janela.hunt:setColor('#c8c8c8')
    janela.supplies:setColor('#c8c8c8')
    janela.onDragEnter = function(self, mousePos)
        local p = self:getPosition()
        self.desloc = {x = mousePos.x - p.x, y = mousePos.y - p.y}
        return true
    end
    janela.onDragMove = function(self, mousePos)
        if not self.desloc then return false end
        self:setPosition({x = mousePos.x - self.desloc.x, y = mousePos.y - self.desloc.y})
        return true
    end
    janela.onDragLeave = function(self) self.desloc = nil salvarPos() return true end
    janela.onMouseRelease = function(self, pos, button)
        if button == MouseRightButton then
            UIX.menu({{'Abrir o Assistente', function() alternarJanela() end},
                {'Cacas prontas (Cacar)', function() if modules.brt_cavebot then modules.brt_cavebot.janelaHunts() end end},
                {'Esconder este painel (volta pelo Assistente)', function() g_settings.set('brtHudOculto', true) HUD.destruir() end}})
            return true
        end
        return false
    end
    local mp = modules.game_interface.getMapPanel()
    local x = g_settings.getNumber('brtHudX', -1)
    local y = g_settings.getNumber('brtHudY', -1)
    if x < 0 then x, y = mp:getX() + mp:getWidth() - 200, mp:getY() + 6 end
    -- posicao salva fora da tela (trocou a resolucao): traz de volta
    local rs = rootWidget:getSize()
    x = math.max(0, math.min(x, rs.width - 200))
    y = math.max(0, math.min(y, rs.height - 114))
    janela:setPosition({x = x, y = y})
    HUD.atualizar()
    evento = cycleEvent(HUD.atualizar, 1000)
end

function HUD.destruir()
    if evento then removeEvent(evento) evento = nil end
    if janela and not janela:isDestroyed() then janela:destroy() end
    janela, linhas = nil, {}
end

function HUD.mostrar()
    g_settings.set('brtHudOculto', false)
    HUD.criar()
end
