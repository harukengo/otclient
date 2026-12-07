-- BRTibia Assistente - motor unico
-- Um tique so (100 ms) para tudo o que age sozinho: cura/suporte, icones automaticos, alvos, cavebot
-- e seguranca. Os grupos de exhaust sao compartilhados (uma potion dos icones e uma da cura nao saem
-- juntas) e a pausa geral para tudo de uma vez.

MOTOR = {pausado = false}

-- tempo minimo entre usos de cada grupo (8.60: potions/curas ~1 s, magias de ataque/runas ~2 s)
local EXHAUST = {cura = 1000, item = 900, magia = 2000, runa = 2000, equip = 1500, comida = 1000, suporte = 1200}
local usoGrupo = {}
local modulos = {}      -- {nome, prioridade, tick}
local evento
local ouvintesPausa = {}

function MOTOR.agora() return g_clock.millis() end

function MOTOR.livre(grupo)
    return MOTOR.agora() - (usoGrupo[grupo] or 0) >= (EXHAUST[grupo] or 1000)
end

function MOTOR.usar(grupo) usoGrupo[grupo] = MOTOR.agora() end

-- tenta reservar o grupo: true = pode agir agora (e marca o uso)
function MOTOR.reservar(grupo)
    if MOTOR.pausado or not MOTOR.livre(grupo) then return false end
    MOTOR.usar(grupo)
    return true
end

-- registra um modulo no tique (prioridade menor roda antes)
function MOTOR.registrar(nome, prioridade, tick)
    for i, m in ipairs(modulos) do
        if m.nome == nome then table.remove(modulos, i) break end
    end
    table.insert(modulos, {nome = nome, prioridade = prioridade, tick = tick})
    table.sort(modulos, function(a, b) return a.prioridade < b.prioridade end)
end

function MOTOR.remover(nome)
    for i, m in ipairs(modulos) do
        if m.nome == nome then table.remove(modulos, i) return end
    end
end

function MOTOR.aoPausar(fn) ouvintesPausa[#ouvintesPausa + 1] = fn end

function MOTOR.pausar(v)
    if v == nil then v = not MOTOR.pausado end
    MOTOR.pausado = v and true or false
    if MOTOR.pausado then pcall(function() g_game.cancelAttackAndFollow() end) end
    for _, fn in ipairs(ouvintesPausa) do pcall(fn, MOTOR.pausado) end
    if modules.game_textmessage then
        modules.game_textmessage.displayStatusMessage(MOTOR.pausado and '[Assistente] TUDO PAUSADO (Pause para voltar)'
            or '[Assistente] Voltou a funcionar')
    end
end

-- erros de um modulo nao derrubam os outros; mesmo erro repetido so aparece 1 vez por minuto
local ultimoErro = {}
local function tique()
    if not g_game.isOnline() then return end
    local player = g_game.getLocalPlayer()
    if not player then return end
    for _, m in ipairs(modulos) do
        local ok, err = pcall(m.tick, player, MOTOR.pausado)
        if not ok then
            local chave = m.nome .. tostring(err)
            if MOTOR.agora() - (ultimoErro[chave] or -60000) > 60000 then
                ultimoErro[chave] = MOTOR.agora()
                g_logger.warning('[Assistente] ' .. m.nome .. ': ' .. tostring(err))
            end
        end
    end
end

function MOTOR.iniciar()
    if evento then removeEvent(evento) end
    usoGrupo = {}
    evento = cycleEvent(tique, 100)
end

function MOTOR.parar()
    if evento then removeEvent(evento) evento = nil end
end

-- utilidades usadas pelos modulos
function MOTOR.temEstado(player, flag)
    local st = player:getStates() or 0
    return math.floor(st / flag) % 2 == 1
end

-- Vida em %. O protocolo 8.60 manda vida/maximo em 16 bits: com mais de 65535 de vida (comum neste servidor)
-- os numeros chegam "cortados" e a conta da errado (ex.: 313%). A % da criatura vem certa do servidor, entao
-- quando a conta nao bate com ela (ou passa de 100), vale a % da criatura.
function MOTOR.hp(player)
    local m, h = player:getMaxHealth(), player:getHealth()
    local p = player:getHealthPercent()
    if m <= 0 or h > m then return p end
    local conta = h * 100 / m
    if p and p > 0 and math.abs(conta - p) > 5 then return p end
    return conta
end

-- morto de verdade (a vida "cortada" pode chegar 0 mesmo vivo)
function MOTOR.morto(player)
    return player:getHealth() <= 0 and player:getHealthPercent() <= 0
end

function MOTOR.mp(player)
    local m = player:getMaxMana()
    return m > 0 and math.min(100, player:getMana() * 100 / m) or 100
end

function MOTOR.dist(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end

-- andar ate pos. O autoWalk do cliente nao passa por campos (fogo, veneno, energia: comuns depois de uma
-- box de dragao) nem por cima de corpo com campo; sem caminho "limpo", anda pelo caminho com campos
-- (o servidor deixa pisar; e o que um jogador faria). true = mandou andar.
local PASSA_CAMPO, IGNORA_CRIATURA = 4, 16
function MOTOR.andar(player, pos)
    local pp = player:getPosition()
    if not pos or pp.z ~= pos.z then return false end
    local ok, dirs = pcall(g_map.findPath, pp, pos, 1500, 0)
    if ok and type(dirs) == 'table' and #dirs > 0 then player:autoWalk(pos) return true end
    for _, fl in ipairs({PASSA_CAMPO, PASSA_CAMPO + IGNORA_CRIATURA}) do
        ok, dirs = pcall(g_map.findPath, pp, pos, 1500, fl)
        if ok and type(dirs) == 'table' and #dirs > 0 then
            local d = {}
            for i = 1, math.min(#dirs, 40) do d[i] = dirs[i] end
            pcall(g_game.autoWalk, d, pp)
            return true
        end
    end
    player:autoWalk(pos)
    return false
end

-- conta itens (bags abertas + equipamento) por id do cliente
function MOTOR.contarItens()
    local qtd = {}
    local player = g_game.getLocalPlayer()
    if not player then return qtd end
    for i = InventorySlotFirst, InventorySlotLast do
        local it = player:getInventoryItem(i)
        if it then qtd[it:getId()] = (qtd[it:getId()] or 0) + math.max(1, it:getCount()) end
    end
    for _, cont in pairs(g_game.getContainers()) do
        -- corpo/bau aberto no chao nao e do jogador (potions no corpo nao contam como supply)
        local ci = cont:getContainerItem()
        local p = ci and ci:getPosition()
        if not (p and p.x ~= 65535) then
            for _, it in pairs(cont:getItems()) do
                qtd[it:getId()] = (qtd[it:getId()] or 0) + math.max(1, it:getCount())
            end
        end
    end
    return qtd
end
